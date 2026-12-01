import Foundation
import Security
import BuildConfig

let arguments = CommandLine.arguments
let mode = arguments[1]
let root = URL(fileURLWithPath: arguments[2], isDirectory: true)
let marker = root.appendingPathComponent(".test-credential-marker")
AppEncryptionParameters.setTransactionResolver {
    guard FileManager.default.fileExists(atPath: marker.path) else { return "" }
    return try? String(contentsOf: marker, encoding: .utf8)
}
if let path = ProcessInfo.processInfo.environment["DATABASE_DEVICE_KEY_FILE"] {
    let file = URL(fileURLWithPath: path)
    AppEncryptionParameters.setDeviceKeyProvider({ _, create in
        if let data = try? Data(contentsOf: file) {
            return data.count == 32 ? DatabaseDeviceKey.available(data) : DatabaseDeviceKey.unavailable()
        }
        guard create else { return DatabaseDeviceKey.missing() }
        var key = Data(count: 32)
        guard key.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }) == errSecSuccess else { return DatabaseDeviceKey.unavailable() }
        do {
            try key.write(to: file, options: .withoutOverwriting)
        } catch {
            return DatabaseDeviceKey.unavailable()
        }
        return DatabaseDeviceKey.available(key)
    }, owner: true)
}
let parameters = AppEncryptionParameters(path: root.path)

func decoded() -> String? {
    guard let value = parameters.decrypt() else { return nil }
    return (value.key + value.salt).base64EncodedString()
}

switch mode {
case "inspect":
    if arguments.count > 3 { parameters.applyPasscode(arguments[3]) }
    guard let value = decoded() else { exit(2) }
    print(value)
case "passcode-state":
    let state: String
    switch parameters.passcodeState() {
    case .notSet:
        state = "not-set"
    case .set:
        state = "set"
    default:
        state = "unknown"
    }
    print("\(state) \(parameters.status().rawValue) \(parameters.hasPasscode() ? "gate-closed" : "gate-open")")
case "change":
    guard parameters.change(arguments[3], credentialUpdate: { transaction in
        do {
            try transaction.write(to: marker, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }), let value = decoded() else { exit(6) }
    print(value)
case "race":
    let password = arguments[3]
    let ready = root.appendingPathComponent("ready-" + password)
    try Data().write(to: ready)
    let deadline = Date().addingTimeInterval(15)
    while !FileManager.default.fileExists(atPath: root.appendingPathComponent("go").path) {
        guard Date() < deadline else { exit(3) }
        Thread.sleep(forTimeInterval: 0.01)
    }
    let changed = parameters.change(password, credentialUpdate: { transaction in
        do {
            try transaction.write(to: marker, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    })
    print(changed ? "committed" : "rejected")
case "crash-before-credential", "crash-after-credential":
    _ = parameters.change("5678", credentialUpdate: { transaction in
        do {
            if mode == "crash-after-credential" {
                try transaction.write(to: marker, atomically: true, encoding: .utf8)
            }
            try Data().write(to: root.appendingPathComponent("ready"))
        } catch { exit(4) }
        while true { Thread.sleep(forTimeInterval: 0.1) }
    })
    exit(5)
default:
    exit(1)
}
