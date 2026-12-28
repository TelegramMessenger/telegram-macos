import ChatPermissions
import TelegramMediaImages
import TelegramMediaResources
import FeatureNavigation
import ImageDecodeXPC
import Foundation
import InputDataUI
import TelegramCore
import Postbox
import SwiftSignalKit
import LoomCore
import LoomUI
import PlatformServices
import TelegramTheme
import TelegramUtils
import TelegramContext

private func savedExtension(_ file: TelegramMediaFile) -> String {
    if let ext = file.fileName?.pathWithSingleSlashes.pathExtension, !ext.isEmpty { return ext }
    return fileExt(file.mimeType) ?? "file"
}

public func saveAs(_ file: TelegramMediaFile, account: Account) {
    MediaExport(.standalone(media: file), from: account.postbox, for: InputDataUIHooks.mainWindow()).save()
}

public func saveAs(_ file: TelegramMediaFile, context: any AccountContextProtocol, message: Message) {
    MediaExport(.message(message: MessageReference(message), media: file), from: context.account.postbox, for: context.hostWindow).save()
}

public func saveImageAs(_ image: TelegramMediaImage, context: any AccountContextProtocol, message: Message) {
    MediaExport(.message(message: MessageReference(message), media: image), from: context.account.postbox, for: context.hostWindow)?.save()
}

public struct MediaExport {
    private static let copying = MetaDisposable()

    private let resource: MediaResourceReference
    private let file: TelegramMediaFile?
    private let location: MediaResourceUserLocation
    private let postbox: Postbox
    private let window: PlatformWindow

    public init(_ file: FileMediaReference, from postbox: Postbox, for window: PlatformWindow) {
        self.init(file.resourceReference(file.media.resource), file: file.media, location: file.userLocation, from: postbox, for: window)
    }

    public init?(_ image: ImageMediaReference, from postbox: Postbox, for window: PlatformWindow) {
        guard let resource = image.media.representations.last?.resource else { return nil }
        self.init(image.resourceReference(resource), location: image.userLocation, from: postbox, for: window)
    }

    public init(_ resource: MediaResourceReference, file: TelegramMediaFile? = nil, location: MediaResourceUserLocation, from postbox: Postbox, for window: PlatformWindow) {
        self.resource = resource
        self.file = file
        self.location = location
        self.postbox = postbox
        self.window = window
    }

    private var noticeWindow: PlatformWindow {
        Platform.current.application.windowState(window).isOrderedIn ? window : InputDataUIHooks.mainWindow()
    }

    private var name: String? { file?.fileName.flatMap { $0.isEmpty ? nil : $0 } }
    private var pathExtension: String { file.map { savedExtension($0) } ?? kMediaImageExt }
    private var mediaBox: MediaBox { postbox.mediaBox }
    private var isBlocked: Bool { file.map { lockdownFileRule($0, scope: .extended) == .never } ?? false }

    @discardableResult
    public func save() -> Disposable {
        authorize {
            let isVideo = file?.mimeType.hasPrefix("video/") == true
            let ext = pathExtension
            let request = PlatformSavePanelRequest(nameFieldStringValue: name ?? "\(savedFileDate()).\(ext)", fallbackFileExtension: isVideo && ext != "file" ? ext : nil)
            FeatureFilePanelsHooks.askWhereToSave(request, host: .above(window: window), for: noticeWindow) { result in
                guard let url = result.value else { return }
                guard !isBlocked else { return explainLockdownFileBlock(for: noticeWindow) }
                guard let destination = try? SaveMediaDestination(url: url) else { return fail() }
                fetch({ .single($0) }) { data in
                    Queue.concurrentDefaultQueue().async {
                        guard !isBlocked else { return }
                        let success = (try? destination.copy(from: data.storagePath)) != nil
                        Queue.mainQueue().async {
                            guard success else { return fail() }
                            delay(0.3, closure: { FeatureFilePanelsHooks.showSavedPathSuccess(url.path) })
                        }
                    }
                }
            }
        }
    }

    @discardableResult
    public func copy() -> Disposable {
        let pasteboard = Platform.current.pasteboard
        let change = pasteboard.changeCount
        let copying = MetaDisposable()
        Self.copying.set(copying)
        return authorize(copying) {
            fetch(with: copying, { data in
                let isImage = file.map { $0.mimeType.hasPrefix("image/") } ?? true
                return .single(data.storagePath) |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> map { stored -> (String?, LoomPixelImage?) in
                    let path = temporaryCopy(of: stored)
                    return (path, isImage ? path.flatMap { isolatedCGImage(contentsOf: URL(fileURLWithPath: $0)) } : nil)
                }
            }) { path, image in
                guard pasteboard.changeCount == change else { return }
                guard let path, pasteboard.write(fileURLs: [URL(fileURLWithPath: path)], images: image.map { [PlatformImage($0)] } ?? []) else { return fail() }
                LoomAppUI.toast(L.context.alertCopied, for: noticeWindow)
            }
        }
    }

    private func temporaryCopy(of path: String) -> String? {
        let name = name ?? path.nsstring.lastPathComponent + "." + pathExtension
        return file.map { lockdownFileTemporaryCopy($0, path: path, fileName: name) } ?? MediaBoxContent.temporaryCopy(path: path, fileName: name)
    }

    private func fail() { LoomAppUI.toast(L.unscoped.unknownError, for: noticeWindow) }

    private func authorize(_ disposable: MetaDisposable = MetaDisposable(), _ action: @escaping () -> Void) -> Disposable {
        let confirmation = mediaBox.resourceData(resource.resource) |> take(1) |> mapToSignal { data -> Signal<Bool, NoError> in
            guard !data.complete, let file else { return .single(true) }
            return confirmLockdownFileDownload(file, for: window)
        }
        disposable.set((confirmation |> filter { $0 } |> mapToSignal(unlessForbidden)).start(next: { _ in
            isBlocked ? explainLockdownFileBlock(for: noticeWindow) : action()
        }))
        return disposable
    }

    /// The chat may have forbidden saving since the file was opened, so the database is asked, not the message on the screen.
    public func unlessForbidden<Value, Failure>(_ value: Value) -> Signal<Value, Failure> {
        guard case let .media(.message(message, _), _) = resource, let id = message.id else { return .single(value) |> deliverOnMainQueue }
        let forbidding = postbox.transaction { transaction -> Peer? in
            let peer = transaction.getPeer(id.peerId)
            let isForbidden = peer?.isCopyProtected(cachedData: transaction.getPeerCachedData(peerId: id.peerId)) == true || transaction.getMessage(id)?.isCopyProtected() == true
            return isForbidden ? peer : nil
        }
        return forbidding |> castError(Failure.self) |> deliverOnMainQueue |> mapToSignal { peer in
            guard let peer else { return .single(value) }
            showProtectedCopyAlert(peer, for: noticeWindow)
            return .complete()
        }
    }

    private func fetch<Value>(with disposable: MetaDisposable = MetaDisposable(), _ prepare: @escaping (MediaResourceData) -> Signal<Value, NoError>, _ ready: @escaping (Value) -> Void) {
        let signal = mediaBox.resourceData(resource.resource) |> take(1) |> castError(FetchResourceError.self) |> deliverOnMainQueue |> mapToSignal { data -> Signal<MediaResourceData, FetchResourceError> in
            if data.complete { return .single(data) }
            LoomAppUI.toast(L.appUpdate.downloading, button: L.modal.cancel, for: noticeWindow) { _ in disposable.dispose() }
            return download()
        } |> mapToSignal(unlessForbidden) |> mapToSignal { prepare($0) |> castError(FetchResourceError.self) } |> mapToSignal(unlessForbidden)
        disposable.set(signal.start(next: { value in
            isBlocked ? explainLockdownFileBlock(for: noticeWindow) : ready(value)
        }, error: { _ in fail() }))
    }

    public func download() -> Signal<MediaResourceData, FetchResourceError> {
        let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: location, userContentType: file.map { .init(file: $0) } ?? .image, reference: resource,
                                         statsCategory: file.map { statsCategoryForFileWithAttributes($0.attributes) } ?? .image)
        let data = mediaBox.resourceData(resource.resource) |> take(1) |> castError(FetchResourceError.self)
        return Signal { subscriber in
            let disposables = DisposableSet()
            var isFetching = false
            disposables.add((mediaBox.resourceStatus(resource.resource) |> deliverOnMainQueue).start(next: { status in
                switch status {
                case .Fetching: isFetching = true
                case .Remote, .Paused: if isFetching { subscriber.putCompletion() }
                case .Local: break
                }
            }))
            disposables.add((fetch |> mapToSignal { _ in .complete() } |> then(data) |> deliverOnMainQueue).start(next: { data in
                guard data.complete else { return subscriber.putError(.generic) }
                subscriber.putNext(data)
                subscriber.putCompletion()
            }, error: { subscriber.putError($0) }))
            return disposables
        } |> runOn(.mainQueue())
    }
}

public func downloadToShow(_ file: TelegramMediaFile, from message: Message, context: any AccountContextProtocol, in window: @escaping () -> PlatformWindow?,
                           _ notice: @escaping (_ window: PlatformWindow, _ isLocal: Bool, _ show: @escaping () -> Void) -> Void) {
    let status = chatMessageFileStatus(context: context, message: message, file: file) |> take(1) |> deliverOnMainQueue
    _ = status.startStandalone(next: { status in
        guard let window = window() else { return }
        guard status != .Local else { return notice(window, true) { showInFinder(file, account: context.account) } }
        _ = messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: MessageReference(message), file: file, userInitiated: true).startStandalone()
        notice(window, false) { context.mainShell?.makeDownloadSearch() }
    })
}

public func showInFinder(_ file:TelegramMediaFile, account:Account)  {
    let window = InputDataUIHooks.mainWindow()
    confirmLockdownFileExport(file, for: window) { confirmed in
        if confirmed {
            _ = (copyToDownloads(file, postbox: account.postbox) |> take(1) |> deliverOnMainQueue).startStandalone(next: { path in
                guard let path else { return explainUnsavedFile(file, for: window) }
                if lockdownFileRule(file, scope: .extended) != .never {
                    Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            })
        }
    }
}

public func explainUnsavedFile(_ file: TelegramMediaFile, for window: PlatformWindow) {
    guard lockdownFileRule(file, scope: .extended) != .never else { return explainLockdownFileBlock(for: window) }
    LoomAppUI.toast(L.unscoped.unknownError, for: window)
}
