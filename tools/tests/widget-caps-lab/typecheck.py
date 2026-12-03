import os
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[3]
out = root / '.build/widget-caps-typecheck'
out.mkdir(parents=True, exist_ok=True)
common = ['xcrun', 'swiftc', '-target', 'x86_64-apple-macos10.13', '-module-cache-path', str(root / '.build/clang-cache'), '-I', str(out), '-swift-version', '5', '-I', str(root / 'third-party/widget-sandbox/packages/nova-engine/NovaEngineFFI.xcframework/macos-arm64_x86_64/Headers')]
widget = root / 'third-party/widget-sandbox/packages/ios/Sources'
render_build = root / '.build/widget-render/out/Intermediates.noindex'
maps = render_build / 'GeneratedModuleMaps'
c_flags = []
for name in ['LiteHTML', 'TwidgetAssets', 'TwidgetLitehtml']:
    path = maps / (name + '.modulemap')
    if path.exists():
        c_flags += ['-Xcc', '-fmodule-map-file=' + str(path)]
for path in ['LiteHTML/include', 'TwidgetAssets/include']:
    c_flags += ['-Xcc', '-I' + str(root / 'third-party/twidget/apple/Sources' / path)]

def check(name, files, flags=(), emit=True):
    args = common + ['-module-name', name] + list(flags) + [str(p) for p in files]
    with (out / (name + '.log')).open('w') as log:
        result = subprocess.run(args + ['-typecheck'], cwd=root, stdout=log, stderr=subprocess.STDOUT)
        if result.returncode == 0 and emit:
            result = subprocess.run(args + ['-emit-module', '-emit-module-path', str(out / (name + '.swiftmodule'))], cwd=root, stdout=log, stderr=subprocess.STDOUT)
    print(name + ': ' + ('PASS' if result.returncode == 0 else 'FAIL'), flush=True)
    if result.returncode:
        print((out / (name + '.log')).read_text()[-12000:])
        raise SystemExit(result.returncode)

check('WidgetSandboxProtocol', sorted((widget / 'WidgetSandboxProtocol').glob('*.swift')))
check('WidgetSandbox', sorted((widget / 'WidgetSandbox').glob('*.swift')))
resources = list((widget / 'WidgetSandboxResources').glob('*.swift')) + list(render_build.glob('WidgetSandbox.build/Debug/WidgetSandboxResources-t.build/DerivedSources/resource_bundle_accessor.swift'))
check('WidgetSandboxResources', resources)
check('WidgetSandboxNova', sorted((widget / 'WidgetSandboxNova').glob('*.swift')), ['-I', str(root / 'third-party/widget-sandbox/packages/nova-engine/NovaEngineFFI.xcframework/macos-arm64_x86_64/Headers')])
check('WidgetEngineXPC', sorted((root / 'packages/WidgetEngineXPC/Sources/WidgetEngineXPC').glob('*.swift')))
check('WidgetRenderXPC', sorted((root / 'packages/WidgetRenderXPC/Sources/WidgetRenderXPC').glob('*.swift')))
check('TwidgetRenderer', sorted((root / 'third-party/twidget/apple/Sources/TwidgetRenderer').glob('*.swift')), c_flags)
check('WidgetEngineServer', sorted((root / 'packages/WidgetEngineXPC/Sources/WidgetEngineServer').glob('*.swift')), c_flags)
check('WidgetRenderServer', sorted((root / 'packages/WidgetRenderXPC/Sources/WidgetRenderServer').glob('*.swift')), c_flags)
check('ModelPreviewCore', sorted((root / 'packages/ModelPreviewUI/Sources/ModelPreviewCore').glob('*.swift')))
check('ModelPreviewImport', sorted((root / 'packages/ModelPreviewUI/Sources/ModelPreviewImport').glob('*.swift')))
check('ModelPreviewUI', [root / 'packages/ModelPreviewUI/Sources/ModelPreviewUI/ModelPreviewStore.swift'], emit=False)

check('WidgetCapsLab', sorted((root / 'tools/tests/widget-caps-lab/Sources').glob('*.swift')) + [root / 'packages/ModelPreviewUI/Sources/ModelPreviewUI/ModelPreviewStore.swift'], c_flags, emit=False)
