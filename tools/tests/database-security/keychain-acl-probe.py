import argparse
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import uuid

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser(description='Opt-in: creates one throwaway login-keychain item through the app device-key provider, reads it from a sibling share-extension bundle and deletes it. Run only while at the Mac: a wrong access list shows a keychain prompt.')
parser.add_argument('--write-login-keychain', action='store_true')
parser.add_argument('--build-only', action='store_true')
args = parser.parse_args()
if not args.write_login_keychain and not args.build_only:
    parser.error('pass --write-login-keychain to run the probe, or --build-only to compile it')

source = (root / 'Telegram-Mac/account/AccountManagerSetup.swift').read_text()
start = source.index('let databaseDeviceKeyService')
end = source.index('@available(macOS 10.15, *)\nfunc readDatabaseDeviceKey(rootPath:')
provider = 'import Foundation\nimport Security\nimport BuildConfig\n\n' + source[start:end]

main = '''import Foundation
import Security
import BuildConfig

let arguments = CommandLine.arguments
let service = arguments[2]
switch arguments[1] {
case "create", "read":
    if arguments[1] == "read" {
        SecKeychainSetUserInteractionAllowed(false)
    }
    let key = readDatabaseDeviceKey(service: service, account: "probe", accessGroup: "6N38VWS5BX.ru.keepcoder.Telegram", create: arguments[1] == "create", keychain: .system())
    print("\\(key.status.rawValue) \\(key.key?.base64EncodedString() ?? "-")")
case "delete":
    for dataProtection in [false, true] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "probe", kSecUseDataProtectionKeychain as String: dataProtection]
        print("delete \\(dataProtection): \\(SecItemDelete(query as CFDictionary))")
    }
default:
    exit(1)
}
'''

with tempfile.TemporaryDirectory(prefix='keychain-acl-probe-') as temporary:
    directory = Path(temporary)
    package = directory / 'Package'
    (package / 'Sources/Probe').mkdir(parents=True)
    (package / 'Sources/Probe/Provider.swift').write_text(provider)
    (package / 'Sources/Probe/main.swift').write_text(main)
    dependencies = [root / 'submodules/BuildConfig', root / 'submodules/telegram-ios/submodules/CryptoUtils', root / 'submodules/telegram-ios/submodules/MurMurHash32']
    dependencies = ', '.join('.package(path: ' + json.dumps(str(path)) + ')' for path in dependencies)
    (package / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "KeychainACLProbe", platforms: [.macOS(.v10_15)], dependencies: [''' + dependencies + '''], targets: [.executableTarget(name: "Probe", dependencies: [.product(name: "BuildConfig", package: "BuildConfig")], path: "Sources/Probe")])
''')
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'ModuleCache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'ModuleCache'))
    subprocess.run(['swift', 'build', '--package-path', str(package), '--disable-sandbox', '--build-system', 'native', '--manifest-cache', 'none'], env=env, check=True)
    binary = package / '.build/debug/Probe'
    if args.build_only:
        print('PASS keychain ACL probe builds')
        sys.exit(0)

    def bundle(path, executable, identifier, package_type):
        (path / 'Contents/MacOS').mkdir(parents=True)
        shutil.copy2(binary, path / 'Contents/MacOS' / executable)
        (path / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable': executable, 'CFBundleIdentifier': identifier, 'CFBundlePackageType': package_type, 'CFBundleName': executable}))

    app = directory / 'Probe.app'
    bundle(app, 'Probe', 'org.telegram.keychain-acl-probe', 'APPL')
    extension = app / 'Contents/PlugIns/TelegramShare.appex'
    bundle(extension, 'TelegramShare', 'org.telegram.keychain-acl-probe.share', 'XPC!')
    subprocess.run(['codesign', '--force', '--sign', '-', str(extension)], check=True)
    subprocess.run(['codesign', '--force', '--sign', '-', str(app)], check=True)

    service = 'org.telegram.database.device-key.acl-probe-' + uuid.uuid4().hex
    app_binary = str(app / 'Contents/MacOS/Probe')
    extension_binary = str(extension / 'Contents/MacOS/TelegramShare')
    ok = False
    try:
        created = subprocess.check_output([app_binary, 'create', service], text=True, timeout=20).strip()
        read_app = subprocess.check_output([app_binary, 'read', service], text=True, timeout=20).strip()
        read_extension = subprocess.check_output([extension_binary, 'read', service], text=True, timeout=20).strip()
        print('created', created.split(' ')[0], 'app read', read_app.split(' ')[0], 'extension read', read_extension.split(' ')[0])
        ok = created.startswith('0 ') and created == read_app == read_extension
        print('PASS keychain ACL probe: the share extension reads the key without a prompt' if ok else 'FAIL keychain ACL probe')
    finally:
        print(subprocess.run([app_binary, 'delete', service], text=True, capture_output=True, timeout=20).stdout.strip())
    sys.exit(0 if ok else 1)
