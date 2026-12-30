import Foundation
import ImageDecodeXPC
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramUtils

public final class ChatPhoto {
    public enum Target: Hashable { case account, publicPhoto, peer(EnginePeer.Id) }

    public final class File {
        fileprivate let url: URL
        fileprivate init(_ url: URL) { self.url = url }
        deinit { removeFile(at: url.path) }

        fileprivate func upload(_ context: any AccountContextProtocol, to target: Target) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
            ChatPhoto.send(context, to: target, path: url.path) |> afterDisposed { withExtendedLifetime(self) {} }
        }
    }

    public static func sendPhoto(_ context: any AccountContextProtocol, to target: Target, path: String, visible: Signal<Bool, NoError>) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
        updates(send(context, to: target, path: path), visible: visible, loggedOut: Self.loggedOut(context), denied: .Error(.generic))
    }

    private static func send(_ context: any AccountContextProtocol, to target: Target, path: String, video: String? = nil, keyFrame: Double? = nil) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
        func resource(_ path: String) -> EngineMediaResource {
            EngineMediaResource(LocalFileReferenceMediaResource(localFilePath: path, randomId: Int64.random(in: .min ... .max), isUniquelyReferencedTemporaryFile: video != nil))
        }
        let engine = context.engine, photo = resource(path), movie = video.map(resource)
        let sizes: (EngineMediaResource, [TelegramMediaImageRepresentation]) -> Signal<[Int: Data], NoError> = { mapResourceToAvatarSizes(engine: engine, resource: $0, representations: $1) }
        switch target {
        case .account:
            return engine.accountData.updateAccountPhoto(resource: photo, videoResource: movie, videoStartTimestamp: keyFrame, markup: nil, mapResourceToAvatarSizes: sizes)
        case .publicPhoto:
            return engine.accountData.updateFallbackPhoto(resource: photo, videoResource: movie, videoStartTimestamp: keyFrame, markup: nil, mapResourceToAvatarSizes: sizes)
        case let .peer(id):
            return engine.peers.updatePeerPhoto(peerId: id, photo: engine.peers.uploadedPeerPhoto(resource: photo),
                video: movie.map { engine.peers.uploadedPeerVideo(resource: $0) |> map(Optional.init) }, videoStartTimestamp: keyFrame, mapResourceToAvatarSizes: sizes)
        }
    }

    public static func crop(_ source: Signal<LoomPixelImage, NoError>, context: any AccountContextProtocol, button: String? = nil,
                            canPresent: @escaping () -> Bool) -> Signal<File, UploadPeerPhotoError> {
        let input = source |> take(1) |> mapToSignal { putToTemp(image: $0, compress: true) } |> map { File(URL(fileURLWithPath: $0)) }
        return input |> castError(UploadPeerPhotoError.self) |> then(.fail(.generic)) |> take(1) |> deliverOnMainQueue |> mapToSignal { input in
            Signal { subscriber in
                let pending = Atomic(value: true)
                isolatedEditorImage(contentsOf: input.url) { image in
                    guard pending.swap(false), canPresent() else { return subscriber.putCompletion() }
                    guard let image else { return subscriber.putError(.generic) }
                    var state: [String: Value] = ["avatar": true]
                    if let button { state["doneString"] = .string(button) }
                    let editor = LoomScreens.open("avatar.editimage", context: context, state: state, native: ["url": input.url, "image": image], style: .alert, onClose: subscriber.putCompletion) { result in
                        if let url = result.fileURL { subscriber.putNext(url == input.url ? input : File(url)) }
                        subscriber.putCompletion()
                    }
                    if editor == nil { subscriber.putError(.generic) }
                }
                return ActionDisposable { _ = pending.swap(false) }
            }
        }
    }

    public enum Input { case photo(File), video(Signal<VideoAvatarState, NoError>) }

    public struct Progress: Equatable {
        public let fraction: Float
        public let stage: String
        public let image: String?
    }

    private struct Key: Hashable {
        let account: Int64
        let target: Target
    }
    private static var edits: [Key: Weak<ChatPhoto>] = [:]
    private let context: any AccountContextProtocol
    private var choice: (name: String, file: File)?
    private var picking: UUID?
    private var transfer: MetaDisposable? { didSet { oldValue?.dispose() } }
    private let progress = ValuePromise<Progress?>(nil, ignoreRepeated: true)
    public var isUploading: Bool { transfer != nil }
    public var state: Signal<Progress?, NoError> { progress.get() }
    public let images: LoomPickedImages

    public init(_ context: any AccountContextProtocol) {
        self.context = context
        images = LoomPickedImages(limit: 1, fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    public static func editing(_ context: any AccountContextProtocol, target: Target) -> ChatPhoto {
        let key = Key(account: context.account.id.int64, target: target)
        if let edit = edits[key]?.value { return edit }
        edits = edits.filter { $0.value.value != nil }
        let edit = ChatPhoto(context)
        edits[key] = Weak(edit)
        return edit
    }

    public func cancel() { picking = nil; finish() }

    private func finish() {
        transfer = nil
        choice = nil
        images.removeAll()
        progress.set(nil)
    }

    public static func choose(in window: PlatformWindow, video: Bool, canPresent: @escaping () -> Bool = { true },
                              selected: @escaping ((String, LoomPixelImage?)?) -> Void) {
        let types = FeatureFilePanelsHooks.photoExts + (video ? FeatureFilePanelsHooks.videoExts : [])
        FeatureFilePanelsHooks.filePanel(with: types, allowMultiple: false, for: window) { paths in
            guard let path = paths?.first, canPresent() else { return selected(nil) }
            isolatedImage(contentsOf: URL(fileURLWithPath: path)) { selected((path, $0)) }
        }
    }

    public func pick(failed: @escaping () -> Void = {}, selected: @escaping (String) -> Void) {
        guard picking == nil else { return }
        let request = UUID()
        picking = request
        let current = { [weak self] in self?.picking == request }
        Self.choose(in: context.window, video: false, canPresent: current) { [weak self] result in
            guard let self, current() else { return }
            guard let result else { picking = nil; return }
            guard let image = result.1 else { picking = nil; return failed() }
            let crop = Self.crop(.single(image), context: context, canPresent: current)
            let preview = crop |> mapToSignal { output in isolatedImageSignal(output.url) |> map { (output, $0) } |> castError(UploadPeerPhotoError.self) }
            _ = (preview |> deliverOnMainQueue).startStandalone(next: { [weak self] file, image in
                guard let self, picking == request else { return }
                guard let image else { return failed() }
                let name = images.add(image)
                choice = (name, file)
                selected(name)
            }, error: { [weak self] _ in
                guard self?.picking == request else { return }
                self?.picking = nil
                failed()
            }, completed: { [weak self] in
                if self?.picking == request { self?.picking = nil }
            })
        }
    }

    private static func loggedOut(_ context: any AccountContextProtocol) -> Signal<Bool, NoError> {
        combineLatest(context.account.loggedOut, context.sharedContext.accountManager.accountRecords())
        |> map { [id = context.account.id] remote, records in remote || !AccountEntries(records).accounts.contains { $0.id == id } }
    }

    static func updates(_ upload: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>, visible: Signal<Bool, NoError>, loggedOut: Signal<Bool, NoError>,
                        denied: SignalEvent<UpdatePeerPhotoStatus, UploadPeerPhotoError> = .Completion) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
        let allowed = combineLatest(visible, loggedOut) |> map { $0 && !$1 } |> distinctUntilChanged
        return materialize(signal: allowed |> deliverOnMainQueue |> mapToSignal { allowed in
            allowed ? dematerialize(signal: .single(.progress(0)) |> then(upload)) : .single(denied)
        })
    }

    public func upload(_ name: String, to id: EnginePeer.Id, visible: Signal<Bool, NoError>, failed: @escaping () -> Void) {
        guard let choice, choice.name == name else { return }
        self.choice = nil
        upload(.photo(choice.file), to: .peer(id), visible: visible, preview: name, failed: failed)
    }

    public func upload(_ input: Input, to target: Target, visible: Signal<Bool, NoError> = .single(true),
                       preview: String? = nil, completed: @escaping () -> Void = {}, failed: @escaping () -> Void) {
        let active = MetaDisposable()
        transfer = active
        progress.set(nil)
        var stage = "photo", name = preview
        let upload: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>
        switch input {
        case let .photo(file):
            upload = file.upload(context, to: target)
        case let .video(signal):
            stage = "converting"
            upload = prepareAvatarVideoImages(signal, includeCompleted: true) |> deliverOnMainQueue
            |> take(until: { value in
                switch value.0 {
                case .error, .complete: return SignalTakeAction(passthrough: true, complete: true)
                default: return SignalTakeAction(passthrough: true, complete: false)
                }
            })
            |> castError(UploadPeerPhotoError.self)
            |> mapToSignal { [self] state, image -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> in
                guard transfer === active else { return .complete() }
                if name == nil { name = image.map(images.add) }
                switch state {
                case .error: return .fail(.generic)
                case .start: return .single(.progress(0))
                case let .progress(value): return .single(.progress(value))
                case let .complete(thumb, video, keyFrame):
                    stage = "video"
                    let destination = target == .account ? Target.peer(context.peerId) : target
                    return .single(.progress(0)) |> then(Self.send(context, to: destination, path: thumb, video: video, keyFrame: keyFrame))
                }
            }
        }
        let values = Self.updates(upload, visible: visible, loggedOut: Self.loggedOut(context)) |> deliverOnMainQueue
        active.set(values.start(next: { value in
            guard self.transfer === active else { return }
            switch value {
            case let .progress(fraction): self.progress.set(Progress(fraction: fraction, stage: stage, image: name))
            case .complete: self.finish(); completed()
            }
        }, error: { _ in
            if self.transfer === active { self.finish(); failed() }
        }, completed: {
            if self.transfer === active { self.finish() }
        }))
    }
}
