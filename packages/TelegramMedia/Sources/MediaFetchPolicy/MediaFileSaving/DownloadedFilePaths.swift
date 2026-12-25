import PlatformServices
import TelegramMediaImages
import Foundation
import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import LockdownMode
import PlatformServices
import TelegramTheme

private let downloadsCopyQueue = Queue(name: "org.telegram.DownloadsCopy", qos: .userInitiated)
private let automaticDownloadsCopyQueue = Queue(name: "org.telegram.AutomaticDownloadsCopy", qos: .utility)

private func downloadedPathTimestamp(_ value: TimeInterval) -> Int32 {
    guard value.isFinite else {
        return 0
    }
    return Int32(min(max(value, Double(Int32.min)), Double(Int32.max)))
}

func validDownloadedPath(_ paths: DownloadedFilesPaths, _ id: MediaId) -> String? {
    guard let path = paths.path(for: id) else {
        return nil
    }
    let lastModified = downloadedPathTimestamp(FileManager.default.modificationDateForFileAtPath(path: path.downloadedPath)?.timeIntervalSince1970 ?? 0)
    if fileSize(path.downloadedPath) == Int64(path.size), lastModified == path.lastModified {
        return path.downloadedPath
    }
    return nil
}

private struct StagedDownload {
    let path: String
    private let temporary: TempBoxFile
    private let directory: String?

    init?(_ boxPath: String, name: String, for folder: String?, automatic: Bool) {
        let manager = FileManager.default
        let temporary = TempBox.shared.tempFile(fileName: name)
        let hidden = "." + (Bundle.main.bundleIdentifier ?? "Telegram") + (automatic ? ".automatic-download" : ".download")
        #if canImport(Darwin)
        func volume(_ path: String) -> NSNumber? { (try? manager.attributesOfFileSystem(forPath: path))?[.systemNumber] as? NSNumber }
        directory = folder.flatMap { volume($0) == volume(temporary.path.nsstring.deletingLastPathComponent) ? nil : $0.nsstring.appendingPathComponent(hidden) }
        #else
        directory = folder?.nsstring.appendingPathComponent(hidden + "." + UUID().uuidString)
        #endif
        path = directory?.nsstring.appendingPathComponent(name) ?? temporary.path
        self.temporary = temporary
        do {
            if let directory {
                try? manager.removeItem(atPath: directory)
                try manager.createDirectory(atPath: directory, withIntermediateDirectories: false)
            }
            try MediaBoxContent.copyItem(atPath: boxPath, toPath: path)
        } catch {
            remove()
            return nil
        }
        Platform.current.workspace.markDownloaded(URL(fileURLWithPath: path))
    }

    func remove() {
        TempBox.shared.dispose(temporary)
        if let directory { try? FileManager.default.removeItem(atPath: directory) }
    }
}

private func normalizedPathComponents(_ url: URL) -> [String] {
    let prefix = url.path.hasPrefix("//") ? ["//"] : []
    let parts = prefix + url.pathComponents
    #if os(Windows)
    return parts.map { $0.lowercased() }
    #else
    return parts
    #endif
}

private func isSameDownloadPath(_ folder: String, _ standard: String) -> Bool {
    guard !folder.isEmpty, !standard.isEmpty else { return false }
    return normalizedPathComponents(URL(fileURLWithPath: folder).standardizedFileURL)
        == normalizedPathComponents(URL(fileURLWithPath: standard).standardizedFileURL)
}

func restoreDownloadFolder(_ folder: String, standard: String = AutomaticMediaDownloadSettings.defaultSettings.downloadFolder, home: String) {
    let manager = FileManager.default
    guard !folder.isEmpty, !home.isEmpty, !manager.fileExists(atPath: folder) else { return }
    #if os(Windows)
    let hasTraversal = folder.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..")
    #else
    let hasTraversal = folder.split(separator: "/").contains("..")
    #endif
    guard !hasTraversal else { return }
    let isStandard = isSameDownloadPath(folder, standard)
    let parents = sequence(first: folder.nsstring.deletingLastPathComponent) { path in
        let parent = path.nsstring.deletingLastPathComponent
        return isStandard && parent != path ? parent : nil
    }
    func components(_ path: String) -> [String] { normalizedPathComponents(URL(fileURLWithPath: path).followingLinks) }
    guard let parent = parents.first(where: { manager.fileExists(atPath: $0) }), components(parent).starts(with: components(home)) else { return }
    try? manager.createDirectory(atPath: folder, withIntermediateDirectories: isStandard)
}

public func copyToDownloads(_ file: TelegramMediaFile, postbox: Postbox, saveAnyway: Bool = false, automatic: Bool = false, home: String = NSHomeDirectory()) -> Signal<String?, NoError>  {
    guard lockdownFileRule(file, scope: .extended) != .never else { return .single(nil) }
    let path = downloadFilePath(file, postbox)
    let queue = automatic ? automaticDownloadsCopyQueue : downloadsCopyQueue
    return combineLatest(queue: queue, path, downloadedFilePaths(postbox)) |> map { (expanded, paths) in
        guard lockdownFileRule(file, scope: .extended) != .never, case (let boxPath, let folder, let name)? = expanded else {
            return nil
        }
        let id = file.fileId
        let lockdown = LockdownMode.effectiveRule(for: .riskyFiles) != .allow
        let risky = lockdown && needsPreviewWarning(file)
        if !saveAnyway, automatic || !risky, let path = validDownloadedPath(paths, id) {
            return path
        }
        let staysTemporary = risky || lockdown && !saveAnyway
        if !staysTemporary { restoreDownloadFolder(folder, home: home) }
        let named = staysTemporary ? StagedDownload(boxPath, name: name.fileName, for: nil, automatic: automatic) : nil
        guard let staged = named ?? StagedDownload(boxPath, name: name.neutral.fileName, for: staysTemporary ? nil : folder, automatic: automatic) else {
            return nil
        }
        if staysTemporary {
            return staged.path
        }
        defer { staged.remove() }
        guard let adopted = name.copy(in: folder, using: { try Platform.current.regularFiles.moveFile(staged.path, toUnused: $0) }) else {
            return nil
        }
        
        let lastModified = FileManager.default.modificationDateForFileAtPath(path: adopted)?.timeIntervalSince1970 ?? FileManager.default.creationDateForFileAtPath(path: adopted)?.timeIntervalSince1970 ?? Date().timeIntervalSince1970
        
        let fs = MediaBoxContent.contentSize(path: boxPath)
        let fileSize = fs ?? file.size ?? 0
        let path = DownloadedPath(id: id, downloadedPath: adopted, size: Int64(fileSize), lastModified: downloadedPathTimestamp(lastModified))
        
        _ = updateDownloadedFilePaths(postbox, {
            $0.withAddedPath(path)
        }).start()
        
        return adopted
    }
}

private func downloadFilePath(_ file: TelegramMediaFile, _ postbox: Postbox) -> Signal<(String, String, PlatformDownloadName)?, NoError> {
    return combineLatest(postbox.mediaBox.resourceData(file.resource), automaticDownloadSettings(postbox: postbox)) |> take(1) |> map { data, settings in
        guard data.complete, let name = downloadName(file, nameless: data.storagePath.nsstring.lastPathComponent) else { return nil }
        return (data.storagePath, settings.downloadFolder, name)
    }
}
