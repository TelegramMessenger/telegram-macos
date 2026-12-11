import TelegramMediaImages
import MediaFetchPolicy
import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import TGUIKit
import TelegramTheme
import TelegramUtils
import FoundationUtils
import Localization
import LockdownMode
import TelegramContext

public func saveAs(_ file: TelegramMediaFile, account: Account) {
    let name = account.postbox.mediaBox.resourceData(file.resource) |> take(1) |> mapToSignal { data -> Signal<(String, String), NoError> in
        guard data.complete else {
            return .complete()
        }
        if let ext = file.fileName?.nsstring.pathExtension {
            return .single((data.storagePath, ext))
        }
        let ext = data.storagePath.nsstring.pathExtension
        return resourceType(mimeType: file.mimeType) |> map { type in
            return (data.storagePath, type == "*" || type == nil ? (ext.isEmpty ? "file" : ext) : type!)
        }
    } |> deliverOnMainQueue

    confirmLockdownFileExport(file, for: mainWindow) { confirmed in
        if confirmed {
            _ = name.start(next: { path, ext in
                guard lockdownFileRule(file, scope: .extended) != .never else { return }
                MediaFileSavingHooks.shared.savePanel(path, ext, mainWindow, file.fileName)
            })
        }
    }
}

public func saveAs(_ file: TelegramMediaFile, context: any AccountContextProtocol, message: Message) {
    let extSignal: Signal<String, NoError>
    if let ext = file.fileName?.nsstring.pathExtension, !ext.isEmpty {
        extSignal = .single(ext)
    } else {
        extSignal = resourceType(mimeType: file.mimeType) |> map { type in
            return type == "*" || type == nil ? "file" : type!
        }
    }
    _ = (extSignal |> take(1) |> deliverOnMainQueue).start(next: { ext in
        let save = {
            guard lockdownFileRule(file, scope: .extended) != .never else {
                explainLockdownFileBlock(for: context.window)
                return
            }
            saveMediaAs(resource: file.resource, reference: .message(message: MessageReference(message), media: file), context: context, message: message, ext: ext, defaultName: file.fileName, contentType: .init(file: file), statsCategory: statsCategoryForFileWithAttributes(file.attributes))
        }
        let confirmation = context.account.postbox.mediaBox.resourceData(file.resource) |> take(1) |> mapToSignal { data -> Signal<Bool, NoError> in
            if lockdownFileRule(file, scope: .extended) == .never {
                return .single(false)
            }
            return data.complete ? .single(true) : confirmLockdownFileDownload(file, for: context.window)
        }
        if lockdownFileRule(file, scope: .extended) == .never {
            explainLockdownFileBlock(for: context.window)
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
            _ = try manager.replaceItemAt(self.url, withItemAt: temporary)
        } else {
            try manager.moveItem(at: temporary, to: self.url)
        }
        FileQuarantine.mark(self.url.path)
    }
}

private func saveMediaAs(resource: MediaResource, reference: AnyMediaReference, context: any AccountContextProtocol, message: Message, ext: String, defaultName: String? = nil, contentType: MediaResourceUserContentType, statsCategory: MediaResourceStatsCategory) {
    let panel = NSSavePanel()
    let dateFormatter = DateFormatter()
    dateFormatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
    panel.nameFieldStringValue = defaultName ?? "\(dateFormatter.string(from: Date())).\(ext)"
    let window = context.window
    let level = window.level
    window.level = .normal

    panel.begin { result in
        window.level = level
        guard result == .OK, let url = panel.url else {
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
            showModalText(for: window, text: L.unscoped.unknownError)
            return
        }
        let mediaBox = context.account.postbox.mediaBox
        let disposable = MetaDisposable()
        let signal = mediaBox.resourceData(resource) |> take(1) |> castError(FetchResourceError.self) |> deliverOnMainQueue |> mapToSignal { data -> Signal<MediaResourceData, FetchResourceError> in
            if data.complete {
                return .single(data)
            }
            showModalText(for: window, text: L.appUpdate.downloading, button: L.modal.cancel, callback: { _ in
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
                        showModalText(for: window, text: L.unscoped.unknownError)
                    }
                }
            }
        }, error: { _ in
            showModalText(for: window, text: L.unscoped.unknownError)
        }))
    }
}

private var savingToDownloadFolder: Set<String> = []

public func saveToDownloadFolder(_ file: TelegramMediaFile, messageId: MessageId?, account: Account, window: Window) {
    assert(Thread.isMainThread)
    guard lockdownFileRule(file, scope: .extended) != .never else {
        explainLockdownFileBlock(for: window)
        return
    }
    let resourceId = "\(account.id)|\(file.resource.id.stringRepresentation)"
    guard savingToDownloadFolder.insert(resourceId).inserted else {
        return
    }
    _ = (copyToDownloads(file, postbox: account.postbox) |> take(1) |> deliverOnMainQueue).start(next: { path in
        savingToDownloadFolder.remove(resourceId)
        guard path != nil else {
            showModalText(for: window, text: L.unscoped.unknownError)
            return
        }
        if let messageId = messageId {
            let item = RecentDownloadItem(messageId: messageId, resourceId: file.resource.id.stringRepresentation, timestamp: Int32(Date().timeIntervalSince1970), isSeen: false)
            _ = addRecentDownloadItem(postbox: account.postbox, item: item).start()
        } else {
            showModalText(for: window, text: L.messages.fileSavedToDownloadFolder, button: L.messages.fileStateLocal, callback: { _ in
                showInFinder(file, account: account)
            })
        }
    }, completed: {
        savingToDownloadFolder.remove(resourceId)
    })
}

public func showInFinder(_ file:TelegramMediaFile, account:Account)  {
    confirmLockdownFileExport(file, for: mainWindow) { confirmed in
        if confirmed {
            _ = (copyToDownloads(file, postbox: account.postbox) |> take(1) |> deliverOnMainQueue).startStandalone(next: { path in
                if let path, lockdownFileRule(file, scope: .extended) != .never {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            })
        }
    }
}
