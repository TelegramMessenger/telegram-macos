import TelegramMediaImages
import MediaFetchPolicy
import Foundation
import FoundationUtils
import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import InAppSettings
import LockdownMode
import TelegramTheme

private let downloadsCopyQueue = Queue(name: "org.telegram.DownloadsCopy", qos: .userInitiated)
private let automaticDownloadsCopyQueue = Queue(name: "org.telegram.AutomaticDownloadsCopy", qos: .utility)

private func downloadedPathTimestamp(_ value: TimeInterval) -> Int32 {
    guard value.isFinite else {
        return 0
    }
    return Int32(min(max(value, Double(Int32.min)), Double(Int32.max)))
}

private func copyToUnusedPath(_ boxPath: String, _ preferred: String) -> String? {
    let base = preferred.nsstring.deletingPathExtension
    let ext = preferred.nsstring.pathExtension
    var candidate = preferred
    var index = 1
    while index < 10000 {
        if !FileManager.default.fileExists(atPath: candidate, isDirectory: nil) {
            do {
                try MediaBoxContent.copyItem(atPath: boxPath, toPath: candidate)
                return candidate
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
            } catch {
                return nil
            }
        }
        candidate = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
        index += 1
    }
    return nil
}

public func copyToDownloads(_ file: TelegramMediaFile, postbox: Postbox, saveAnyway: Bool = false, automatic: Bool = false) -> Signal<String?, NoError>  {
    guard lockdownFileRule(file, scope: .extended) != .never else { return .single(nil) }
    let path = downloadFilePath(file, postbox)
    let queue = automatic ? automaticDownloadsCopyQueue : downloadsCopyQueue
    if LockdownMode.effectiveRule(for: .riskyFiles) != .allow {
        return path |> deliverOn(queue) |> map { paths -> String? in
            guard lockdownFileRule(file, scope: .extended) != .never, let (source, destination) = paths else { return nil }
            let temporary = TempBox.shared.tempFile(fileName: (destination as NSString).lastPathComponent)
            do {
                try MediaBoxContent.copyItem(atPath: source, toPath: temporary.path)
                FileQuarantine.mark(temporary.path)
                return temporary.path
            } catch {
                TempBox.shared.dispose(temporary)
                return nil
            }
        }
    }
    return combineLatest(queue: queue, path, downloadedFilePaths(postbox)) |> map { (expanded, paths) in
        guard lockdownFileRule(file, scope: .extended) != .never, case (let boxPath, let preferred)? = expanded else {
            return nil
        }
        let id = file.fileId
        if let path = paths.path(for: id), !saveAnyway {
            let lastModified = downloadedPathTimestamp(FileManager.default.modificationDateForFileAtPath(path: path.downloadedPath)?.timeIntervalSince1970 ?? 0)
            if fileSize(path.downloadedPath) == Int64(path.size), lastModified == path.lastModified {
                return path.downloadedPath
            }
        }
        guard let adopted = copyToUnusedPath(boxPath, preferred) else {
            return nil
        }
        FileQuarantine.mark(adopted)
        
        let lastModified = FileManager.default.modificationDateForFileAtPath(path: adopted)?.timeIntervalSince1970 ?? FileManager.default.creationDateForFileAtPath(path: adopted)?.timeIntervalSince1970 ?? Date().timeIntervalSince1970
        
        let fs = MediaBoxContent.contentSize(path: boxPath)
        let fileSize = fs ?? file.size ?? 0
        let path = DownloadedPath(id: id, downloadedPath: adopted, size: Int64(fileSize), lastModified: downloadedPathTimestamp(lastModified))
        
        _ = updateDownloadedFilePaths(postbox, {
            $0.withAddedPath(path)
        }).start()
        
        return adopted
    }
    
//    return downloadFilePath(file, postbox) |> deliverOn(resourcesQueue) |> map { (boxPath, adopted) in
//        var adopted = adopted
//        var i:Int = 1
//        let deletedPathExt = adopted.nsstring.deletingPathExtension
//        while FileManager.default.fileExists(atPath: adopted, isDirectory: nil) {
//            let ext = adopted.nsstring.pathExtension
//            let box = FileManager.xattrStringValue(forKey: TelegramFileMediaBoxPath, at: URL(fileURLWithPath: adopted))
//            if box == boxPath {
//                return
//            }
//
//            adopted = "\(deletedPathExt) (\(i)).\(ext)"
//            i += 1
//        }
//
//        try? FileManager.default.copyItem(atPath: boxPath, toPath: adopted)
//        FileManager.setXAttrStringValue(boxPath, forKey: TelegramFileMediaBoxPath, at: URL(fileURLWithPath: adopted))
//    }
//
}

public func downloadFilePath(_ file: TelegramMediaFile, _ postbox: Postbox) -> Signal<(String, String)?, NoError> {
    return combineLatest(postbox.mediaBox.resourceData(file.resource), automaticDownloadSettings(postbox: postbox)) |> take(1) |> mapToSignal { data, settings -> Signal< (String, String)?, NoError> in
        if data.complete {
            let fileName = (file.fileName ?? data.storagePath.nsstring.lastPathComponent).fixedFileName
            var ext = fileName.nsstring.pathExtension
            if ext.isEmpty {
                ext = fileExt(file.mimeType) ?? ""
            }
            if !ext.isEmpty {
                return .single((data.storagePath, "\(settings.downloadFolder)/\(fileName.nsstring.deletingPathExtension).\(ext)"))
            } else {
                return .single((data.storagePath, "\(settings.downloadFolder)/\(fileName.nsstring.deletingPathExtension)"))
            }
        } else {
            return .single(nil)
        }
    }
}

public func fileFinderPath(_ file: TelegramMediaFile, _ postbox: Postbox) -> Signal<String?, NoError> {
    guard lockdownFileRule(file, scope: .extended) != .never else { return .single(nil) }
    if LockdownMode.effectiveRule(for: .riskyFiles) != .allow {
        return downloadFilePath(file, postbox) |> map { $0?.0 }
    }
    return combineLatest(downloadFilePath(file, postbox), downloadedFilePaths(postbox)) |> map { (expanded, paths) in
        guard let (_, adopted) = expanded else {
            return nil
        }
        if let id = file.id {
            do {
                
                if let path = paths.path(for: id) {
                    let lastModified = downloadedPathTimestamp(FileManager.default.modificationDateForFileAtPath(path: path.downloadedPath)?.timeIntervalSince1970 ?? 0)
                    if fileSize(path.downloadedPath) == Int64(path.size), lastModified == path.lastModified {
                       return path.downloadedPath
                    }
                }
                
                return adopted
            }
        } else {
            return nil
        }
    }
}
