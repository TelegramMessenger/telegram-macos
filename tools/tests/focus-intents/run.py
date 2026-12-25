import argparse
from pathlib import Path
import platform
import subprocess
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument('--benchmark', action='store_true')
args = parser.parse_args()

root = Path(__file__).resolve().parents[3]
fixtures = Path(__file__).resolve().parent
package_sources = root / 'packages/FocusFilterCore/Sources'

with tempfile.TemporaryDirectory(prefix='telegram-focus-intents-') as directory:
    directory = Path(directory)
    shared = ['xcrun', 'swiftc', '-swift-version', '5', '-target', f'{platform.machine()}-apple-macosx13.0', '-module-cache-path', str(directory / 'ModuleCache')]
    if args.benchmark:
        shared.append('-O')
    for module in ['MacExtensionServices', 'FocusFilterCore', 'FocusFilterInfrastructure']:
        sources = sorted(((package_sources.parents[1] / 'PlatformMac/Sources' if module == 'MacExtensionServices' else package_sources) / module).glob('*.swift'))
        if not sources:
            raise SystemExit(f'Missing sources for {module}')
        command = shared + ['-emit-module', '-emit-library', '-module-name', module, '-I', str(directory), '-L', str(directory)]
        if module == 'FocusFilterInfrastructure':
            command += ['-lMacExtensionServices', '-lFocusFilterCore']
        command += [str(source) for source in sources]
        command += ['-emit-module-path', str(directory / f'{module}.swiftmodule'), '-o', str(directory / f'lib{module}.dylib')]
        subprocess.run(command, check=True)
    if args.benchmark:
        sources = [root / 'FocusIntents/FocusIntentStorage.swift', fixtures / 'FocusCatalogBenchmark.swift']
    else:
        subprocess.run(shared + [
            '-typecheck', '-parse-as-library', '-I', str(directory)
        ] + [str(source) for source in sorted((root / 'FocusIntents').glob('*.swift'))], check=True)
        sources = [root / 'FocusIntents/FocusFilterIntent.swift', fixtures / 'FocusIntentTests.swift']
    executable = directory / 'tests'
    subprocess.run(shared + [
        '-parse-as-library', '-I', str(directory), '-L', str(directory),
        '-lMacExtensionServices', '-lFocusFilterCore', '-lFocusFilterInfrastructure',
        '-Xlinker', '-rpath', '-Xlinker', str(directory),
        str(root / 'FocusIntents/FocusEntities.swift'),
        *(str(source) for source in sources),
        '-o', str(executable)
    ], check=True)
    subprocess.run([str(executable)], check=True)
    if not args.benchmark:
        storage_tests = directory / 'storage-tests'
        subprocess.run(shared + [
            '-parse-as-library', '-I', str(directory), '-L', str(directory),
            '-lMacExtensionServices', '-lFocusFilterCore', '-lFocusFilterInfrastructure', '-Xlinker', '-rpath', '-Xlinker', str(directory),
            str(root / 'FocusIntents/FocusIntentStorage.swift'),
            str(fixtures.parent / 'focus-catalog-queries/FocusIntentStorageTests.swift'), '-o', str(storage_tests),
        ], check=True)
        subprocess.run([str(storage_tests)], check=True)
