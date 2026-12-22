import Foundation
#if canImport(Glibc)
import Glibc
#endif

public struct FreedesktopTrash {
    public struct Entry: Equatable {
        public let originalURL: URL
        public let trashedURL: URL
        public let infoURL: URL

        public init(originalURL: URL, trashedURL: URL, infoURL: URL) {
            self.originalURL = originalURL
            self.trashedURL = trashedURL
            self.infoURL = infoURL
        }
    }

    public enum TrashError: Error, Equatable {
        case missingSource
        case invalidTrashDirectory
        case writeFailed
        case moveFailed
    }

    private let dataHome: URL
    private let uid: Int
    private let volumeRoot: (URL) -> URL?
    private let now: () -> Date
    private let move: (URL, URL) throws -> Void

    public static func currentUID() -> Int {
#if canImport(Glibc)
        return Int(getuid())
#else
        return 0
#endif
    }

    public init(dataHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/Trash", isDirectory: true),
                uid: Int = FreedesktopTrash.currentUID(),
                volumeRoot: @escaping (URL) -> URL? = { _ in nil },
                now: @escaping () -> Date = Date.init,
                move: ((URL, URL) throws -> Void)? = nil) {
        self.dataHome = dataHome
        self.uid = uid
        self.volumeRoot = volumeRoot
        self.now = now
        self.move = move ?? { try FileManager.default.moveItem(at: $0, to: $1) }
    }

    public func move(_ url: URL) throws -> Entry {
        let manager = FileManager.default
        let source = url.standardizedFileURL
        guard manager.fileExists(atPath: source.path) else {
            throw TrashError.missingSource
        }
        let root = trashRoot(for: source)
        let files = root.appendingPathComponent("files", isDirectory: true)
        let info = root.appendingPathComponent("info", isDirectory: true)
        do {
            try manager.createDirectory(at: files, withIntermediateDirectories: true)
            try manager.createDirectory(at: info, withIntermediateDirectories: true)
        } catch {
            throw TrashError.invalidTrashDirectory
        }

        var index = 0
        let originalName = source.lastPathComponent.isEmpty ? "unnamed" : source.lastPathComponent
        while true {
            let name = Self.candidateName(originalName, index: index)
            let trashedURL = files.appendingPathComponent(name)
            let infoURL = info.appendingPathComponent(name + ".trashinfo")
            if manager.fileExists(atPath: trashedURL.path) || manager.fileExists(atPath: infoURL.path) {
                index += 1
                continue
            }
            let body = "[Trash Info]\nPath=\(Self.percentEncoded(source.path))\nDeletionDate=\(Self.deletionDate(now()))\n"
            do {
                try Data(body.utf8).write(to: infoURL, options: .atomic)
            } catch {
                throw TrashError.writeFailed
            }
            do {
                try move(source, trashedURL)
            } catch {
                try? manager.removeItem(at: infoURL)
                throw TrashError.moveFailed
            }
            return Entry(originalURL: source, trashedURL: trashedURL, infoURL: infoURL)
        }
    }

    private func trashRoot(for source: URL) -> URL {
        guard let root = volumeRoot(source) else {
            return dataHome
        }
        return root.appendingPathComponent(".Trash-\(uid)", isDirectory: true)
    }

    static func candidateName(_ name: String, index: Int) -> String {
        guard index > 0 else { return name }
        let ns = name as NSString
        let ext = ns.pathExtension
        let stem = ns.deletingPathExtension
        if ext.isEmpty || stem.isEmpty {
            return "\(name).\(index)"
        }
        return "\(stem).\(index).\(ext)"
    }

    static func deletionDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.string(from: date)
    }

    static func percentEncoded(_ path: String) -> String {
        let hex = Array("0123456789ABCDEF")
        var result = ""
        for byte in path.utf8 {
            let unreserved = (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || (byte >= 0x30 && byte <= 0x39) || byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E || byte == 0x2F
            if unreserved {
                result.append(Character(UnicodeScalar(byte)))
            } else {
                result.append("%")
                result.append(hex[Int(byte >> 4)])
                result.append(hex[Int(byte & 0x0F)])
            }
        }
        return result
    }
}
