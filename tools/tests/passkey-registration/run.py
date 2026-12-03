import argparse
import json
import os
import pathlib
import subprocess
import tempfile


parser = argparse.ArgumentParser()
parser.add_argument('--baseline', action='store_true')
args = parser.parse_args()
root = pathlib.Path(__file__).resolve().parents[3]
feature = pathlib.Path('packages/PasskeysUI/Sources/PasskeysUI')


def read(relative):
    if args.baseline:
        return subprocess.check_output(['git', '-C', str(root), 'show', f'HEAD:{relative}'], text=True)
    return (root / relative).read_text()


library_path = feature / 'PasskeysLoomLibrary.swift'
fixture_path = pathlib.Path(__file__).with_name('PasskeyRegistrationRegressionTests.swift').resolve().relative_to(root)
imports = 'import Foundation\nimport XCTest\nimport SwiftSignalKit\n'
legacy_baseline = args.baseline and subprocess.run(
    ['git', '-C', str(root), 'cat-file', '-e', f'HEAD:{library_path}'], stderr=subprocess.DEVNULL
).returncode != 0
if legacy_baseline:
    legacy = read(feature / 'PasskeysController.swift')
    encoding = legacy[legacy.index('private let encodeBase64URL:'):legacy.index('private final class EmptyRowItem')]
    model = legacy[legacy.index('private enum PasskeyCreationError:'):legacy.index('private let _id_empty')]
    controller = legacy[legacy.index('@available(macOS 12.0, *)\nprivate class Delegate'):]
    controller = controller.replace('public func PasskeysController(', 'private func PasskeysController(', 1)
    ui = read(pathlib.Path('tools/tests/fixtures/SettingsWorkflowUI.swift'))
    test_source = imports + encoding + model + controller + ui + read(fixture_path)
else:
    library = read(library_path)
    screen = read(feature / 'Loom/settings.privacy.passkeys.loom')
    library = '\n'.join(line for line in library.splitlines() if not line.startswith('import '))
    library = library.replace('public enum PasskeysLoomLibrary', 'enum PasskeysLoomLibrary').replace('public static func make', 'static func make')
    test_source = imports + 'import LoomCompiler\nimport LoomCore\nimport LoomTelegram\n'
    test_source += 'let passkeysScreenSource = #"""\n' + screen + '\n"""#\n' + library + '\n' + read(fixture_path)

with tempfile.TemporaryDirectory(prefix='telegram-passkey-registration-') as temporary:
    package = pathlib.Path(temporary)
    tests = package / 'Tests'
    tests.mkdir()
    loom = json.dumps(str(root / 'packages/Loom'))
    loom_telegram = json.dumps(str(root / 'packages/LoomTelegram'))
    dependencies = [f'.package(name: "Loom", path: {loom})', f'.package(name: "LoomTelegram", path: {loom_telegram})']
    products = ['.product(name: "LoomCompiler", package: "Loom")', '.product(name: "LoomTelegram", package: "LoomTelegram")']
    settings = ''
    if derived := os.environ.get('TC_DERIVED'):
        products_dir = pathlib.Path(derived) / 'Products' / 'Debug'
        module_dir = package / 'Modules'
        module_dir.mkdir()
        (module_dir / 'SwiftSignalKit.swiftmodule').symlink_to(products_dir / 'SwiftSignalKit.swiftmodule', target_is_directory=True)
        settings = f''', swiftSettings: [.unsafeFlags(["-I", {json.dumps(str(module_dir))}])],
            linkerSettings: [.unsafeFlags([{json.dumps(str(products_dir / "SwiftSignalKit.o"))}])]'''
    else:
        signal_kit = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
        dependencies.append(f'.package(name: "SSignalKit", path: {signal_kit})')
        products.append('.product(name: "SwiftSignalKit", package: "SSignalKit")')
    (package / 'Package.swift').write_text(f'''// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "PasskeyRegistrationRegression",
    platforms: [.macOS(.v12)],
    dependencies: [{", ".join(dependencies)}],
    targets: [.testTarget(name: "PasskeyRegistrationRegressionTests", dependencies: [{", ".join(products)}]{settings})]
)
''')
    (tests / 'PasskeyRegistrationRegressionTests.swift').write_text(test_source)
    version = 'HEAD legacy' if legacy_baseline else 'HEAD Loom' if args.baseline else 'working tree Loom'
    print(f'Testing {version} Passkeys registration with simulated AuthenticationServices and real SwiftSignalKit', flush=True)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(package)]).returncode)
