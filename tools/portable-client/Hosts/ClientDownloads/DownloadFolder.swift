import Foundation
import PlatformServices
import Postbox

public struct DownloadFolder {
    public let url: URL

    public init(_ url: URL) { self.url = url }

    public func keep(_ source: String, as name: DownloadName, saved: (URL) -> Void = { _ in }) throws -> URL {
        let files = FileManager.default
        guard files.isReadableFile(atPath: source) else { throw CocoaError(.fileReadNoSuchFile) }
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        for copy in 0 ..< 10_000 {
            let target = url.appendingPathComponent(name.text(copy, in: url), isDirectory: false)
            if files.fileExists(atPath: target.path) {
                if files.contentsEqual(atPath: source, andPath: target.path) { return target }
                continue
            }
            do {
                try MediaBoxContent.copyItem(atPath: source, toPath: target.path)
                saved(target)
                return target
            } catch let error as CocoaError where error.code == .fileWriteFileExists {}
        }
        throw CocoaError(.fileWriteFileExists)
    }

    public static func attributes(_ chosen: URL) -> [FileAttributeKey: AnyHashable]? {
        try? FileManager.default.attributesOfItem(atPath: chosen.followingLinks.path) as? [FileAttributeKey: AnyHashable]
    }

    public static func write(_ source: String, to chosen: URL, replacing seen: [FileAttributeKey: AnyHashable]?) throws {
        let files = FileManager.default, target = chosen.followingLinks
        var isFolder: ObjCBool = false
        guard files.isReadableFile(atPath: source) else { throw CocoaError(.fileReadNoSuchFile) }
        guard let seen, files.fileExists(atPath: target.path, isDirectory: &isFolder) else { return try MediaBoxContent.copyItem(atPath: source, toPath: target.path) }
        guard !isFolder.boolValue else { throw CocoaError(.fileWriteFileExists) }
        let folder = target.deletingLastPathComponent(), fresh = folder.appendingPathComponent(".\(UUID().uuidString)", isDirectory: false), old = folder.appendingPathComponent(".\(UUID().uuidString)", isDirectory: false)
        defer { try? files.removeItem(at: fresh) }
        try MediaBoxContent.copyItem(atPath: source, toPath: fresh.path)
        if let mode = try? files.attributesOfItem(atPath: target.path)[.posixPermissions] { try? files.setAttributes([.posixPermissions: mode], ofItemAtPath: fresh.path) }
        guard attributes(chosen) == seen else { throw CocoaError(.fileWriteFileExists) }
        try files.moveItem(at: target, to: old)
        do {
            try files.moveItem(at: fresh, to: target)
        } catch {
            try? files.moveItem(at: old, to: target)
            throw error
        }
        try? files.removeItem(at: old)
    }
}

public extension URL {
    var displayPath: String {
        #if os(Windows)
        path.replacingOccurrences(of: "/", with: "\\")
        #else
        path
        #endif
    }
}
