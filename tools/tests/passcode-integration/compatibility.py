from pathlib import Path
import subprocess


def check(root, package, environment):
    environment = dict(environment, MACOSX_DEPLOYMENT_TARGET="10.13")
    manifest = package / 'Package.swift'
    original = manifest.read_text()
    triple = 'x86_64-apple-macosx10.13'
    try:
        manifest.write_text(original.replace('.v10_15', '.v10_13'))
        for target in ['PasscodeCore', 'PasscodeUI']:
            subprocess.run(['swift', 'build', '--package-path', str(package), '--disable-sandbox', '--build-system', 'native', '--manifest-cache', 'none', '--jobs', '4', '--triple', triple, '-Xswiftc', '-target', '-Xswiftc', triple, '-Xcc', '-mmacosx-version-min=10.13', '--target', target], env=environment, check=True)
    finally:
        manifest.write_text(original)
    output = package / 'Compatibility'
    output.mkdir(exist_ok=True)
    for path in output.glob('*.swift'):
        path.unlink()
    prelude = (package / 'Tests/IntegrationTests.swift').read_text().split('enum IntegrationEntitlements {')[0]
    prelude = prelude.replace('import XCTest', 'import Foundation').replace('struct Logger {', 'final class Logger {')
    for declaration in ['final class IntegrationStorage:', 'enum IntegrationEnvironment {', 'func resetWalletLocalSecrets()', 'func setWalletBiometricsEnabled(']:
        prelude = prelude.replace(declaration, '@available(macOS 10.15, *)\n' + declaration)
    prelude = prelude.replace('static var containerURL: URL?', 'static var containerURL: URL?; static let group = "synthetic"; static let keychainScope: String? = nil; static let version = "1"')
    prelude = prelude.replace('    static let shared = Logger()', '    static let shared = Logger()\n    init() {}\n    init(rootPath: String, basePath: String) {}\n    var logToConsole = false\n    var logToFile = true\n    static func setSharedLogger(_ logger: Logger) {}')
    (output / 'Prelude.swift').write_text(prelude)
    for name in ['AccountManagerSetup.swift', 'PasscodeUIHooksInstall.swift', 'PasscodeCredentialHooks.swift', 'LegacyPasscodeUnlock.swift', 'WalletProtection.swift']:
        source = (package / 'Tests' / name).read_text()
        source = source.replace('IntegrationEntitlements.create(', 'SecTaskCreateFromSelf(').replace('IntegrationEntitlements.copy(', 'SecTaskCopyValueForEntitlement(')
        (output / name).write_text(source)
    for name in ['PasscodeLockController.swift', 'ColdStartPasslockController.swift']:
        source = (root / 'packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI' / name).read_text()
        source = source[source.index('public class ' + Path(name).stem + ':'):]
        (output / name).write_text('import Cocoa\nimport BuildConfig\nimport LocalAuthentication\nimport SwiftSignalKit\n@testable import PasscodeUI\n' + source)
    share = (root / 'TelegramShare/ShareViewController.swift').read_text()
    share = share[share.index('    private var passlock:'):share.index('    private func launchExtension(')]
    share_controller = (root / 'TelegramShare/SEPasslockController.swift').read_text()
    share_controller = share_controller[share_controller.index('class SEPasslockController:'):]
    probe = (root / 'Telegram-Mac/account/DatabaseKeyRotation.swift').read_text()
    probe = probe[probe.index('func databaseEncryptionParameters('):probe.index('#if !SHARE')]
    app = (root / 'Telegram-Mac/app/AppDelegate.swift').read_text()
    launch = app[app.index('        let prepareColdStart = Signal<'):app.index('    private func waitForLocalWipeLock(')]
    dispatch = app[app.index('            DispatchQueue.main.async {', app.index('        case let .launch(launchParameters):')):app.index('        case let .migrate(migrateParameters):')]
    metadata_start = app.index('            let data = combineLatest(accountManager.transaction {')
    metadata = app[metadata_start:app.index('                if let localization = localization {', metadata_start)]
    support = Path(__file__).with_name('CompatibilitySupport.swift').read_text()
    support = support.replace('__SHARE_METHODS__', share).replace('__SHARE_PASSLOCK__', share_controller).replace('__METADATA_PROBE__', probe).replace('__APP_COLD_START__', launch).replace('__APP_LAUNCH_DISPATCH__', dispatch).replace('__APP_LAUNCH_METADATA__', metadata)
    (output / 'Support.swift').write_text(support)
    build = package / '.build/x86_64-apple-macosx/debug'
    command = ['swiftc', '-typecheck', '-target', triple, '-swift-version', '5', '-module-cache-path', str(package / '.compatibility-modules'), '-I', str(build / 'Modules')]
    for name in ['BuildConfig', 'SSignalKit', 'CryptoUtils', 'MurMurHash32']:
        command += ['-I', str(build / (name + '.build'))]
    sources = sorted(str(path) for path in output.glob('*.swift'))
    sdk = subprocess.check_output(['xcrun', '--show-sdk-path'], text=True).strip()
    clang = ['xcrun', 'clang', '-fsyntax-only', '-fobjc-arc', '-fblocks', '-target', triple, '-isysroot', sdk]
    for path in ['submodules/BuildConfig/Sources/include', 'submodules/telegram-ios/submodules/CryptoUtils/PublicHeaders', 'submodules/telegram-ios/submodules/MurMurHash32/PublicHeaders']:
        clang += ['-I', str(root / path)]
    for configuration in [[], ['-D', 'SHARE'], ['-D', 'DEBUG'], ['-D', 'DEBUG', '-D', 'SHARE']]:
        subprocess.run(clang + configuration + [str(root / 'submodules/BuildConfig/Sources/AppEncryptionParameters.m')], env=environment, check=True)
        subprocess.run(command + configuration + sources, env=environment, check=True)
        print('macOS 10.13 x86_64 typecheck passed: ' + ' '.join(configuration or ['main']), flush=True)
