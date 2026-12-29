import LoomCore; import FeatureNavigation; import PlatformServices
import Foundation
import ImageDecodeXPC
import InputDataUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramUtils
import FoundationUtils

enum AvatarUpload {
    case photo(String)
    case video(Signal<VideoAvatarState, NoError>)

    var isVideo: Bool {
        if case .video = self { return true }
        return false
    }
}

final class PeerInfoPhotoUpload {
    private struct Entry { weak var upload: PeerInfoPhotoUpload? }
    private static var uploads: [String: Entry] = [:]
    private var task: MetaDisposable? { didSet { oldValue?.dispose() } }
    let state = ValuePromise<PeerInfoUpdatingPhotoState?>(nil)
    private var shown: PeerInfoUpdatingPhotoState? { didSet { state.set(shown) } }

    static func of(_ accountId: Int64, _ peerId: EnginePeer.Id, suggested: Bool = false) -> PeerInfoPhotoUpload {
        let key = "\(accountId):\(peerId.toInt64()):\(suggested)"
        if let upload = uploads[key]?.upload { return upload }
        uploads = uploads.filter { $0.value.upload != nil }
        let upload = PeerInfoPhotoUpload()
        uploads[key] = Entry(upload: upload)
        return upload
    }
    func run(_ signal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>, loggedOut: Signal<Bool, NoError>, failed: @escaping () -> Void, done: @escaping () -> Void = {}) {
        let active = MetaDisposable()
        task = active
        let watch = (loggedOut |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { _ in self.cancel() })
        guard task === active else { return watch.dispose() }
        active.set((signal |> afterDisposed { watch.dispose() } |> deliverOnMainQueue).start(next: { status in
            if case let .progress(progress) = status { self.shown = self.shown?.withUpdatedProgress(progress) }
        }, error: { _ in
            self.shown = nil
            failed()
        }, completed: {
            self.shown = nil
            done()
        }))
    }

    func show(_ image: LoomPixelImage?, progress: Float) {
        shown = PeerInfoUpdatingPhotoState(progress: progress, image: image, cancel: { [weak self] in self?.cancel() })
    }
    func cancel() {
        task = nil
        shown = nil
    }
}

extension PeerInfoManagedArguments {
    func selectAvatar(_ custom: LoomPixelImage?, event: PlatformInputEvent?) {
        peerInfoPickAvatar(owner: self, context: context, custom: custom, event: event, confirm: nil, prompt: {
            self.isBroadcastInfo ? L.videoAvatar.chooseDescChannel : L.videoAvatar.chooseDescGroup
        }, video: updateVideo) { owner, url in
            owner.updateAvatar(.photo(url.path))
        }
    }

    func updateVideo(_ signal: Signal<VideoAvatarState, NoError>) { updateAvatar(.video(signal)) }

    private func updateAvatar(_ media: AvatarUpload) {
        let context = self.context
        let peerId = self.peerId
        let sizes = avatarSizes
        trackAvatarUpload { preview in
            peerInfoAvatarSignal(media, preview: preview) { photo, video, keyFrame in
                context.engine.peers.updatePeerPhoto(
                    peerId: peerId,
                    photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(photo)),
                    video: video.map { context.engine.peers.uploadedPeerVideo(resource: EngineMediaResource($0)) |> map(Optional.init) },
                    videoStartTimestamp: keyFrame,
                    mapResourceToAvatarSizes: sizes)
            }
        }
    }

    func trackAvatarUpload(_ makeSignal: (@escaping (LoomPixelImage?, Float) -> Void) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>) {
        manageStep?(.changePhoto)
        let upload = photoUpload
        let signal = makeSignal(upload.show)
        upload.run(signal, loggedOut: context.account.loggedOut, failed: photoFailed)
    }
}

func peerInfoAvatarSignal(
    _ media: AvatarUpload, preview: ((LoomPixelImage?, Float) -> Void)?,
    upload: @escaping (LocalFileReferenceMediaResource, LocalFileReferenceMediaResource?, Double?) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>
) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
    switch media {
    case let .photo(path):
        let shown = preview.map { preview in isolatedImageSignal(URL(fileURLWithPath: path)) |> deliverOnMainQueue |> map { preview($0, 0) } }
        return (shown ?? .single(())) |> castError(UploadPeerPhotoError.self) |> mapToSignal { _ in
            upload(LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64()), nil, nil)
        }
    case let .video(states):
        let source = states |> take(until: { state in
            switch state {
            case .start, .progress: return SignalTakeAction(passthrough: true, complete: false)
            case .complete, .error: return SignalTakeAction(passthrough: true, complete: true)
            }
        })
        let prepared = preview == nil ? source |> map { ($0, nil as LoomPixelImage?) }
            : prepareAvatarVideoImages(source, includeCompleted: true) |> deliverOnMainQueue
        return prepared |> castError(UploadPeerPhotoError.self) |> mapToSignal { state, image in
            switch state {
            case .error:
                return .fail(.generic)
            case .start:
                preview?(image, 0)
                return .next(.progress(0))
            case let .progress(value):
                return .next(.progress(value * 0.2))
            case let .complete(thumb, video, keyFrame):
                preview?(image, 0.2)
                let thumbnail = LocalFileReferenceMediaResource(localFilePath: thumb, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true)
                let video = LocalFileReferenceMediaResource(localFilePath: video, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true)
                return upload(thumbnail, video, keyFrame) |> map { status in
                    guard case let .progress(current) = status else { return status }
                    return .progress(0.2 + current * 0.8)
                }
            }
        }
    }
}

typealias PeerInfoAvatarConfirmation = (Signal<URL, NoError>, @escaping () -> Void) -> Void

func peerInfoPickAvatar<Owner: AnyObject>(
    owner: Owner, context: any AccountContextProtocol, custom: LoomPixelImage?, event: PlatformInputEvent?,
    confirm: PeerInfoAvatarConfirmation?, prompt: @escaping () -> String,
    video: @escaping (Signal<VideoAvatarState, NoError>) -> Void, selected: @escaping (Owner, URL) -> Void
) {
    let contact = confirm != nil
    let photo: (Signal<LoomPixelImage, NoError>) -> Void = { [weak owner] images in
        let paths = images |> mapToSignal { putToTemp(image: $0, compress: true) } |> deliverOnMainQueue
        _ = paths.start(next: { [weak owner] path in
            let url = URL(fileURLWithPath: path)
            isolatedEditorImage(contentsOf: url) { [weak owner] image in
                let close = { if !contact { removeFile(at: path) } }
                guard let image, owner != nil else { return close() }
                let editor = LoomScreens.open("avatar.editimage", context: context, state: ["avatar": true], native: ["url": url, "image": image, "confirm": confirm as Any], style: .alert, onClose: close) { [weak owner] result in
                    if let owner, let output = result.fileURL { selected(owner, output) }
                }
                if editor == nil { close() }
            }
        })
    }
    if let custom {
        photo(.single(custom))
        return
    }
    func select() {
        FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts + FeatureFilePanelsHooks.videoExts, allowMultiple: false, for: context.window) { paths in
            guard let path = paths?.first else { return }
            isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
                if let image {
                    photo(.single(image))
                } else {
                    AppActions.perform(.featureSelectVideoAvatar, context, (path, prompt(), video, confirm))
                }
            }
        }
    }
    guard let event, let anchor = event.hostWindow?.contentHost else { return select() }
    let mode = contact ? "contact" : "upload"
    LoomMenuHost.show("peer.info.avatar.menu", bundle: .module, data: ["mode": .string(mode)], event: event, for: anchor, account: context) { id in
        if id == "select" {
            select()
        } else if id == "customize" && !contact {
            AppActions.perform(.featureShowAvatarConstructor, context, (nil, photo, video))
        }
    }
}
