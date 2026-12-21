import AppKit
import LoomAppKit
import InputDataUI
import LoomUI

struct PeerCallSurfaceUpdate {
    var state: PeerCallState
    var arguments: Arguments
    var size: NSSize
    var animated: Bool
    var videos: [PeerCallVideoFrames.Video]
}

enum PeerCallBackdropMedia {
    static var isAvailable: Bool {
    #if arch(arm64)
        return true
    #else
        return false
    #endif
    }
}

final class PeerCallMedia {
    let chrome: PeerCallChrome
    let video = PeerCallVideoFrames()
    private let avatars: (any PeerCallAvatarImages)?
    var audioLevel: ((Double) -> Void)?

    init(avatars: (any PeerCallAvatarImages)? = nil) {
        self.avatars = avatars
        chrome = PeerCallChrome(avatars: avatars)
    }

    func make() -> LoomScreenConfiguration {
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            self?.video.control(for: element)
        }
        let layers: LoomHostedLayerFactory = { [weak self] in self?.video.layer(for: $0) }
        return LoomScreenConfiguration(media: media, layers: layers, images: chrome.imageSource, configure: { [weak self] controller in
            guard let screen = controller as? LoomScreenController else { return }
            self?.chrome.attach(screen)
            self?.video.screen = screen
        })
    }

    func updateAudioLevel(_ level: Float) {
        audioLevel?(Double(max(0, min(1, level))))
    }

    func update(_ update: PeerCallSurfaceUpdate) {
        let peer = update.state.peer?._asPeer()
        avatars?.update([peer].compactMap { $0 } + update.state.externalState.participants.map { $0._asPeer() })
        let appearance = PeerCallSurfaceAppearance(metal: PeerCallBackdropMedia.isAvailable, avatar: peer.flatMap { avatars?.imageName($0.id) } ?? "")
        video.update(size: update.size, animated: update.animated, videos: update.videos)
        chrome.update(update.state, arguments: update.arguments, size: update.size, animated: update.animated, appearance: appearance)
    }
}

final class PeerCallSurface {
    let media: PeerCallMedia
    private let controller: LoomScreenController

    init?(environment: LoomUIEnvironment?, avatars: (any PeerCallAvatarImages)? = nil) {
        guard let environment else { return nil }
        PrivateCallScreenLoomScreens.ensureRegistered()
        let media = PeerCallMedia(avatars: avatars)
        guard let controller = LoomScreens.controller("call.peer", environment: environment, native: ["media": media]) as? LoomScreenController else { return nil }
        self.media = media
        self.controller = controller
        controller.loadViewIfNeeded(.zero)
        loomView?.nativesFollowPaintOrder = true
        loomView?.nativeMovesFollowCurve = true
        loomView?.dragThreshold = 0
        loomView?.passesThroughNonInteractive = true
        loomView?.claimsUnhandledHit = { _ in true }
        media.audioLevel = { [weak controller] level in
            controller?.set("level", .double(level))
        }
    }

    var view: NSView { controller.view }
    var loomView: LoomView? { controller.loomView }

    var frame: NSRect {
        get { view.frame }
        set {
            let sizeChanged = view.frame.size != newValue.size || loomView?.frame.size != newValue.size
            view.frame = newValue
            if sizeChanged { controller.viewDidResized(newValue.size) }
        }
    }

    func resize(to size: NSSize) {
        if frame.size != size || loomView?.frame.size != size {
            frame = NSRect(origin: frame.origin, size: size)
        }
    }

    func setAnimationsActive(_ active: Bool) {
        controller.set("animating", .bool(active))
    }

    func update(_ update: PeerCallSurfaceUpdate) {
        media.update(update)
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

    public static func run(dark: Bool, environment: LoomUIEnvironment? = nil) {
        run(dark: dark, environment: environment, onLoaded: nil)
    }

    static func run(dark: Bool, environment: LoomUIEnvironment?, onLoaded: ((LoomScreenController, PeerCallMedia) -> Void)?) {
        autoreleasepool {
            _ = try? LoomScreenSource.bundled(id: "call.peer", bundle: .module).bundledDocument()
            LoomMaterialWarmup.warm("light", dark: dark)
            guard let environment else { return }
            PrivateCallScreenLoomScreens.ensureRegistered()
            let media = PeerCallMedia()
            guard let controller = LoomScreens.controller("call.peer", environment: environment, native: ["media": media]) as? LoomScreenController else { return }
            withExtendedLifetime(media) {
                controller.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 720, height: 560))
                let size = NSSize(width: 720, height: 560)
                media.update(PeerCallSurfaceUpdate(state: PeerCallState(), arguments: Arguments(openSettings: {}, addMembers: { _ in }), size: size, animated: false, videos: []))
                controller.loomView?.updateNow()
                onLoaded?(controller, media)
            }
        }
    }
}
