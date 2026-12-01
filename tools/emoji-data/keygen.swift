import Foundation
import CryptoKit

let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSHomeDirectory() + "/.credentials/macostgs-emoji-ed25519.key"
if FileManager.default.fileExists(atPath: path) {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8), let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
        FileHandle.standardError.write("\(path) exists but is not an Ed25519 key\n".data(using: .utf8)!)
        exit(1)
    }
    print(key.publicKey.rawRepresentation.base64EncodedString())
    exit(0)
}
let key = Curve25519.Signing.PrivateKey()
try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
guard FileManager.default.createFile(atPath: path, contents: (key.rawRepresentation.base64EncodedString() + "\n").data(using: .utf8), attributes: [.posixPermissions: 0o600]) else {
    FileHandle.standardError.write("cannot write \(path)\n".data(using: .utf8)!)
    exit(1)
}
print(key.publicKey.rawRepresentation.base64EncodedString())
