import Foundation
import CryptoKit

guard CommandLine.arguments.count > 1 else {
    FileHandle.standardError.write("usage: sign.swift <file> [private key path]\n".data(using: .utf8)!)
    exit(2)
}
let file = CommandLine.arguments[1]
let path = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : NSHomeDirectory() + "/.credentials/macostgs-emoji-ed25519.key"
guard let text = try? String(contentsOfFile: path, encoding: .utf8), let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw), let data = FileManager.default.contents(atPath: file) else {
    FileHandle.standardError.write("cannot read the key or the file\n".data(using: .utf8)!)
    exit(1)
}
print(try key.signature(for: data).base64EncodedString())
