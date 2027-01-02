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
    var input: [UInt8] = [2]
    input.append(littleEndian: value.bitPattern)
    guard let bytes = telegram_export_text_name(11, input, input.count).bytes else { return 0 }
    var reader = TelegramRustReader(bytes)
    return reader.word(Int32.self) ?? 0
}

func validDownloadedPath(_ paths: DownloadedFilesPaths?, _ id: EngineMedia.Id, latest: DownloadedPath? = nil) -> String? {
    guard let path = latest ?? paths?.paths.first(where: { $0.id == id }), path.id == id,
          let attributes = try? FileManager.default.attributesOfItem(atPath: path.downloadedPath) else { return nil }
    let size = attributes[.type] as? FileAttributeType == .typeSymbolicLink ? 0 : (attributes[.size] as? NSNumber)?.int64Value
    guard size == path.size else { return nil }
    let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    return downloadedPathTimestamp(modified) == path.lastModified ? path.downloadedPath : nil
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
    let download = combineLatest(engine.resources.data(resource: EngineMediaResource(file.resource)), automaticDownloadSettings(engine: engine)) |> take(1)
    let saved = engine.data.get(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.downloadedPaths))
    return combineLatest(queue: queue, download, saved) |> map { download, entry in
        let (data, settings) = download
        guard data.isComplete, lockdownFileRule(file, scope: .extended) != .never, let name = downloadName(file) else { return nil }
        let boxPath = data.storagePath
        let folder = settings.downloadFolder
        let lockdown = LockdownMode.effectiveRule(for: .riskyFiles) != .allow
        let risky = lockdown && needsPreviewWarning(file)
        copy.lock.lock()
        defer { copy.lock.unlock() }
        if !saveAnyway, automatic || !risky {
            let paths = copy.path == nil ? entry?.get(DownloadedFilesPaths.self) : nil
            if let path = validDownloadedPath(paths, file.fileId, latest: copy.path) { return path }
        }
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
        _ = updateDownloadedFilePaths(engine, path).start(completed: { withExtendedLifetime(copy) {} })
        return adopted
    }
}
