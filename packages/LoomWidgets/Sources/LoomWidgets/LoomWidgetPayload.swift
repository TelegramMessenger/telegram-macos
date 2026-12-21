import CommonCrypto
import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomCore
import LoomCompilerXPC
import LoomUI

public enum LoomWidgetPayload {
    public static let supportedVersion = 1
    public static let maximumSourceBytes = LoomWidgetProfile.maximumSourceBytes
    public static let maximumStateBytes = 16 * 1024

    public struct Spec: Equatable {
        public let package: LoomWidgetPackage
        public let version: Int
        public let state: [String: Value]

        public var source: String { package.source }
        public var key: String { package.key }
    }

    public enum Rejection: Error, Equatable {
        case bytecode
        case unsupportedVersion(Int)
        case tooLarge
        case binary
        case empty
        case badState
        case badPackage
    }

    public static func parse(source: String, version: Int, stateJSON: String?) -> Result<Spec, Rejection> {
        parse(package: .single(source), version: version, stateJSON: stateJSON)
    }

    public static func parse(entry: String, files: [String: String], version: Int, stateJSON: String?) -> Result<Spec, Rejection> {
        guard let package = LoomWidgetPackage(entry: entry, files: files) else { return .failure(.badPackage) }
        return parse(package: package, version: version, stateJSON: stateJSON)
    }

    static func parse(package: LoomWidgetPackage, version: Int, stateJSON: String?) -> Result<Spec, Rejection> {
        parse(package: package, version: version, stateJSON: stateJSON, parseState: {
            try LoomAssetClient.shared.value($0, operation: .widgetState)
        })
    }

    static func parse(
        source: String, version: Int, stateJSON: String?,
        parseState: (Data) throws -> LoomAssetValue
    ) -> Result<Spec, Rejection> {
        parse(package: .single(source), version: version, stateJSON: stateJSON, parseState: parseState)
    }

    static func parse(
        package: LoomWidgetPackage, version: Int, stateJSON: String?,
        parseState: (Data) throws -> LoomAssetValue
    ) -> Result<Spec, Rejection> {
        guard version == supportedVersion else { return .failure(.unsupportedVersion(version)) }
        for source in package.files.values {
            if source.utf8.starts(with: Document.magic) { return .failure(.bytecode) }
            guard source.utf8.count <= maximumSourceBytes else { return .failure(.tooLarge) }
            guard !source.utf8.contains(0) else { return .failure(.binary) }
        }
        guard package.files.values.reduce(0, { $0 + $1.utf8.count }) <= LoomWidgetProfile.maximumPackageBytes else { return .failure(.tooLarge) }
        guard !package.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(.empty) }
        var state: [String: Value] = [:]
        if let stateJSON, !stateJSON.isEmpty {
            guard stateJSON.utf8.count <= maximumStateBytes else { return .failure(.tooLarge) }
            guard case let .record(fields)? = try? parseState(Data(stateJSON.utf8)) else { return .failure(.badState) }
            state = fields.mapValues(\.loomValue)
        }
        return .success(Spec(package: package, version: version, state: state))
    }
}

public struct LoomWidgetPackage: Equatable {
    public static let singleEntry = "documents/widget.loom"

    public let entry: String
    public let files: [String: String]
    public let key: String

    public var source: String { files[entry] ?? "" }
    public var isSingleFile: Bool { files.count == 1 }

    public static func single(_ source: String) -> LoomWidgetPackage {
        LoomWidgetPackage(entry: singleEntry, files: [singleEntry: source], key: source)
    }

    private init(entry: String, files: [String: String], key: String) {
        self.entry = entry
        self.files = files
        self.key = key
    }

    public init?(entry: String, files: [String: String]) {
        guard files[entry] != nil, (1...LoomWidgetProfile.maximumPackageDocuments).contains(files.count),
              files.keys.allSatisfy(LoomWidgetPackage.validPath) else { return nil }
        if files.count == 1 {
            self.init(entry: entry, files: files, key: files[entry] ?? "")
        } else {
            self.init(entry: entry, files: files, key: "package:" + LoomWidgetPackage.digest(entry: entry, files: files))
        }
    }

    static func digest(entry: String, files: [String: String]) -> String {
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        func append(_ text: String) {
            let count = UInt64(text.utf8.count)
            let length = (0 ..< 8).map { UInt8(truncatingIfNeeded: count >> (56 - 8 * UInt64($0))) }
            _ = CC_SHA256_Update(&context, length, CC_LONG(length.count))
            var bytes = Array(text.utf8)
            _ = CC_SHA256_Update(&context, &bytes, CC_LONG(bytes.count))
        }
        append(entry)
        for (path, text) in files.sorted(by: { $0.key < $1.key }) {
            append(path)
            append(text)
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func validPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return path.hasPrefix("documents/") && path.hasSuffix(".loom") && path.utf8.count <= 200 && parts.count <= 6 &&
            parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." } && !path.contains("\\")
    }

    public func module(_ path: String, importer: String?) throws -> LoomModuleSource {
        guard !path.hasPrefix("/"), path.utf8.count <= 200, !path.contains("\\") else {
            throw LoomCompilation.Failure(message: "Invalid module path \(path)")
        }
        let base = (importer ?? entry).split(separator: "/").dropLast().joined(separator: "/")
        let member = String((("/" + base + "/" + path) as NSString).standardizingPath.dropFirst())
        guard LoomWidgetPackage.validPath(member), let text = files[member] else {
            throw LoomCompilation.Failure(message: "Module \(path) is not in the package documents")
        }
        return LoomModuleSource(id: member, text: text)
    }
}
