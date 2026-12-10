import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomUI

public struct LoomPluginExport {
    public let archive: Data
    public let digest: String
    public let signer: String?
    public let files: [String: Data]
    public let manifest: LoomPluginManifest
}

public enum LoomPluginArchive {
    public typealias Sign = (_ digest: Data) throws -> LoomPluginSignature

    private typealias Prepare = (Data, LoomAssetServiceInterface.Operation) throws -> [String: Data]
    private static let parserLock = NSLock()
    private static var prepare: Prepare?
    private static let checksums: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value >> 1) ^ (value & 1 == 0 ? 0 : 0xedb8_8320)
        }
        return value
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var sum = UInt32.max
        for byte in data {
            sum = (sum >> 8) ^ checksums[Int(UInt8(truncatingIfNeeded: sum) ^ byte)]
        }
        return ~sum
    }

    public static func installAssetService() {
        setParser { try LoomAssetClient.shared.files($0, operation: $1) }
        LoomPluginMetadata.installAssetService()
    }

    @_spi(LoomPluginTools)
    public static func installLocalParser(
        archive: @escaping (Data) throws -> [String: Data],
        installed: @escaping (Data) throws -> [String: Data]
    ) {
        setParser { data, operation in
            switch operation {
            case .archive: return try archive(data)
            case .installedPackage: return try installed(data)
            default: throw LoomAssetClient.Failure.malformed
            }
        }
    }

    private static func setParser(_ parser: @escaping Prepare) {
        parserLock.lock()
        prepare = parser
        parserLock.unlock()
    }

    public static func make(_ files: [String: Data], limit: Int = LoomPluginPackage.maxArchive) throws -> Data {
        guard (1...LoomPluginPackage.maxFiles).contains(files.count) else { throw LoomPluginError.invalid("A package holds 1 to \(LoomPluginPackage.maxFiles) files") }
        guard Set(files.keys.map { $0.lowercased() }).count == files.count else {
            throw LoomPluginError.invalid("Package members must have distinct names")
        }
        var body = Data()
        var directory = Data()
        for name in files.keys.sorted() {
            guard let file = files[name], LoomPluginPackage.allowedPath(name) else { throw LoomPluginError.invalid("Unsupported package member \(name)") }
            let nameBytes = Data(name.utf8)
            let limit = name == "signature.json" ? LoomPluginPackage.maxSignature : (name.hasPrefix("assets/") ? LoomPluginPackage.maxArchive : LoomPluginPackage.maxSource)
            guard file.count <= limit, file.count <= LoomPluginPackage.maxArchive - body.count - directory.count - 76 - nameBytes.count * 2 - 22 else {
                throw LoomPluginError.budget("The package or member \(name) exceeds its size limit")
            }
            if !name.hasPrefix("assets/") {
                guard !file.contains(0), String(data: file, encoding: .utf8) != nil else {
                    throw LoomPluginError.invalid("Package member \(name) must be UTF-8 source or metadata")
                }
            }
            let crc = crc32(file)
            let offset = body.count
            body.append(word: 0x04034b50)
            body.append(short: 20)
            body.append(short: 0x0800)
            body.append(short: 0)
            body.append(short: 0)
            body.append(short: 33)
            body.append(word: crc)
            body.append(word: UInt32(file.count))
            body.append(word: UInt32(file.count))
            body.append(short: UInt16(nameBytes.count))
            body.append(short: 0)
            body.append(nameBytes)
            body.append(file)
            directory.append(word: 0x02014b50)
            directory.append(short: 0x0314)
            directory.append(short: 20)
            directory.append(short: 0x0800)
            directory.append(short: 0)
            directory.append(short: 0)
            directory.append(short: 33)
            directory.append(word: crc)
            directory.append(word: UInt32(file.count))
            directory.append(word: UInt32(file.count))
            directory.append(short: UInt16(nameBytes.count))
            directory.append(short: 0)
            directory.append(short: 0)
            directory.append(short: 0)
            directory.append(short: 0)
            directory.append(word: 0o100644 << 16)
            directory.append(word: UInt32(offset))
            directory.append(nameBytes)
        }
        var out = body
        out.append(directory)
        out.append(word: 0x06054b50)
        out.append(short: 0)
        out.append(short: 0)
        out.append(short: UInt16(files.count))
        out.append(short: UInt16(files.count))
        out.append(word: UInt32(directory.count))
        out.append(word: UInt32(body.count))
        out.append(short: 0)
        guard out.count <= min(limit, LoomPluginPackage.maxArchive) else { throw LoomPluginError.budget("The package is over \(min(limit, LoomPluginPackage.maxArchive) >> 20) MiB") }
        return out
    }

    public static func export(files input: [String: Data], sign: Sign? = nil, verifier: LoomPluginPackage.VerifySignature? = nil,
                              compile: LoomPluginPackage.Compile? = nil, importModel: LoomPluginPackage.ImportModel? = nil,
                              decodeAudio: LoomPluginPackage.DecodeAudio? = nil) throws -> LoomPluginExport {
        var files = input.filter { $0.key != "integrity.sha256" && $0.key != "signature.json" && LoomPluginPackage.allowedPath($0.key) }
        let package = try LoomPluginPackage(files: files, development: true, compile: compile, importModel: importModel, decodeAudio: decodeAudio)
        let digest = LoomPluginPackage.hash(files)
        files["integrity.sha256"] = Data((digest + "\n").utf8)
        if let sign {
            guard let bytes = digestBytes(digest) else { throw LoomPluginError.invalid("Invalid package digest") }
            let signature = try sign(bytes)
            let encoded = try JSONEncoder().encode(signature)
            guard encoded.count <= LoomPluginPackage.maxSignature else { throw LoomPluginError.invalid("The signature is too large") }
            LoomPluginMetadata.remember(encoded, value: .record(["keyID": .string(signature.keyID),
                                                                 "signature": .string(signature.signature.base64EncodedString())]))
            files["signature.json"] = encoded
        }
        let archive = try make(files, limit: package.budget.packageBytes)
        var signer: String?
        if files["signature.json"] != nil, let verifier {
            signer = try LoomPluginPackage(files: files, verifier: verifier, compile: compile, importModel: importModel, decodeAudio: decodeAudio).signer
        } else {
            let checked = try LoomPluginPackage(files: files.filter { $0.key != "signature.json" }, development: true, compile: compile,
                                                importModel: importModel, decodeAudio: decodeAudio)
            guard checked.digest == digest else { throw LoomPluginError.invalid("Package integrity check failed") }
        }
        return LoomPluginExport(archive: archive, digest: digest, signer: signer, files: files, manifest: package.manifest)
    }

    public static func files(_ archive: Data) throws -> [String: Data] {
        try prepareFiles(archive, operation: .archive)
    }

    static func installedFiles(_ data: Data) throws -> [String: Data] {
        if LoomAssetArchivePayload.recognizes(data) { return try LoomAssetArchivePayload.decode(data) }
        return try prepareFiles(data, operation: .installedPackage)
    }

    static func installedPayload(_ files: [String: Data]) throws -> Data {
        try LoomAssetArchivePayload.encode(files)
    }

    private static func prepareFiles(_ data: Data, operation: LoomAssetServiceInterface.Operation) throws -> [String: Data] {
        parserLock.lock()
        let parser = prepare
        parserLock.unlock()
        guard let parser else { throw LoomPluginError.unavailable("Loom asset service is unavailable") }
        do {
            let files = try parser(data, operation)
            guard files.keys.allSatisfy(LoomPluginPackage.allowedPath) else {
                throw LoomPluginError.invalid("Package contains an unsupported member")
            }
            return files
        } catch let error as LoomAssetClient.Failure where error != .malformed {
            throw LoomCompilation.Failure(message: "Loom asset service is temporarily unavailable", transient: true)
        } catch {
            throw LoomPluginError.invalid("Invalid or unsupported plugin package")
        }
    }

    package static func digestBytes(_ text: String) -> Data? {
        guard text.utf8.count == 64 else { return nil }
        var bytes: [UInt8] = []
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return Data(bytes)
    }
}

private extension Data {
    mutating func append(short value: UInt16) {
        append(UInt8(value & 0xff))
        append(UInt8(value >> 8))
    }

    mutating func append(word value: UInt32) {
        append(short: UInt16(value & 0xffff))
        append(short: UInt16(value >> 16))
    }
}
