import CallVideoLayer
import Foundation
import InputDataUI
import LoomApp
import LoomTelegram
import LoomUI
import PlatformServices
import SwiftSignalKit

struct PeerCallCaption: Equatable, LoomEncodableRecord {
    let id: Int64
    let speaker: UInt32
    let name: String
    let text: String
}

enum PeerCallCommand: Equatable {
    case end, redial, accept, mute, screencast
    case camera(Bool), invite(String), settings
}

final class PeerCallMedia: LoomScreenLibrary, LoomImageSource {
    #if arch(arm64) && canImport(Darwin)
    static let metal = true
    #else
    static let metal = false
    #endif

    private weak var screen: LoomScreenController?
    var avatars: (any LoomPeerAvatarSource)?
    var perform: ((PeerCallCommand) -> Void)?
    private var captions: [PeerCallCaption] = []
    private var snapshot: Value?

    struct Video {
        let view: CallVideoPictures
        let isIncoming: Bool
    }

    private static let prefix = "peerCall:video:"

    private var streams: [String: (view: CallVideoPictures, id: String)] = [:]
    private var nextId = 0

    func handles(_ name: String) -> Bool { name.hasPrefix(Self.prefix) || avatars?.handles(name) == true }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else { return avatars?.loadImage(name, size: size, scale: scale, update: update) }
        return streams[name].map { stream, _ in
            LoomImageRequest(cancel: stream.watch(size: CGSize(width: size.width * scale, height: size.height * scale)) { [weak self, weak stream] picture in
                if let stream, self?.streams[name]?.view === stream { update(picture, false) }
            })
        }
    }

    private func bind(_ videos: [Video], paused: Bool) -> [CallVideoRecord] {
        var previous = streams
        streams = [:]
        defer { previous.values.forEach { $0.view.stopWatching() } }
        return videos.compactMap { video in
            guard video.isIncoming || !paused, let metrics = video.view.videoMetrics else { return nil }
            let id: String
            if let kept = previous.first(where: { $0.value.view === video.view }) {
                id = kept.value.id
                previous.removeValue(forKey: kept.key)
            } else {
                nextId += 1
                id = "v\(nextId)"
            }
            let source = "\(Self.prefix)\(id):\(metrics.turns)\(metrics.isMirrored ? "m" : "")", size = metrics.displayResolution
            streams[source] = (video.view, id)
            return CallVideoRecord(id: id, source: source, incoming: video.isIncoming, mirrored: metrics.isMirrored, turns: metrics.turns,
                         resolution: .init(width: size.width, height: size.height))
        }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = LoomLibraries([LoomTelegramLibraries.library("peerCall")])
        libraries.bind.peerCall.mute { [weak self] _ in self?.perform?(.mute) }
        libraries.bind.peerCall.screencast { [weak self] _ in self?.perform?(.screencast) }
        libraries.bind.peerCall.accept { [weak self] _ in self?.perform?(.accept) }
        libraries.bind.peerCall.redial { [weak self] _ in self?.perform?(.redial) }
        libraries.bind.peerCall.end { [weak self] _ in self?.perform?(.end) }
        libraries.bind.peerCall.camera { [weak self] on, _ in self?.perform?(.camera(on)) }
        libraries.bind.peerCall.invite { [weak self] title, _ in self?.perform?(.invite(title)) }
        libraries.bind.peerCall.settings { [weak self] _ in self?.perform?(.settings) }
        libraries.bind.peerCall.cameraSettings { _ in Platform.current.workspace.openSettings(.camera) }
        screen.libraries = libraries
        screen.images = self
    }

    func attach(_ screen: LoomScreenController) { self.screen = screen }

    func setCaptions(_ lines: [PeerCallCaption]) {
        guard captions != lines else { return }
        captions = lines
        screen?.set("captions", lines.loomValue)
    }

    func updateAudioLevel(_ level: Float) {
        screen?.set("level", .double(Double(max(0, min(1, level)))))
    }

    func update(_ state: PeerCallState, size: CGSize, animated: Bool, metal: Bool = PeerCallMedia.metal, videos: [Video] = []) {
        let peer = state.peer
        avatars?.update([peer].compactMap { $0 } + (state.call?.participants ?? []))
        let avatar = avatars == nil ? nil : peer.map { LoomPeerAvatars.name($0.id) }
        let next = CallFacts(state, size: size, scale: System.backingScale, animated: animated, metal: metal, avatar: avatar ?? "", videos: bind(videos, paused: state.call?.isOutgoingVideoPaused == true)).loomValue
        guard snapshot != next else { return }
        snapshot = next
        screen?.handle("callChanged", [next])
    }
}

final class PeerCallSurface {
    let media: PeerCallMedia
    let controller: LoomScreenController
    private let captionsDisposable = MetaDisposable()
    private var state: PeerCallState?
    var incoming: CallVideoPictures? {
        didSet { if oldValue !== incoming { oldValue?.videoMetricsDidUpdate = nil } }
    }
    var outgoing: CallVideoPictures? {
        didSet { if oldValue !== outgoing { oldValue?.videoMetricsDidUpdate = nil } }
    }
    private var isWindowVisible = true

    init?(environment: LoomUIEnvironment?, avatars: (any LoomPeerAvatarSource)? = nil, frame: NSRect = .zero) {
        guard let environment else { return nil }
        let media = PeerCallMedia()
        media.avatars = avatars
        guard let controller = LoomScreens.controller("call.peer", environment: environment, native: ["media": media]) as? LoomScreenController else { return nil }
        self.media = media
        self.controller = controller
        controller.loadViewIfNeeded(frame)
        controller.platformView?.dragThreshold = 0
        controller.platformView?.passesThroughNonInteractive = true
        controller.platformView?.claimsUnhandledHit = { _ in true }
    }

    deinit { captionsDisposable.dispose() }

    private(set) lazy var view = controller.view

    func resize(to size: NSSize) {
        guard view.frame.size != size || controller.platformView?.frame.size != size else { return }
        view.frame.size = size
        controller.viewDidResized(size)
        if let state { update(state, size: size, animated: false) }
    }

    private var animationsActive: Bool {
        view.window != nil && isWindowVisible
    }

    func setWindowVisible(_ visible: Bool) {
        isWindowVisible = visible
        updateAnimationsActivity()
    }

    private func syncVideoPause() {
        let paused = !animationsActive
        for case let view? in [incoming, outgoing] where view.isPaused != paused {
            view.isPaused = paused
        }
    }

    func updateAnimationsActivity() {
        syncVideoPause()
        controller.set("animating", .bool(animationsActive))
    }

    func subscribeCaptions(_ signal: Signal<[PeerCallCaption], NoError>) {
        disconnectCaptions()
        captionsDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] in self?.media.setCaptions($0) }))
    }

    func disconnectCaptions() {
        captionsDisposable.set(nil)
        media.setCaptions([])
    }

    func update(_ state: PeerCallState, size: NSSize, animated: Bool) {
        if state.finished { disconnectCaptions() }
        self.state = state
        syncVideoPause()
        var videos: [PeerCallMedia.Video] = []
        if let incoming { videos.append(.init(view: incoming, isIncoming: true)) }
        if let outgoing { videos.append(.init(view: outgoing, isIncoming: false)) }
        media.update(state, size: size, animated: animated, videos: videos)
    }
}

public enum PeerCallChromePrewarm {
    private static var prepared = false
    private static var warmed = false

    public static func prepare() {
        guard !prepared else { return }
        prepared = true
        DispatchQueue.global(qos: .utility).async {
            _ = try? LoomScreenSource.bundled(id: "call.peer", bundle: .module).bundledDocument()
        }
    }

    public static func warmOnce(dark: Bool, environment: LoomUIEnvironment) {
        guard !warmed else { return }
        warmed = true
        run(dark: dark, environment: environment)
    }

    static func run(dark: Bool, environment: LoomUIEnvironment? = nil, onLoaded: ((LoomScreenController, PeerCallMedia) -> Void)? = nil) {
        autoreleasepool {
            _ = try? LoomScreenSource.bundled(id: "call.peer", bundle: .module).bundledDocument()
            LoomMaterialWarmup.warm("dark", dark: dark)
            let size = NSSize(width: 720, height: 560)
            guard let surface = PeerCallSurface(environment: environment, frame: NSRect(origin: .zero, size: size)) else { return }
            surface.media.update(PeerCallState(), size: size, animated: false)
            surface.controller.platformView?.updateNow()
            onLoaded?(surface.controller, surface.media)
        }
    }
}
