import Foundation
import LoomTelegramAPI
import TelegramRust

public struct LoomAppManifest: Equatable {
    public enum Failure: Error, Equatable {
        case invalidID, invalidTitle, unknownPermission(String), tooManyPermissions, invalidSize, invalidManifest
    }

    public static let maximumManifestBytes = 16 * 1024
    public static let maximumSourceBytes = 256 * 1024
    public static let maximumIconBytes = 256 * 1024
    public static let iconPixels = 16...1024
    public static let maximumTitleCharacters = 48
    public static let maximumPermissions = 16
    public static let widths = 240...1600
    public static let heights = 160...1200
    public static let defaultWidth = 360
    public static let defaultHeight = 520
    public static var allowedPermissions: Set<String> { TelegramReadLibrary.allPermissions }
    static let permissionBytes = Array(allowedPermissions.joined(separator: "\0").utf8)

    public let id: String
    public let title: String
    public let permissions: [String]
    public let width: Int
    public let height: Int

    public init(id: String, title: String, permissions: [String] = [], width: Int = LoomAppManifest.defaultWidth, height: Int = LoomAppManifest.defaultHeight) throws {
        try self.init(decoded: Self.answer(1, Self.pack(id, title, permissions, width, height) + Self.permissionBytes))
    }

    public init(json: Data) throws {
        try self.init(decoded: Self.answer(UInt64(json.count) << 3, Array(json) + Self.permissionBytes))
    }

    private init(decoded result: [UInt8]?) throws {
        guard let result, let tag = result.first else { throw Failure.invalidManifest }
        if tag == 5 { throw Failure.unknownPermission(String(decoding: result.dropFirst(), as: UTF8.self)) }
        let failures: [Failure] = [.invalidID, .invalidTitle, .tooManyPermissions, .invalidSize]
        if tag != 0 { throw tag <= failures.count ? failures[Int(tag) - 1] : Failure.invalidManifest }
        let fields = result.dropFirst(5).split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        guard fields.count >= 2 else { throw Failure.invalidManifest }
        width = Int(result[1]) | Int(result[2]) << 8
        height = Int(result[3]) | Int(result[4]) << 8
        id = fields[0]
        title = fields[1]
        permissions = Array(fields.dropFirst(2))
    }

    static func answer(_ op: UInt64, _ input: [UInt8]) -> [UInt8]? {
        telegram_loom_app_manifest(op, input, input.count).bytes
    }

    private static func pack(_ id: String, _ title: String, _ permissions: [String], _ width: Int, _ height: Int) -> [UInt8] {
        var input: [UInt8] = []
        input.append(littleEndian: Int64(width))
        input.append(littleEndian: Int64(height))
        input.append(strings: [id, title] + permissions)
        return input
    }

    private static func check(_ op: UInt64, _ text: String) -> Bool {
        var empty: UInt8 = 0
        return telegram_loom_app_id(op, Array(text.utf8), text.utf8.count, &empty, 0) == TELEGRAM_RUST_DONE
    }

    public static func validID(_ id: String) -> Bool { check(0, id) }
    public static func validTitle(_ title: String) -> Bool { check(1, title) }
    public static func validSource(_ source: String) -> Bool { check(2, source) }
    public static func validIcon(_ data: Data) -> Bool { iconSize(data) != nil }

    public static func iconSize(_ data: Data) -> (width: Int, height: Int)? {
        var out = [UInt8](repeating: 0, count: 8)
        guard telegram_loom_app_id(3, Array(data), data.count, &out, 8) == TELEGRAM_RUST_DONE else { return nil }
        var reader = TelegramRustReader(out)
        return reader.count().flatMap { width in reader.count().map { (width, $0) } }
    }

    public func json() -> Data {
        Data(Self.answer(2, Self.pack(id, title, permissions, width, height)) ?? [])
    }
}

extension [UInt8] {
    mutating func append(strings: [String]) {
        append(littleEndian: UInt32(strings.count))
        for text in strings { append(counted: text.utf8) }
    }
}
