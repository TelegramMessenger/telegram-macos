import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--configuration', choices=['debug', 'release'], default='debug')
parser.add_argument('--scratch', type=Path)
parser.add_argument('--filter')
parser.add_argument('--launch', action='store_true', help='Run launch, lock model, key migration and local wipe tests without controller or extension hosts')
parser.add_argument('--repeat', type=int, default=1)
parser.add_argument('--typecheck-10-13', action='store_true')
args = parser.parse_args()
core = root / 'submodules/telegram-ios/submodules/PasscodeCore'
with tempfile.TemporaryDirectory(prefix='passcode-integration-') as temporary:
    package = args.scratch or Path(temporary)
    (package / 'Sources').mkdir(parents=True, exist_ok=True)
    (package / 'Tests').mkdir(exist_ok=True)
    for name in ['Passcode.swift', 'PasscodeCrypto.swift', 'PasscodeKeychainScope.swift']:
        shutil.copy2(core / 'Sources' / name, package / 'Sources' / name)
    dependencies = [root / 'submodules/telegram-ios/submodules/SSignalKit', root / 'submodules/BuildConfig', root / 'packages/Loom', root / 'packages/LoomTelegram']
    package_dependencies = ', '.join('.package(path: ' + json.dumps(str(path)) + ')' for path in dependencies)
    controller_fixtures = ['ControllerTests.swift', 'ColdStartControllerTests.swift', 'ShareControllerTests.swift'] if args.launch else []
    screen_fixtures = ['PasscodeLoomScreensTests.swift'] if args.launch else []
    (package / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "PasscodeIntegration", platforms: [.macOS(.v10_15)], dependencies: [''' + package_dependencies + '''], targets: [.target(name: "PasscodeCore", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Sources"), .target(name: "PasscodeUI", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit"), .product(name: "BuildConfig", package: "BuildConfig"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "LoomTelegram", package: "LoomTelegram")], path: "PasscodeSources"), .testTarget(name: "PasscodeUITests", dependencies: ["PasscodeUI", .product(name: "BuildConfig", package: "BuildConfig"), .product(name: "SwiftSignalKit", package: "SSignalKit"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomTelegram", package: "LoomTelegram")], path: "PasscodeTests", exclude: ''' + json.dumps(screen_fixtures) + '''), .testTarget(name: "IntegrationTests", dependencies: ["PasscodeCore", "PasscodeUI", .product(name: "BuildConfig", package: "BuildConfig"), .product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests", exclude: ''' + json.dumps(controller_fixtures) + ''')])
''')
    inputs = [root / 'Telegram-Mac/packages-integration/hooks/PasscodeUIHooksInstall.swift', root / 'Telegram-Mac/account/AccountManagerSetup.swift', root / 'packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI/PasscodeCredentialHooks.swift', root / 'packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI/LegacyPasscodeUnlock.swift']
    for path in inputs:
        source = path.read_text()
        for module in ['FeatureScreensUI', 'PasscodeUI', 'WalletContext', 'ApiCredentials', 'TelegramCore', 'Postbox']:
            source = source.replace('import ' + module + '\n', '')
        source = source.replace('import PasscodeCore', '@testable import PasscodeCore')
        source = source.replace('L.wallet.biometricsEnableReason', '"Test biometrics"')
        source = source.replace('PasscodeCredentialStore.shared', 'IntegrationEnvironment.store')
        source = source.replace('UserDefaults.standard', 'IntegrationEnvironment.preferences')
        source = source.replace('private final class Entitlements', 'final class Entitlements')
        source = source.replace('SecTaskCreateFromSelf(', 'IntegrationEntitlements.create(')
        source = source.replace('SecTaskCopyValueForEntitlement(', 'IntegrationEntitlements.copy(')
        (package / 'Tests' / path.name).write_text(source)
    compatibility = root / 'packages/WalletUI/Tests/WalletUITests/WalletPasscodeSetupSubmoduleCompatibilityTests.swift'
    source = compatibility.read_text().replace('import WalletContext\n', '').replace(': WalletUITestCase {', ': XCTestCase {')
    wallet_fixture = compatibility.with_name('WalletTestFixtures.swift')
    (package / 'Tests' / wallet_fixture.name).write_text(wallet_fixture.read_text().replace('#filePath', json.dumps(str(wallet_fixture)), 1))
    (package / 'Tests' / compatibility.name).write_text(source)
    wallet = (root / 'submodules/telegram-ios/submodules/WalletContext/Sources/WalletSecurity.swift').read_text()
    start = wallet.index('@available(macOS 10.15, *)\npublic struct WalletProtectionSettings:')
    end = wallet.index('@available(macOS 10.15, *)\npublic func setWalletBiometricsEnabled', start)
    wallet = wallet[start:end].replace('PasscodeCredentialStore = .shared', 'PasscodeCredentialStore = IntegrationEnvironment.store').replace('public ', '')
    (package / 'Tests/WalletProtection.swift').write_text('import Foundation\n@testable import PasscodeCore\n' + wallet)
    shutil.copy2(Path(__file__).with_name('IntegrationTests.swift'), package / 'Tests')
    app = (root / 'Telegram-Mac/app/AppDelegate.swift').read_text()
    metadata_start = app.index('        let rawLaunchData = accountManager.transaction {')
    metadata = app[metadata_start:app.index('            self.finishLaunchApp(', metadata_start)]
    completion = app.index('        if migratedPasscode {', metadata_start)
    metadata += app[completion:app.index('        self.applyLaunchLocalization(', completion)]
    launch_fixture = Path(__file__).with_name('LaunchCompletionTests.swift').read_text().replace('__APP_LAUNCH_METADATA__', metadata)
    (package / 'Tests/LaunchCompletionTests.swift').write_text(launch_fixture)
    controller = (root / 'packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI/PasscodeLock.swift').read_text()
    methods = controller[controller.index('    private func checkDeviceKey('):controller.index('    func callTouchId(')]
    disappear = controller[controller.index('    func disappear() {'):controller.index('    func start() {')]
    fixture = Path(__file__).with_name('ControllerTests.swift').read_text().replace('__PASSCODE_CHECK_METHODS__', methods).replace('__PASSCODE_DISAPPEAR_METHOD__', disappear)
    (package / 'Tests/ControllerTests.swift').write_text(fixture)
    cold = (root / 'packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI/ColdStartLock.swift').read_text()
    cold_methods = cold[cold.index('    private func apply('):cold.index('    private func focus()')]
    cold_fixture = Path(__file__).with_name('ColdStartControllerTests.swift').read_text().replace('__COLD_START_METHODS__', cold_methods)
    (package / 'Tests/ColdStartControllerTests.swift').write_text(cold_fixture)
    share = (root / 'TelegramShare/ShareViewController.swift').read_text()
    share = share[share.index('    private var passlock:'):share.index('    private func launchExtension(')]
    share_controller = (root / 'TelegramShare/SEPasslockController.swift').read_text()
    share_controller = 'private ' + share_controller[share_controller.index('final class SEPasslockController {'):]
    probe = (root / 'Telegram-Mac/account/DatabaseKeyRotation.swift').read_text()
    probe = probe[probe.index('func databaseEncryptionParameters('):probe.index('#if !SHARE')]
    probe = probe.replace('\nfunc ', '\nprivate func ').replace('\nstruct ', '\nprivate struct ')
    probe = 'private ' + probe
    share_fixture = Path(__file__).with_name('ShareControllerTests.swift').read_text()
    share_fixture = share_fixture.replace('__SHARE_METHODS__', share).replace('__SHARE_PASSLOCK__', share_controller).replace('__SHARE_METADATA_PROBE__', probe)
    for name in ['ApiEnvironment', 'Logger', 'configureDatabaseDeviceKey']:
        share_fixture = share_fixture.replace(name, 'ShareFixture' + name)
    share_fixture = share_fixture.replace('PasscodeEnvironment.shared', 'ShareFixtureState.environment')
    (package / 'Tests/ShareControllerTests.swift').write_text(share_fixture)
    (package / 'PasscodeSources').mkdir(exist_ok=True)
    (package / 'PasscodeTests').mkdir(exist_ok=True)
    for name in ['AppRecovery/PasscodeVerification.swift', 'AppRecovery/PasscodeLockTrigger.swift', 'FeatureScreensUI/PasscodeUI/DeviceKeyRecovery.swift', 'FeatureScreensUI/PasscodeUI/ColdStartLockState.swift', 'AppRecovery/ColdStartLockModel.swift', 'FeatureScreensUI/PasscodeUI/ColdStartLockLoomBridge.swift']:
        shutil.copy2(root / 'packages/FeatureScreensUI/Sources' / name, package / 'PasscodeSources' / Path(name).name)
    tests = root / 'packages/FeatureScreensUI/Tests'
    for path in [*(tests / 'FeatureScreensUITests/PasscodeUI').glob('*.swift'), *(tests / 'AppRecoveryTests').glob('ColdStartLock*.swift'), *(tests / 'AppRecoveryTests').glob('Passcode*.swift')]:
        target = package / 'PasscodeTests' / path.name
        target.write_text(re.sub('@testable import (FeatureScreensUI|AppRecovery)', '@testable import PasscodeUI', path.read_text()))
    shutil.copy2(root / 'packages/FeatureScreensUI/Tests/FeatureScreensUITests/PasscodeUI/RecoveryClock.swift', package / 'Tests/RecoveryClock.swift')
    for name in ['PasscodeVerification.swift', 'PasscodeVerificationTests.swift']:
        (package / 'Tests' / name).unlink(missing_ok=True)
    environment = dict(os.environ, NSUnbufferedIO="YES", PASSCODE_INTEGRATION_ROOT=str(root), CLANG_MODULE_CACHE_PATH=str(package / '.modules'), SWIFTPM_MODULECACHE_OVERRIDE=str(package / '.modules'))
    if args.typecheck_10_13:
        from compatibility import check
        check(root, package, environment)
    for iteration in range(args.repeat):
        result = subprocess.run(['swift', 'test', '--package-path', str(package), '--disable-sandbox', '--build-system', 'native', '--manifest-cache', 'none', '--jobs', '4', '--configuration', args.configuration] + (['--filter', args.filter] if args.filter else []), env=environment)
        if result.returncode:
            raise SystemExit(result.returncode)
