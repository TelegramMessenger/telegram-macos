import Foundation
import InputDataUI
import LoomAppKit
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext

public func selectVideoAvatar(context: any AccountContextProtocol, path: String, localize caption: String, signal: @escaping (Signal<VideoAvatarGeneratorState, NoError>) -> Void, confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)? = nil) {
    guard let video = EditedAvatarVideo(path: path), let contentSize = context.window.contentView?.bounds.size else {
        signal(.single(.error))
        return
    }
    let size = CGSize(width: max(1, contentSize.width - 20), height: max(1, contentSize.height - 20))
    let session = VideoAvatarSession(video: video, confirm: confirm)
    guard let modal = LoomScreens.modal("avatar.video", context: context, state: [
        "windowWidth": .double(size.width), "windowHeight": .double(size.height), "backingScale": .double(context.window.backingScaleFactor),
        "renderWidth": .double(video.renderSize.width), "renderHeight": .double(video.renderSize.height),
        "videoDuration": .double(video.duration), "caption": .string(caption)
    ], native: ["session": session], onResult: session.complete) else {
        signal(.single(.error))
        return
    }
    LoomScreens.present(modal, for: context.window)
    signal(session.result.get())
}

extension Value: VideoAvatarArgument {
    func field(_ name: String) -> Value? {
        guard case let .record(fields) = self else { return nil }
        return fields[name]
    }
}

private final class VideoAvatarSession: LoomScreenLibrary {
    let result = Promise<VideoAvatarGeneratorState>()
    let images = VideoAvatarLoomImages()
    weak var screen: LoomScreenController?
    private let video: EditedAvatarVideo
    private let confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?
    private let thumbnailDisposable = MetaDisposable()
    private let previewDisposable = MetaDisposable()
    private var requests = VideoAvatarRequests()
    private var pendingExport: (request: Int, signal: Promise<VideoAvatarGeneratorState>)?

    init(video: EditedAvatarVideo, confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?) {
        self.video = video
        self.confirm = confirm
    }

    deinit {
        video.stop()
        thumbnailDisposable.dispose()
        previewDisposable.dispose()
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.requests { command, args, call in
            VideoAvatarCommand(command, args: args).map { self.handle($0, reply: call.send) }
            call.reply(.null)
        }
        screen.layers = { [video] element in
            element.style.image == "videoAvatar:player" ? video.playerLayer() : nil
        }
        screen.images = images
    }

    func attach(_ screen: LoomScreenController) { self.screen = screen }

    private func handle(_ command: VideoAvatarCommand, reply: @escaping (String, [Value]) -> Void) {
        switch command {
        case let .playback(trim, position, playing):
            playback(trim, position: position, playing: playing)
        case let .thumbnails(crop, count, tile):
            thumbnails(crop: crop, count: count, tile: tile)
        case let .preview(request, frame, crop, trim, small, animated):
            preview(frame: frame, crop: crop, trim: trim, small: small, animated: animated) { answer in
                reply(answer.event.name, [.int(request), .bool(answer.event.flag)])
            }
        case let .export(request, crop, trim, frame):
            export(request: request, crop: crop, trim: trim, frame: frame) { reply("exportApproved", [.int(request)]) }
        case .stop:
            video.stop()
            requests.stop()
            thumbnailDisposable.set(nil)
            previewDisposable.set(nil)
        }
    }

    private func playback(_ trim: VideoAvatarTrim, position: Double, playing: Bool) {
        guard let time = video.seek(to: position, in: trim) else { return }
        let request = requests.begin(.playback)
        screen?.set("playhead", .double(time / video.duration))
        guard playing else { return }
        video.play(progress: { [weak self] seconds in
            guard let self, self.requests.isLatest(request, .playback), let playhead = trim.playhead(at: seconds, duration: self.video.duration) else { return }
            self.screen?.set("playhead", .double(playhead))
        }, ended: { [weak self] in
            guard let self, self.requests.isLatest(request, .playback) else { return }
            self.playback(trim, position: trim.start, playing: true)
        })
    }

    private func thumbnails(crop: VideoAvatarCrop, count: Int, tile: Double) {
        guard requests.needsThumbnails(for: crop), let frames = video.thumbnails(crop: crop, count: count, tile: tile) else { return }
        let request = requests.beginThumbnails(for: crop)
        thumbnailDisposable.set((frames |> delay(0.2, queue: .concurrentDefaultQueue()) |> deliverOnMainQueue).start(next: { [weak self] frames, _ in
            guard let self, self.requests.isLatest(request, .thumbnails) else { return }
            self.images.store.thumbnails = frames
            self.screen?.set("filmstrip", .record(["revision": .int(self.requests.nextRevision()), "count": .int(frames.count)]))
        }))
    }

    private func preview(frame: Double?, crop: VideoAvatarCrop, trim: VideoAvatarTrim, small: Double, animated: Bool, reply: @escaping (VideoAvatarPreviewReply) -> Void) {
        let request = requests.begin(.preview)
        previewDisposable.set(nil)
        guard let frame else {
            images.store.cover = nil
            images.store.coverSmall = nil
            return
        }
        guard let covers = video.preview(at: frame, in: trim, crop: crop, small: small) else {
            reply(.done(success: false))
            return
        }
        var received = false
        previewDisposable.set((covers |> take(1) |> deliverOnMainQueue).start(next: { [weak self] high, low in
            received = true
            guard let self, self.requests.isLatest(request, .preview) else { return }
            if let high, let low {
                self.images.store.cover = high
                self.images.store.coverSmall = low
            }
            VideoAvatarPreviewReply.received(images: high != nil && low != nil, animated: animated).forEach(reply)
        }, completed: { [weak self] in
            guard !received, self?.requests.isLatest(request, .preview) == true else { return }
            reply(.done(success: false))
        }))
    }

    private func export(request: Int, crop: VideoAvatarCrop, trim: VideoAvatarTrim, frame: Double?, approve: @escaping () -> Void) {
        guard let states = video.export(crop: crop, trim: trim, frame: frame) else { return }
        let export = Promise<VideoAvatarGeneratorState>()
        export.set(states)
        pendingExport = (request, export)
        guard let confirm else {
            approve()
            return
        }
        let thumbnail = export.get() |> mapToSignal { value -> Signal<URL, NoError> in
            guard let path = value.thumbnailPath(includeCompleted: true) else { return .never() }
            return .single(URL(fileURLWithPath: path))
        }
        confirm(thumbnail, approve)
    }

    func complete(_ value: Value) {
        if let pendingExport, pendingExport.request == value.asInt {
            result.set(pendingExport.signal.get())
        }
        pendingExport = nil
    }
}

private final class VideoAvatarLoomImages: LoomImageSource {
    var store = VideoAvatarImages<LoomPixelImage>()

    func handles(_ name: String) -> Bool { VideoAvatarImages<LoomPixelImage>.handles(name) }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if let found = store.image(named: name) { update(found.image, found.animated) }
        return nil
    }
}
