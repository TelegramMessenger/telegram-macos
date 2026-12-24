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

public func copyToDownloads(_ file: TelegramMediaFile, postbox: Postbox, saveAnyway: Bool = false, automatic: Bool = false) -> Signal<String?, NoError>  {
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
        if risky || lockdown && !saveAnyway {
            let temporary = TempBox.shared.tempFile(fileName: name.fileName)
            do {
                try MediaBoxContent.copyItem(atPath: boxPath, toPath: temporary.path)
                Platform.current.workspace.markDownloaded(URL(fileURLWithPath: temporary.path))
                return temporary.path
            } catch {
                TempBox.shared.dispose(temporary)
                return nil
            }
        }
        guard let adopted = name.copy(in: folder, using: { destination in
            try MediaBoxContent.copyItem(atPath: boxPath, toPath: destination)
        }) else {
            return nil
        }
        Platform.current.workspace.markDownloaded(URL(fileURLWithPath: adopted))
        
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
        guard data.complete, let name = PlatformDownloadName(file.fileName ?? data.storagePath.nsstring.lastPathComponent, fallbackExtension: fileExt(file.mimeType)) else { return nil }
        return (data.storagePath, settings.downloadFolder, name)
    }
}
