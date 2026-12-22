import Foundation

public enum UpdateDownloadsSweep {
    public static let folderName = "PersistentDownloads"

    public static func directory(bundleIdentifier: String, caches: URL) -> URL {
        caches.appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("org.sparkle-project.Sparkle", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    @discardableResult
    public static func sweep(_ root: URL, createdBefore cutoff: Date, keepingNewest: Bool, fileManager: FileManager = .default) -> [String] {
        sweep(root, createdBefore: cutoff, keepingNewest: keepingNewest, fileManager: fileManager) { entry in
            (try? entry.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        }
    }

    @discardableResult
    static func sweep(_ root: URL, createdBefore cutoff: Date, keepingNewest: Bool, fileManager: FileManager = .default, creationDate: (URL) -> Date?) -> [String] {
        let root = root.standardizedFileURL
        guard root.lastPathComponent == folderName, root.deletingLastPathComponent().lastPathComponent == "org.sparkle-project.Sparkle" else { return [] }
        guard let entries = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey], options: []) else { return [] }
        let dated = entries.compactMap { entry -> (url: URL, created: Date)? in
            guard let created = creationDate(entry) else { return nil }
            return (entry.standardizedFileURL, created)
        }
        let newest = keepingNewest ? dated.max(by: { $0.created < $1.created })?.url.path : nil
        var removed: [String] = []
        for entry in dated where entry.created < cutoff && entry.url.path != newest {
            guard entry.url.deletingLastPathComponent().path == root.path else { continue }
            if (try? fileManager.removeItem(at: entry.url)) != nil {
                removed.append(entry.url.lastPathComponent)
            }
        }
        return removed.sorted()
    }
}
