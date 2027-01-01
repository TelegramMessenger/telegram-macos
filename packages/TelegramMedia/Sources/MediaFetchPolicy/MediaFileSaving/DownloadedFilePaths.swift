import PlatformServices
import TelegramMediaImages
import Foundation
import FoundationUtils
import TelegramCore
import TelegramRust
import SwiftSignalKit
import InAppSettings
import LockdownMode
import TelegramTheme

private let downloadsCopyQueue = Queue(name: "org.telegram.DownloadsCopy", qos: .userInitiated)
private let automaticDownloadsCopyQueue = Queue(name: "org.telegram.AutomaticDownloadsCopy", qos: .utility)

final class SavedCopy {
    static let running = Atomic<[[AnyHashable]: () -> SavedCopy?]>(value: [:])
    let lock = NSLock()
    var path: DownloadedPath?

    static func of(_ id: EngineMedia.Id, _ account: EnginePeer.Id) -> SavedCopy {
        var copy = SavedCopy()
        _ = running.modify {
            copy = $0[[account, id]]?() ?? copy
            return $0.filter { $0.value() != nil }.merging([[account, id]: { [weak copy] in copy }]) { $1 }
        }
        return copy
    }
}

private func downloadedPathTimestamp(_ value: TimeInterval) -> Int32 {
    value.isFinite ? Int32(min(max(value, Double(Int32.min)), Double(Int32.max))) : 0
}

func validDownloadedPath(_ paths: DownloadedFilesPaths, _ id: EngineMedia.Id) -> String? {
    guard let path = paths.path(for: id) else { return nil }
    let lastModified = downloadedPathTimestamp(FileManager.default.modificationDateForFileAtPath(path: path.downloadedPath)?.timeIntervalSince1970 ?? 0)
    return engineFileSize(path.downloadedPath) == path.size && lastModified == path.lastModified ? path.downloadedPath : nil
}

private struct StagedDownload {
    let path: String
    private let temporary: EngineTempBoxFile
    private let directory: String?

    init?(_ boxPath: String, name: String, for folder: String?, automatic: Bool) {
        let manager = FileManager.default
        let temporary = EngineTempBox.shared.tempFile(fileName: name)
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
            try EngineMediaBoxContent.copyItem(atPath: boxPath, toPath: path)
        } catch {
            remove()
            return nil
        }
        Platform.current.workspace.markDownloaded(URL(fileURLWithPath: path))
    }

    func remove() {
        EngineTempBox.shared.dispose(temporary)
        if let directory { try? FileManager.default.removeItem(atPath: directory) }
    }
}

func restoreDownloadFolder(_ folder: String, standard: String = AutomaticMediaDownloadSettings.defaultSettings.downloadFolder, home: String) {
    let manager = FileManager.default
    guard !manager.fileExists(atPath: folder) else { return }
    var input: [UInt8] = [0]
    input.append(counted: folder.utf8)
    input.append(counted: standard.utf8)
    input.append(counted: home.utf8)
    guard let out = telegram_export_text_name(11, input, input.count).bytes else { return }
    var reader = TelegramRustReader(out)
    guard reader.u8() == 1, let isStandard = reader.u8().map({ $0 == 1 }), let count = reader.count() else { return }
    let parents = (0 ..< count).compactMap { _ in reader.string() }
    guard let parent = parents.first(where: { manager.fileExists(atPath: $0) }) else { return }
    var check: [UInt8] = [1]
    check.append(counted: URL(fileURLWithPath: parent).followingLinks.path.utf8)
    check.append(counted: URL(fileURLWithPath: home).followingLinks.path.utf8)
    guard telegram_export_text_name(11, check, check.count).bytes?.first == 1 else { return }
    try? manager.createDirectory(atPath: folder, withIntermediateDirectories: isStandard)
}

public func copyToDownloads(_ file: TelegramMediaFile, engine: TelegramEngine, saveAnyway: Bool = false, automatic: Bool = false, home: String = NSHomeDirectory()) -> Signal<String?, NoError>  {
    guard lockdownFileRule(file, scope: .extended) != .never else { return .single(nil) }
    let queue = automatic ? automaticDownloadsCopyQueue : downloadsCopyQueue
    let copy = SavedCopy.of(file.fileId, engine.account.peerId)
    return combineLatest(queue: queue, downloadFilePath(file, engine), downloadedFilePaths(engine)) |> map { (expanded, paths) in
        guard lockdownFileRule(file, scope: .extended) != .never, case (let boxPath, let folder, let name)? = expanded else { return nil }
        let lockdown = LockdownMode.effectiveRule(for: .riskyFiles) != .allow
        let risky = lockdown && needsPreviewWarning(file)
        copy.lock.lock()
        defer { copy.lock.unlock() }
        let saved = copy.path.map(paths.withAddedPath) ?? paths
        if !saveAnyway, automatic || !risky, let path = validDownloadedPath(saved, file.fileId) { return path }
        func copied(_ name: PlatformDownloadName) -> String? { StagedDownload(boxPath, name: name.fileName, for: nil, automatic: automatic)?.path }
        func temporary() -> String? { copied(name) ?? copied(name.neutral) }
        if risky || lockdown && !saveAnyway { return temporary() }
        restoreDownloadFolder(folder, home: home)
        let staged = StagedDownload(boxPath, name: name.neutral.fileName, for: folder, automatic: automatic)
        defer { staged?.remove() }
        guard let source = staged?.path, let adopted = name.copy(in: folder, using: { try Platform.current.regularFiles.moveFile(source, toUnused: $0) }) else {
            guard !automatic, !saveAnyway, let path = temporary() else { return nil }
            try? FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: path)
            return path
        }
        let lastModified = FileManager.default.modificationDateForFileAtPath(path: adopted)?.timeIntervalSince1970 ?? FileManager.default.creationDateForFileAtPath(path: adopted)?.timeIntervalSince1970 ?? Date().timeIntervalSince1970
        let path = DownloadedPath(id: file.fileId, downloadedPath: adopted, size: Int64(EngineMediaBoxContent.contentSize(path: boxPath) ?? file.size ?? 0), lastModified: downloadedPathTimestamp(lastModified))
        copy.path = path
        _ = updateDownloadedFilePaths(engine, { $0.withAddedPath(path) }).start(completed: { withExtendedLifetime(copy) {} })
        return adopted
    }
}

private func downloadFilePath(_ file: TelegramMediaFile, _ engine: TelegramEngine) -> Signal<(String, String, PlatformDownloadName)?, NoError> {
    return combineLatest(engine.resources.data(resource: EngineMediaResource(file.resource)), automaticDownloadSettings(engine: engine)) |> take(1) |> map { data, settings in
        guard data.isComplete, let name = downloadName(file) else { return nil }
        return (data.storagePath, settings.downloadFolder, name)
    }
}
