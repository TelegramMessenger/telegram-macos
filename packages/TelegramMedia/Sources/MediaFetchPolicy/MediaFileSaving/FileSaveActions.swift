import TelegramMediaImages
import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import LoomCore
import LoomUI
import PlatformServices
import TelegramTheme
import TelegramUtils
import TelegramContext

public func saveAs(_ file: TelegramMediaFile, account: Account) {
    let name = account.postbox.mediaBox.resourceData(file.resource) |> take(1) |> mapToSignal { data -> Signal<(String, String), NoError> in
        guard data.complete else {
            return .complete()
        }
        if let ext = file.fileName?.pathWithSingleSlashes.pathExtension, !ext.isEmpty {
            return .single((data.storagePath, ext))
        }
        let ext = data.storagePath.nsstring.pathExtension
        return resourceType(mimeType: file.mimeType) |> map { type in
            return (data.storagePath, type == "*" || type == nil ? (ext.isEmpty ? "file" : ext) : type!)
        }
    } |> deliverOnMainQueue

    guard let window = MediaFileSavingHooks.shared.activeWindow() else { return }
    confirmLockdownFileExport(file, for: window) { confirmed in
        if confirmed {
            _ = name.start(next: { path, ext in
                guard lockdownFileRule(file, scope: .extended) != .never else { return }
                MediaFileSavingHooks.shared.savePanel(path, ext, window, file.fileName)
            })
        }
    }
}

public func saveAs(_ file: TelegramMediaFile, context: any AccountContextProtocol, message: Message) {
    let extSignal: Signal<String, NoError>
    if let ext = file.fileName?.pathWithSingleSlashes.pathExtension, !ext.isEmpty {
        extSignal = .single(ext)
    } else {
        extSignal = resourceType(mimeType: file.mimeType) |> map { type in
            return type == "*" || type == nil ? "file" : type!
        }
    }
    _ = (extSignal |> take(1) |> deliverOnMainQueue).start(next: { ext in
        let save = {
            guard lockdownFileRule(file, scope: .extended) != .never else {
                explainLockdownFileBlock(for: context.hostWindow)
                return
            }
            saveMediaAs(resource: file.resource, reference: .message(message: MessageReference(message), media: file), context: context, message: message, ext: ext, defaultName: file.fileName, contentType: .init(file: file), statsCategory: statsCategoryForFileWithAttributes(file.attributes))
        }
        let confirmation = context.account.postbox.mediaBox.resourceData(file.resource) |> take(1) |> mapToSignal { data -> Signal<Bool, NoError> in
            if lockdownFileRule(file, scope: .extended) == .never {
                return .single(false)
            }
            return data.complete ? .single(true) : confirmLockdownFileDownload(file, for: context.hostWindow)
        }
        if lockdownFileRule(file, scope: .extended) == .never {
            explainLockdownFileBlock(for: context.hostWindow)
        } else if lockdownFileRule(file) != .allow {
            _ = (confirmation |> deliverOnMainQueue).startStandalone(next: { confirmed in
                if confirmed { save() }
            })
        } else {
            save()
        }
    })
}

public func saveImageAs(_ image: TelegramMediaImage, context: any AccountContextProtocol, message: Message) {
    guard let resource = image.representations.last?.resource else {
        return
    }
    saveMediaAs(resource: resource, reference: .message(message: MessageReference(message), media: image), context: context, message: message, ext: "jpg", contentType: .image, statsCategory: .image)
}

private func fetchedSaveMediaData(data: Signal<MediaResourceData, NoError>, status: Signal<MediaResourceStatus, NoError>, fetch: Signal<FetchResourceSourceType, FetchResourceError>) -> Signal<MediaResourceData, FetchResourceError> {
    return Signal { subscriber in
        let disposables = DisposableSet()
        let statusDisposable = MetaDisposable()
        disposables.add(statusDisposable)
        var started = false
        var fetching = false
        var fetchCompleted = false
        var finished = false

        func finish(_ value: MediaResourceData? = nil, error: FetchResourceError? = nil) {
            guard !finished else {
                return
            }
            finished = true
            disposables.dispose()
            if let value = value {
                subscriber.putNext(value)
            }
            if let error = error {
                subscriber.putError(error)
            } else {
                subscriber.putCompletion()
            }
        }

        statusDisposable.set((status |> deliverOnMainQueue).start(next: { value in
            guard !finished else {
                return
            }
            switch value {
            case .Fetching:
                fetching = true
            case .Remote, .Paused:
                if fetching {
                    finish()
                    return
                }
            case .Local:
                if started {
                    Queue.mainQueue().justDispatch {
                        if !fetchCompleted {
                            finish()
                        }
                    }
                }
            }
            if !started {
                started = true
                disposables.add((fetch |> deliverOnMainQueue).start(error: { error in
                    finish(error: error)
                }, completed: {
                    guard !finished else {
                        return
                    }
                    fetchCompleted = true
                    statusDisposable.dispose()
                    disposables.add((data |> take(1) |> deliverOnMainQueue).start(next: { data in
                        if data.complete {
                            finish(data)
                        } else {
                            finish(error: .generic)
                        }
                    }, completed: {
                        if !finished {
                            finish(error: .generic)
                        }
                    }))
                }))
            }
        }))
        return ActionDisposable {
            finished = true
            disposables.dispose()
        }
    } |> runOn(.mainQueue())
}

public struct SaveMediaDestination {
    private let url: URL
    private let attributes: NSDictionary?

    public init(url: URL) throws {
        self.url = url
        self.attributes = try SaveMediaDestination.attributes(at: url)
    }

    private static func attributes(at url: URL) throws -> NSDictionary? {
        do {
            return try FileManager.default.attributesOfItem(atPath: url.path) as NSDictionary
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return nil
        }
    }

    public func copy(from path: String) throws {
        let manager = FileManager.default
        let directory = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: self.url, create: true)
        defer {
            try? manager.removeItem(at: directory)
        }
        let temporary = directory.appendingPathComponent(self.url.lastPathComponent)
        try MediaBoxContent.copyItem(atPath: path, toPath: temporary.path)
        guard self.attributes == (try SaveMediaDestination.attributes(at: self.url)) else {
            throw CocoaError(.fileWriteFileExists)
        }
        if self.attributes != nil {
            try Platform.current.regularFiles.replaceItem(at: self.url, with: temporary)
        } else {
            try Platform.current.regularFiles.moveFile(temporary.path, toUnused: self.url.path)
        }
        Platform.current.workspace.markDownloaded(self.url)
    }
}

private func saveMediaAs(resource: MediaResource, reference: AnyMediaReference, context: any AccountContextProtocol, message: Message, ext: String, defaultName: String? = nil, contentType: MediaResourceUserContentType, statsCategory: MediaResourceStatsCategory) {
    let isVideo = (reference.media as? TelegramMediaFile)?.mimeType.hasPrefix("video/") == true
    let request = PlatformSavePanelRequest(nameFieldStringValue: defaultName ?? "\(savedFileDate()).\(ext)",
                                          fallbackFileExtension: isVideo && ext != "file" ? ext : nil)
    let window = context.hostWindow

    Platform.current.filePanels.save(request, host: .above(window: window)) { result in
        guard let url = result.value else {
            return
        }
        if let file = reference.media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) == .never {
            explainLockdownFileBlock(for: window)
            return
        }
        let destination: SaveMediaDestination
        do {
            destination = try SaveMediaDestination(url: url)
        } catch {
            MediaFetchPolicyHooks.shared.toast(window, L.unscoped.unknownError, nil, nil)
            return
        }
        let mediaBox = context.account.postbox.mediaBox
        let disposable = MetaDisposable()
        let signal = mediaBox.resourceData(resource) |> take(1) |> castError(FetchResourceError.self) |> deliverOnMainQueue |> mapToSignal { data -> Signal<MediaResourceData, FetchResourceError> in
            if data.complete {
                return .single(data)
            }
            MediaFetchPolicyHooks.shared.toast(window, L.appUpdate.downloading, L.modal.cancel, {
                disposable.dispose()
            })
            return fetchedSaveMediaData(data: mediaBox.resourceData(resource), status: mediaBox.resourceStatus(resource), fetch: fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(message.id.peerId), userContentType: contentType, reference: reference.resourceReference(resource), statsCategory: statsCategory))
        } |> deliverOnMainQueue
        disposable.set(signal.start(next: { data in
            if let file = reference.media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) == .never {
                explainLockdownFileBlock(for: window)
                return
            }
            let storagePath = data.storagePath
            Queue.concurrentDefaultQueue().async {
                if let file = reference.media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) == .never {
                    return
                }
                let success = (try? destination.copy(from: storagePath)) != nil
                Queue.mainQueue().async {
                    if success {
                        delay(0.3, closure: {
                            MediaFileSavingHooks.shared.showSavedPathSuccess(url.path)
                        })
                    } else {
                        MediaFetchPolicyHooks.shared.toast(window, L.unscoped.unknownError, nil, nil)
                    }
                }
            }
        }, error: { _ in
            MediaFetchPolicyHooks.shared.toast(window, L.unscoped.unknownError, nil, nil)
        }))
    }
}

public func showInFinder(_ file:TelegramMediaFile, account:Account)  {
    guard let window = MediaFileSavingHooks.shared.activeWindow() else { return }
    confirmLockdownFileExport(file, for: window) { confirmed in
        if confirmed {
            _ = (copyToDownloads(file, postbox: account.postbox) |> take(1) |> deliverOnMainQueue).startStandalone(next: { path in
                if let path, lockdownFileRule(file, scope: .extended) != .never {
                    Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            })
        }
    }
}
