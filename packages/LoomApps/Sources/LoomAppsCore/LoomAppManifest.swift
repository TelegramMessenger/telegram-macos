import Foundation
import TelegramRust
import LoomTelegramAPI

public struct LoomAppManifest: Equatable {
    public enum Failure: Error, Equatable {
        case invalidID
        case invalidTitle
        case unknownPermission(String)
        case tooManyPermissions
        case invalidSize
        case invalidManifest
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

    public let id: String
    public let title: String
    public let permissions: [String]
    public let width: Int
    public let height: Int

    public init(id: String, title: String, permissions: [String] = [], width: Int = LoomAppManifest.defaultWidth, height: Int = LoomAppManifest.defaultHeight) throws {
        guard Self.validID(id) else { throw Failure.invalidID }
        guard Self.validTitle(title) else { throw Failure.invalidTitle }
        let unique = Array(Set(permissions)).sorted()
        guard unique.count <= Self.maximumPermissions else { throw Failure.tooManyPermissions }
        if let unknown = unique.first(where: { !Self.allowedPermissions.contains($0) }) {
            throw Failure.unknownPermission(String(unknown.prefix(64)))
        }
        guard Self.widths.contains(width), Self.heights.contains(height) else { throw Failure.invalidSize }
        self.id = id
        self.title = title
        self.permissions = unique
        self.width = width
        self.height = height
    }

    public static var allowedPermissions: Set<String> { TelegramReadLibrary.allPermissions }

    public static func validID(_ id: String) -> Bool {
        guard (3...48).contains(id.utf8.count) else { return false }
        let input = Array(id.utf8)
        var empty: UInt8 = 0
        return telegram_loom_app_id(0, input, input.count, &empty, 0) == TELEGRAM_RUST_DONE
    }

    public static func validTitle(_ title: String) -> Bool {
        guard !title.isEmpty, title.count <= maximumTitleCharacters,
              title == title.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !title.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }
    }

    public static func validSource(_ source: String) -> Bool {
        !source.isEmpty && source.utf8.count <= maximumSourceBytes && !source.utf8.contains(0)
    }

    public static func iconSize(_ data: Data) -> (width: Int, height: Int)? {
        let signature: [UInt8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        let header: [UInt8] = [0x49, 0x48, 0x44, 0x52]
        let bytes = [UInt8](data.prefix(24))
        guard data.count <= maximumIconBytes, bytes.count == 24, bytes.starts(with: signature), bytes[12..<16].elementsEqual(header) else { return nil }
        let width = bytes[16..<20].reduce(0) { $0 << 8 | Int($1) }
        let height = bytes[20..<24].reduce(0) { $0 << 8 | Int($1) }
        guard iconPixels.contains(width), iconPixels.contains(height) else { return nil }
        return (width, height)
    }

    public static func validIcon(_ data: Data) -> Bool {
        iconSize(data) != nil
    }

    private static let permissionBytes = Array(allowedPermissions.joined(separator: "\0").utf8)

    public init(json: Data) throws {
        guard json.count <= Self.maximumManifestBytes else { throw Failure.invalidManifest }
        let input = Array(json) + Self.permissionBytes
        guard let result = telegram_loom_app_manifest(UInt64(json.count), input, input.count).bytes,
              let tag = result.first else { throw Failure.invalidManifest }
        if tag == 5 { throw Failure.unknownPermission(String(decoding: result.dropFirst(), as: UTF8.self)) }
        if tag != 0 {
            let failures: [Failure] = [.invalidID, .invalidTitle, .tooManyPermissions, .invalidSize]
            throw tag <= failures.count ? failures[Int(tag) - 1] : Failure.invalidManifest
        }
        let fields = result.dropFirst(5).split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        guard fields.count >= 2 else { throw Failure.invalidManifest }
        width = Int(result[1]) | Int(result[2]) << 8
        height = Int(result[3]) | Int(result[4]) << 8
        id = fields[0]
        title = fields[1]
        permissions = Array(fields.dropFirst(2))
    }

    public func json() -> Data {
        let object: [String: Any] = ["id": id, "title": title, "permissions": permissions, "width": width, "height": height]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }
}
