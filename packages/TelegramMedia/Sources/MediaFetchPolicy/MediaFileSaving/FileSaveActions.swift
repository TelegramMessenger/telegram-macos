import ChatPermissions
import TelegramMediaResources
import FeatureNavigation
import ImageDecodeXPC
import Foundation
import InputDataUI
import TelegramCore
import SwiftSignalKit
import PlatformServices
import TelegramTheme
import TelegramUtils
import TelegramContext

private func savedExtension(_ file: TelegramMediaFile) -> String {
    if let ext = file.fileName?.pathWithSingleSlashes.pathExtension, !ext.isEmpty { return ext }
    return fileExt(file.mimeType) ?? "file"
}

public func saveAs(_ file: TelegramMediaFile, account: Account) {
    MediaExport(.standalone(media: file), from: TelegramEngine(account: account), for: InputDataUIHooks.mainWindow()).save()
}

public func saveAs(_ file: TelegramMediaFile, context: any AccountContextProtocol, message: EngineRawMessage) {
    MediaExport(.message(message: MessageReference(message), media: file), from: context.engine, for: context.hostWindow).save()
}

public func saveImageAs(_ image: TelegramMediaImage, context: any AccountContextProtocol, message: EngineRawMessage) {
    MediaExport(.message(message: MessageReference(message), media: image), from: context.engine, for: context.hostWindow)?.save()
}

public struct MediaExport {
    private static let copying = MetaDisposable()
    private static let saving = Atomic<Int>(value: 0)
    private static var isAskingAboutSaves = false
    public static var hasUnfinishedSaves: Bool { saving.with { $0 > 0 } }

    private let resource: MediaResourceReference
    private let file: TelegramMediaFile?
    private let location: MediaResourceUserLocation
    private let engine: TelegramEngine
    private let window: PlatformWindow

    public init(_ file: FileMediaReference, from engine: TelegramEngine, for window: PlatformWindow) {
        self.init(file.resourceReference(file.media.resource), file: file.media, location: file.userLocation, from: engine, for: window)
    }

    public init?(_ image: ImageMediaReference, from engine: TelegramEngine, for window: PlatformWindow) {
        guard let resource = image.media.representations.last?.resource else { return nil }
        self.init(image.resourceReference(resource), location: image.userLocation, from: engine, for: window)
    }

    public init(_ resource: MediaResourceReference, file: TelegramMediaFile? = nil, location: MediaResourceUserLocation, from engine: TelegramEngine, for window: PlatformWindow) {
        (self.resource, self.file, self.location, self.engine, self.window) = (resource, file, location, engine, window)
    }

    public static func temporaryCopy(path: String, fileName: String) -> String? { EngineMediaBoxContent.temporaryCopy(path: path, fileName: fileName) }

    fileprivate var noticeWindow: PlatformWindow {
        Platform.current.application.windowState(window).isOrderedIn ? window : InputDataUIHooks.mainWindow()
    }

    private var pathExtension: String { file.map { savedExtension($0) } ?? kMediaImageExt }
    private var isBlocked: Bool { file.map { lockdownFileRule($0, scope: .extended) == .never } ?? false }

    public static func asksBeforeLosingSaves(in window: PlatformWindow, then leave: @escaping () -> Void) -> Bool {
        guard hasUnfinishedSaves else { return false }
        guard !isAskingAboutSaves else { return true }
        isAskingAboutSaves = true
        LoomAppUI.ask(L.downloads.quitAnyway, for: window) { answer in
            isAskingAboutSaves = false
            if answer.ok { leave() }
        }
        return true
    }

    @discardableResult
    public func save() -> Disposable {
        authorize {
            let isVideo = file?.mimeType.hasPrefix("video/") == true
            let ext = pathExtension
            let request = PlatformSavePanelRequest(nameFieldStringValue: savedName(file), fallbackFileExtension: isVideo && ext != "file" ? ext : nil)
            FeatureFilePanelsHooks.askWhereToSave(request, host: .above(window: window), for: noticeWindow) { result in
                guard let url = result.value else { return }
                guard !isBlocked else { return explainLockdownFileBlock(for: noticeWindow) }
                guard let destination = try? SaveMediaDestination(url: url) else { return fail() }
                var isCopying = false
                _ = Self.saving.modify { $0 + 1 }
                let finished = { _ = Self.saving.modify { $0 - 1 } }
                fetch({ .single($0) }, ended: { if !isCopying { finished() } }) { data in
                    isCopying = true
                    Queue.concurrentDefaultQueue().async {
                        defer { finished() }
                        guard !isBlocked else { return }
                        let success = (try? destination.copy(from: data.storagePath)) != nil
                        Queue.mainQueue().async {
                            guard success else { return fail() }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { FeatureFilePanelsHooks.showSavedPathSuccess(url.path, window) }
                        }
                    }
                }
            }
        }
    }

    @discardableResult
    public func copy() -> Disposable {
        let pasteboard = Platform.current.pasteboard, change = pasteboard.changeCount
        let copying = MetaDisposable()
        Self.copying.set(copying)
        return authorize(copying) {
            fetch(with: copying, { data in
                .single(data.storagePath) |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> map { stored -> () -> Bool in
                    let name = savedName(file)
                    let path = file.map { lockdownFileTemporaryCopy($0, path: stored, fileName: name) } ?? Self.temporaryCopy(path: stored, fileName: name)
                    guard let path else { return { false } }
                    let url = URL(fileURLWithPath: path)
                    let isImage = file?.mimeType.hasPrefix("image/") ?? true
                    let image = isImage ? isolatedCGImage(contentsOf: url) : nil
                    return pasteboard.prepareWrite(fileURLs: [url], images: image.map { [PlatformImage($0)] } ?? [])
                }
            }) { write in
                guard pasteboard.changeCount == change else { return }
                guard write() else { return fail() }
                LoomAppUI.toast(L.context.alertCopied, for: noticeWindow)
            }
        }
    }

    public func fetchPhoto(_ ready: @escaping (TelegramMediaResource) -> Void) -> Disposable {
        guard file == nil, let photo = resource.resource as? TelegramMediaResource else { return EmptyDisposable }
        let disposable = MetaDisposable()
        return authorize(disposable) { fetch(with: disposable, { _ in .single(photo) }, ready) }
    }

    private func fail() { LoomAppUI.toast(L.unscoped.unknownError, for: noticeWindow) }

    private func authorize(_ disposable: MetaDisposable = MetaDisposable(), _ action: @escaping () -> Void) -> Disposable {
        let confirmation = engine.resources.data(resource: EngineMediaResource(resource.resource)) |> take(1) |> mapToSignal { data -> Signal<Bool, NoError> in
            guard !data.isComplete, let file else { return .single(true) }
            return confirmLockdownFileDownload(file, for: window)
        }
        disposable.set((confirmation |> filter { $0 } |> mapToSignal(unlessForbidden)).start(next: { _ in
            isBlocked ? explainLockdownFileBlock(for: noticeWindow) : action()
        }))
        return disposable
    }

    public func unlessForbidden<Value, Failure>(_ value: Value) -> Signal<Value, Failure> {
        guard case let .media(.message(message, _), _) = resource, let id = message.id else { return .single(value) |> deliverOnMainQueue }
        let forbidding = engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id.peerId), TelegramEngine.EngineData.Item.Peer.CachedData(id: id.peerId), TelegramEngine.EngineData.Item.Messages.Message(id: id)) |> map { peer, cachedData, message -> EngineRawPeer? in
            let raw = peer?._asPeer()
            return raw?.isCopyProtected(cachedData: cachedData) == true || message?._asMessage().isCopyProtected() == true ? raw : nil
        }
        return forbidding |> castError(Failure.self) |> deliverOnMainQueue |> mapToSignal { peer in
            guard let peer else { return .single(value) }
            showProtectedCopyAlert(peer, for: noticeWindow)
            return .complete()
        }
    }

    private func fetch<Value>(with disposable: MetaDisposable = MetaDisposable(), _ prepare: @escaping (EngineMediaResource.ResourceData) -> Signal<Value, NoError>, ended: @escaping () -> Void = {}, _ ready: @escaping (Value) -> Void) {
        let signal = engine.resources.data(resource: EngineMediaResource(resource.resource)) |> take(1) |> castError(EngineFetchResourceError.self) |> deliverOnMainQueue |> mapToSignal { data -> Signal<EngineMediaResource.ResourceData, EngineFetchResourceError> in
            if data.isComplete { return .single(data) }
            LoomAppUI.toast(L.appUpdate.downloading, button: L.modal.cancel, for: noticeWindow) { _ in disposable.dispose() }
            return download()
        } |> mapToSignal(unlessForbidden) |> mapToSignal { prepare($0) |> castError(EngineFetchResourceError.self) } |> mapToSignal(unlessForbidden)
        disposable.set((signal |> afterDisposed(ended)).start(next: { value in
            isBlocked ? explainLockdownFileBlock(for: noticeWindow) : ready(value)
        }, error: { _ in fail() }))
    }

    public func download() -> Signal<EngineMediaResource.ResourceData, EngineFetchResourceError> {
        let wrapped = EngineMediaResource(resource.resource)
        let fetch = engine.resources.fetch(reference: resource, userLocation: location, userContentType: file.map { .init(file: $0) } ?? .image,
                                           statsCategory: file.map { statsCategoryForFileWithAttributes($0.attributes) } ?? .image)
        let data = engine.resources.data(resource: wrapped) |> take(1) |> castError(EngineFetchResourceError.self)
        return Signal { subscriber in
            let disposables = DisposableSet()
            var isFetching = false
            disposables.add((engine.resources.status(resource: wrapped) |> deliverOnMainQueue).start(next: { status in
                switch status {
                case .Fetching: isFetching = true
                case .Remote, .Paused: if isFetching { subscriber.putCompletion() }
                case .Local: break
                }
            }))
            disposables.add((fetch |> mapToSignal { _ in .complete() } |> then(data) |> deliverOnMainQueue).start(next: { data in
                guard data.isComplete else { return subscriber.putError(.generic) }
                subscriber.putNext(data)
                subscriber.putCompletion()
            }, error: { subscriber.putError($0) }))
            return disposables
        } |> runOn(.mainQueue())
    }
}

public func downloadToShow(_ file: TelegramMediaFile, from message: EngineRawMessage, context: any AccountContextProtocol, in window: @escaping () -> PlatformWindow?, ended: @escaping () -> Void = {},
                           _ notice: @escaping (_ window: PlatformWindow, _ isLocal: Bool, _ show: @escaping () -> Void) -> Void) {
    let status = chatMessageFileStatus(context: context, messageId: message.id, file: file) |> deliverOnMainQueue
    _ = (status |> take(1)).startStandalone(next: { first in
        guard let window = window() else { return ended() }
        let export = MediaExport(.message(message: MessageReference(message), media: file), from: context.engine, for: window)
        if first != .Local {
            _ = messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: MessageReference(message), file: file, userInitiated: true).startStandalone()
            notice(window, false) { context.mainShell?.makeDownloadSearch() }
        }
        var isLoading = false
        let loaded = status |> take(until: { status in
            if case .Fetching = status { isLoading = true }
            if case .Remote = status { return SignalTakeAction(passthrough: false, complete: isLoading) }
            return SignalTakeAction(passthrough: status == .Local, complete: status == .Local)
        })
        let saved = loaded |> mapToSignal(export.unlessForbidden) |> mapToSignal { _ in copyToDownloads(file, engine: context.engine, saveAnyway: true) |> take(1) }
        _ = (saved |> deliverOnMainQueue |> afterDisposed(ended)).startStandalone(next: { path in
            guard path != nil else { return explainUnsavedFile(file, for: export.noticeWindow) }
            if first == .Local { notice(window, true) { showInFinder(file, account: context.account) } }
        })
    })
}

public func showInFinder(_ file:TelegramMediaFile, account:Account)  {
    let window = InputDataUIHooks.mainWindow()
    confirmLockdownFileExport(file, for: window) { confirmed in
        if confirmed {
            _ = (copyToDownloads(file, engine: TelegramEngine(account: account)) |> take(1) |> deliverOnMainQueue).startStandalone(next: { path in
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
