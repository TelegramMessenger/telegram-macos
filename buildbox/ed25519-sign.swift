import CryptoKit
import Foundation

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

func decoded(_ text: String, count: Int, what: String) -> Data {
    guard let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), data.count == count else {
        fail("\(what) must be \(count) bytes in base64")
    }
    return data
}

func stored(_ value: String) -> String {
    if FileManager.default.fileExists(atPath: value) {
        guard let text = try? String(contentsOfFile: value, encoding: .utf8) else {
            fail("can't read \(value)")
        }
        return text
    }
    return value
}

func privateKey(_ path: String) -> Curve25519.Signing.PrivateKey {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        fail("can't read the private key at \(path)")
    }
    guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: decoded(text, count: 32, what: "the private key")) else {
        fail("\(path) is not an Ed25519 private key")
    }
    return key
}

func archive(_ path: String) -> Data {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else {
        fail("can't read \(path)")
    }
    return data
}

let usage = "usage: ed25519-sign.swift generate <private key file> | public <private key file> | sign <archive> <private key file> | sign-feed <appcast.xml> <private key file> | verify <archive> <signature> <public key or its file>"
let arguments = Array(CommandLine.arguments.dropFirst())

switch arguments.first {
case "generate" where arguments.count == 2:
    let path = arguments[1]
    guard !FileManager.default.fileExists(atPath: path) else {
        fail("\(path) already exists; a new key would make every installed build refuse updates signed with the old one")
    }
    let key = Curve25519.Signing.PrivateKey()
    guard FileManager.default.createFile(atPath: path, contents: Data((key.rawRepresentation.base64EncodedString() + "\n").utf8), attributes: [.posixPermissions: 0o600]) else {
        fail("can't write \(path)")
    }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "public" where arguments.count == 2:
    print(privateKey(arguments[1]).publicKey.rawRepresentation.base64EncodedString())
case "sign" where arguments.count == 3:
    guard let signature = try? privateKey(arguments[2]).signature(for: archive(arguments[1])) else {
        fail("signing failed")
    }
    print(signature.base64EncodedString())
case "sign-feed" where arguments.count == 3:
    let path = arguments[1]
    var content = archive(path)
    let prefix = Data("<!-- sparkle-signatures:\n".utf8)
    if let range = content.range(of: prefix, options: .backwards), let trailer = String(data: content[range.upperBound...], encoding: .utf8) {
        let lines = trailer.components(separatedBy: "\n")
        if lines.count == 4, lines[0].hasPrefix("edSignature: "), lines[1].hasPrefix("length: "), lines[2] == "-->", lines[3].isEmpty {
            content = content.subdata(in: content.startIndex ..< range.lowerBound)
        }
    }
    guard XMLParser(data: content).parse() else {
        fail("\(path) is not a valid XML feed")
    }
    if content.last != 10 {
        content.append(10)
    }
    guard let signature = try? privateKey(arguments[2]).signature(for: content) else {
        fail("signing failed")
    }
    var signed = content
    signed.append(Data("<!-- sparkle-signatures:\nedSignature: \(signature.base64EncodedString())\nlength: \(content.count)\n-->\n".utf8))
    do {
        try signed.write(to: URL(fileURLWithPath: path), options: .atomic)
    } catch {
        fail("can't write \(path): \(error.localizedDescription)")
    }
case "verify" where arguments.count == 4:
    guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: decoded(stored(arguments[3]), count: 32, what: "the public key")) else {
        fail("that is not an Ed25519 public key")
    }
    guard key.isValidSignature(decoded(arguments[2], count: 64, what: "the signature"), for: archive(arguments[1])) else {
        fail("the signature doesn't match")
    }
    print("Verified OK")
default:
    fail(usage)
}
