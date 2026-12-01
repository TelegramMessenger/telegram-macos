import argparse
import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[3]


def command(derived, output, target, module='TelegramMedia', files=None, products=None, intermediates=None):
    output.mkdir(parents=True, exist_ok=True)
    sdk = subprocess.check_output(['xcrun', '--show-sdk-path', '--sdk', 'macosx'], text=True).strip()
    products = products or derived / 'Products/Debug'
    intermediates = intermediates or derived / 'Intermediates.noindex'
    flags = ['-I', str(output / 'modules'), '-I', str(products), '-F', str(products), '-I', str(products / 'include')]
    if os.environ.get('MEDIA_LAB_EXTRA_MODULES'):
        flags[2:2] = ['-I', os.environ['MEDIA_LAB_EXTRA_MODULES']]
    headers = set()
    seen_modules = set()
    maps = sorted((intermediates / 'GeneratedModuleMaps').glob('*.modulemap')) + sorted(intermediates.rglob('*.modulemap'))
    for module_map in maps:
        contents = module_map.read_text()
        names = set(re.findall(r'\bmodule\s+(\w+)\s*\{', contents))
        if names & seen_modules:
            continue
        seen_modules.update(names)
        flags += ['-Xcc', '-fmodule-map-file=' + str(module_map)]
        for header in re.findall(r'(?:header|umbrella)\s+"([^"]+)"', contents):
            path = Path(header)
            if not path.is_absolute():
                path = module_map.parent / path
            headers.update([path if path.is_dir() else path.parent, path.parent.parent])
    for header in sorted(headers):
        flags += ['-Xcc', '-I' + str(header)]
    if files is None:
        bundle = output / 'Bundle.swift'
        bundle.write_text('import Foundation\nextension Bundle { static var module: Bundle { .main } }\n')
        files = sorted((ROOT / 'packages/TelegramMedia/Sources').rglob('*.swift')) + [bundle]
    return ['xcrun', 'swiftc', '-typecheck', '-module-name', module, '-parse-as-library', '-target', target,
            '-sdk', sdk, '-module-cache-path', str(output / 'cache'), *flags, *map(str, files)]


def run(derived, output, target, products=None, intermediates=None):
    modules = output / 'modules'
    modules.mkdir(parents=True, exist_ok=True)
    transport = modules / 'MediaDecodeTransport'
    transport.mkdir(exist_ok=True)
    header = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeTransport/include/MediaDecodeTransport.h'
    (transport / 'module.modulemap').write_text('module MediaDecodeTransport { header "' + str(header) + '" export * }\n')
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(output / 'cache'))
    client = sorted((ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC').glob('*.swift'))
    client_flags = ['-target', target, '-I', str(modules), '-module-cache-path', str(output / 'cache'), '-module-name', 'MediaDecodeXPC']
    subprocess.run(['xcrun', 'swiftc', '-typecheck', *client_flags, *map(str, client)], env=environment, check=True)
    subprocess.run(['xcrun', 'swiftc', '-emit-module', *client_flags, '-emit-module-path', str(modules / 'MediaDecodeXPC.swiftmodule'), *map(str, client)], env=environment, check=True)
    subprocess.run(command(derived, output, target, products=products, intermediates=intermediates), env=environment, check=True)
    emit = command(derived, output, target, products=products, intermediates=intermediates)
    emit[emit.index('-typecheck')] = '-emit-module'
    subprocess.run(emit + ['-enable-testing', '-emit-module-path', str(modules / 'TelegramMedia.swiftmodule')], env=environment, check=True)
    from run_production_scenarios import baseline_sources
    baseline = output / 'Baseline.swift'
    baseline.write_text(baseline_sources())
    scenario = Path(__file__).with_name('ProductionScenarios.swift')
    subprocess.run(command(derived, output, target, module='ProductionScenarios', files=[baseline, scenario], products=products, intermediates=intermediates), env=environment, check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('output', type=Path)
    parser.add_argument('--derived', type=Path, default=Path(os.environ.get('MEDIA_LAB_APP_DERIVED_DATA', str(ROOT / '.build/Xcode'))) / 'Build')
    parser.add_argument('--target', default='x86_64-apple-macos10.13')
    parser.add_argument('--products', type=Path, default=os.environ.get('MEDIA_LAB_TYPECHECK_PRODUCTS'))
    parser.add_argument('--intermediates', type=Path, default=os.environ.get('MEDIA_LAB_TYPECHECK_INTERMEDIATES'))
    args = parser.parse_args()
    run(args.derived, args.output, args.target, args.products, args.intermediates)
