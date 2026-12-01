from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
BUILD = Path(sys.argv[1]).resolve()
OUT = Path(sys.argv[2]).resolve()
OUT.mkdir(parents=True, exist_ok=True)
base = ['xcrun', 'swiftc', '-parse-as-library', '-target', 'x86_64-apple-macos10.13', '-module-cache-path', str(OUT / 'module-cache')]
include = []
for name in ['DocumentNative', 'Svg', 'OCR', 'TGPassportMRZ', 'libphonenumber']:
    include += ['-I', str(BUILD / (name + '.build'))]
include += ['-Xcc', '-I', '-Xcc', str(ROOT / 'submodules/telegram-ios/submodules/libphonenumber/PublicHeaders'), '-Xcc', '-I', '-Xcc', str(ROOT / 'packages/Svg/PublicHeaders/SvgCore')]
inflate = ROOT / 'packages/BoundedInflate/Sources/BoundedInflateNative/NativeBoundedInflate.swift'
math_sources = sorted(str(path) for path in (ROOT / 'packages/SwiftMath/Sources/SwiftMath').rglob('*.swift'))
math_sources.append(str(BUILD / 'SwiftMath.build/DerivedSources/resource_bundle_accessor.swift'))
with (OUT / 'SwiftMath.log').open('w') as log:
    subprocess.run(base + ['-typecheck', '-module-name', 'SwiftMath'] + math_sources, stdout=log, stderr=subprocess.STDOUT, check=True)
    subprocess.run(base + ['-emit-module', '-module-name', 'SwiftMath', '-emit-module-path', str(OUT / 'SwiftMath.swiftmodule')] + math_sources, stdout=log, stderr=subprocess.STDOUT, check=True)
print('SwiftMath: x86_64 macOS 10.13 typecheck passed', flush=True)
with (OUT / 'BoundedInflateNative.log').open('w') as log:
    subprocess.run(base + ['-typecheck', '-module-name', 'BoundedInflateNative', str(inflate)], stdout=log, stderr=subprocess.STDOUT, check=True)
    subprocess.run(base + ['-emit-module', '-module-name', 'BoundedInflateNative', '-emit-module-path', str(OUT / 'BoundedInflateNative.swiftmodule'), str(inflate)], stdout=log, stderr=subprocess.STDOUT, check=True)
for module in ['DocumentXPC', 'DocumentServer']:
    sources = sorted(str(path) for path in (ROOT / 'packages/DocumentXPC/Sources' / module).glob('*.swift'))
    command = base + ['-typecheck', '-module-name', module, '-I', str(OUT)] + include + sources
    with (OUT / (module + '.log')).open('w') as log:
        subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, check=True)
    if module in ['DocumentXPC', 'DocumentServer']:
        with (OUT / 'emit.log').open('w') as log:
            subprocess.run(base + ['-emit-module', '-module-name', module, '-I', str(OUT), '-emit-module-path', str(OUT / (module + '.swiftmodule'))] + include + sources, stdout=log, stderr=subprocess.STDOUT, check=True)
    print(module + ': x86_64 macOS 10.13 typecheck passed', flush=True)
if len(sys.argv) > 3:
    callers = Path(sys.argv[3]).resolve()
    modules = OUT
    signal_sources = sorted(str(path) for path in (ROOT / 'submodules/telegram-ios/submodules/SSignalKit/SwiftSignalKit2/Source').glob('*.swift'))
    with (OUT / 'SwiftSignalKit.log').open('w') as log:
        subprocess.run(base + ['-emit-module', '-module-name', 'SwiftSignalKit', '-emit-module-path', str(OUT / 'SwiftSignalKit.swiftmodule')] + signal_sources, stdout=log, stderr=subprocess.STDOUT, check=True)
    xcode = Path(subprocess.check_output(['xcode-select', '-p'], text=True).strip())
    for target in ['PasteTests', 'AssistantTests', 'OpenTests', 'SVGPasteTests', 'TemplateTests', 'InlineTests', 'AgentTests', 'RowTests', 'FormulaTests', 'LabProxyTests']:
        sources = sorted(str(path) for path in (callers / target).glob('*.swift'))
        with (OUT / (target + '.log')).open('w') as log:
            subprocess.run(base + ['-typecheck', '-module-name', target, '-I', str(modules), '-I', str(xcode / 'Platforms/MacOSX.platform/Developer/usr/lib'), '-F', str(xcode / 'Platforms/MacOSX.platform/Developer/Library/Frameworks')] + include + sources, stdout=log, stderr=subprocess.STDOUT, check=True)
        print(target + ': extracted caller x86_64 macOS 10.13 typecheck passed', flush=True)

if len(sys.argv) > 4:
    package = Path(sys.argv[4]).resolve()
    lab_include = include + ['-I', str(BUILD / 'BaselineSvg.build'), '-Xcc', '-I', '-Xcc', str(package / 'Sources/BaselineSvg/PublicHeaders/SvgCore')]
    for module in ['DocsP2Lab', 'DocsP2Service']:
        sources = sorted(str(path) for path in (package / 'Sources' / module).glob('*.swift'))
        command = [argument for argument in base if argument != '-parse-as-library']
        with (OUT / (module + '.log')).open('w') as log:
            subprocess.run(command + ['-typecheck', '-module-name', module, '-I', str(OUT)] + lab_include + sources, stdout=log, stderr=subprocess.STDOUT, check=True)
        print(module + ': complete lab x86_64 macOS 10.13 typecheck passed', flush=True)
