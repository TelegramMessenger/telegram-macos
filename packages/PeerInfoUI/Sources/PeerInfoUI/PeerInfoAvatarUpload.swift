import FeatureNavigation
import Cocoa
import ImageDecodeXPC
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramUtils
import LoomAppKit; import FoundationUtils

extension PeerInfoManagedArguments {
    func selectAvatar(_ custom: NSImage?, event: NSEvent?) {
        let context = self.context
        let photo = peerInfoAvatarPhotoEditor(owner: self, context: context, confirm: nil, removesTemporaryFile: true) { owner, url in
            owner.updatePhoto(url.path)
        }
        if let custom {
            photo(.single(custom))
            return
        }
        let video = updateVideo
        let select = peerInfoAvatarFilePicker(context: context, photo: photo, video: video, prompt: {
            self.isBroadcastInfo ? L.videoAvatar.chooseDescChannel : L.videoAvatar.chooseDescGroup
        }, confirm: nil)
        if let event, let anchor = event.window?.contentView {
            LoomMenuHost.show("peer.info.avatar.menu", bundle: .module, data: ["mode": .string("upload")], event: event, for: anchor, account: context) { id in
                switch id {
                case "select":
                    select()
                case "customize":
                    LoomScreens.present("avatar.constructor", context: context, native: ["photo": photo, "video": video])
                default:
                    break
                }
            }
        } else {
            select()
        }
    }

    func updatePhoto(_ path: String) {
        let context = self.context
        let peerId = self.peerId
        trackAvatarUpload(clearsOnValue: false) { preview in
            isolatedImageSignal(URL(fileURLWithPath: path))
                |> beforeNext(preview)
                |> map { _ in LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64()) }
                |> castError(UploadPeerPhotoError.self)
                |> mapToSignal { resource in
                    context.engine.peers.updatePeerPhoto(peerId: peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(resource)),
                                                         mapResourceToAvatarSizes: { resource, representations in
                        mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                    })
                }
        }
    }

    func updateVideo(_ signal: Signal<PeerInfoVideoAvatarState, NoError>) {
        let context = self.context
        let peerId = self.peerId
        trackAvatarUpload(clearsOnValue: true) { preview in
            peerInfoUploadAvatarVideo(signal, preview: { image, _ in preview(image) }) { thumbnail, video, keyFrame in
                context.engine.peers.updatePeerPhoto(
                    peerId: peerId,
                    photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(thumbnail)),
                    video: context.engine.peers.uploadedPeerVideo(resource: EngineMediaResource(video)) |> map(Optional.init),
                    videoStartTimestamp: keyFrame,
                    mapResourceToAvatarSizes: { resource, representations in
                        mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                    }
                ) |> map { result in
                    if case let .progress(current) = result { return .progress(0.2 + current * 0.8) }
                    return result
                }
            }
        }
    }

    private func trackAvatarUpload(
        clearsOnValue: Bool,
        _ makeSignal: (@escaping (NSImage?) -> Void) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>
    ) {
        manageStep?(.changePhoto)
        let clear: () -> Void = { [weak self] in self?.updateAvatarPreview { _ in nil } }
        let cancel: () -> Void = { [weak self] in
            self?.updatePhotoDisposable.set(nil)
            clear()
        }
        let signal = makeSignal { [weak self] image in
            self?.updateAvatarPreview { _ in
                PeerInfoUpdatingPhotoState(progress: 0, image: image?._cgImage, cancel: cancel)
            }
        }

        updatePhotoDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] status in
            switch status {
            case let .progress(progress):
                self?.updateAvatarPreview { $0?.withUpdatedProgress(progress) }
            case .complete:
                if clearsOnValue { clear() }
            }
        }, error: { _ in clear() }, completed: clear))
    }
}

func peerInfoUploadAvatarVideo(
    _ source: Signal<PeerInfoVideoAvatarState, NoError>, includeCompletedPreview: Bool = false,
    preview: ((NSImage?, Float) -> Void)?,
    upload: @escaping (LocalFileReferenceMediaResource, LocalFileReferenceMediaResource, Double?) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>
) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
    let prepared = preview == nil ? source |> map { ($0, nil as NSImage?) }
        : peerInfoPrepareAvatarVideoImages(source, includeCompleted: includeCompletedPreview)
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
            if includeCompletedPreview { preview?(image, 0.2) }
            let thumbnail = LocalFileReferenceMediaResource(localFilePath: thumb, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true)
            let video = LocalFileReferenceMediaResource(localFilePath: video, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true)
            return upload(thumbnail, video, keyFrame)
        }
    }
}

private func peerInfoPrepareAvatarVideoImages(_ signal: Signal<PeerInfoVideoAvatarState, NoError>, includeCompleted: Bool) -> Signal<(PeerInfoVideoAvatarState, NSImage?), NoError> {
    return signal |> mapToQueue { state -> Signal<(PeerInfoVideoAvatarState, NSImage?), NoError> in
        let path: String?
        switch state {
        case let .start(value):
            path = value
        case let .complete(thumb, _, _) where includeCompleted:
            path = thumb
        default:
            path = nil
        }
        if let path {
            return isolatedImageSignal(URL(fileURLWithPath: path)) |> map { (state, $0) }
        }
        return .single((state, nil))
    }
}

typealias PeerInfoAvatarConfirmation = (Signal<URL, NoError>, @escaping () -> Void) -> Void

func peerInfoAvatarPhotoEditor<Owner: AnyObject>(
    owner: Owner, context: any AccountContextProtocol, confirm: PeerInfoAvatarConfirmation?, removesTemporaryFile: Bool,
    selected: @escaping (Owner, URL) -> Void
) -> (Signal<NSImage, NoError>) -> Void {
    { [weak owner] images in
        let paths = images |> mapToSignal { putToTemp(image: $0, compress: true) } |> deliverOnMainQueue
        _ = paths.start(next: { [weak owner] path in
            PeerInfoUIHooks.shared.loadSquareAvatarImageEditor(URL(fileURLWithPath: path), context, confirm, { [weak owner] url in
                if let owner { selected(owner, url) }
            }, {
                if removesTemporaryFile { removeFile(at: path) }
            }) { [weak owner] controller in
                guard owner != nil, let controller else { return }
                LoomScreens.present(controller, for: context.window, style: .alert)
            }
        })
    }
}

func peerInfoAvatarFilePicker(
    context: any AccountContextProtocol, photo: @escaping (Signal<NSImage, NoError>) -> Void,
    video: @escaping (Signal<PeerInfoVideoAvatarState, NoError>) -> Void,
    prompt: @escaping () -> String, confirm: PeerInfoAvatarConfirmation?
) -> () -> Void {
    {
        FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts + FeatureFilePanelsHooks.videoExts, allowMultiple: false, for: context.window) { paths in
            guard let path = paths?.first else { return }
            isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
                if let image {
                    photo(.single(image))
                } else {
                    PeerInfoUIHooks.shared.selectVideoAvatar(context, path, prompt(), video, confirm)
                }
            }
        }
    }
}
