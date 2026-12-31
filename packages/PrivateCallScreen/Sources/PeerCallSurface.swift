import Foundation
import InputDataUI
import LoomUI
import PlatformServices

struct PeerCallSurfaceUpdate {
    var state: PeerCallState
    var arguments: Arguments
    var size: NSSize
    var animated: Bool
    var videos: [PeerCallVideoFrames.Video]
}

enum PeerCallBackdropMedia {
    static var isAvailable: Bool {
    #if arch(arm64) && canImport(Darwin)
        return true
    #else
        return false
    #endif
    }
}

final class PeerCallMedia: LoomScreenLibrary {
    let chrome = PeerCallChrome()
    let video: PeerCallVideoFrames
    private let avatars: (any PeerCallAvatarImages)?
    var audioLevel: ((Double) -> Void)?

    init(avatars: (any PeerCallAvatarImages)? = nil) {
        self.avatars = avatars
        video = PeerCallVideoFrames(photos: avatars)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = chrome.bindings()
        screen.images = video
    }

    func attach(_ screen: LoomScreenController) { chrome.screen = screen }

    func updateAudioLevel(_ level: Float) {
        audioLevel?(Double(max(0, min(1, level))))
    }

    func update(_ update: PeerCallSurfaceUpdate) {
        let peer = update.state.peer
        avatars?.update([peer].compactMap { $0 } + update.state.externalState.participants)
        let appearance = PeerCallSurfaceAppearance(metal: PeerCallBackdropMedia.isAvailable, avatar: peer.flatMap { avatars?.imageName($0.id) } ?? "")
        chrome.update(update.state, arguments: update.arguments, size: update.size, animated: update.animated, appearance: appearance, videos: video.bind(update.videos))
    }
}

final class PeerCallSurface {
    let media: PeerCallMedia
    let controller: LoomScreenController

    init?(environment: LoomUIEnvironment?, avatars: (any PeerCallAvatarImages)? = nil) {
        guard let environment else { return nil }
        let media = PeerCallMedia(avatars: avatars)
        guard let controller = LoomScreens.controller("call.peer", environment: environment, native: ["media": media]) as? LoomScreenController else { return nil }
        self.media = media
        self.controller = controller
        controller.loadViewIfNeeded(.zero)
        controller.platformView?.dragThreshold = 0
        controller.platformView?.passesThroughNonInteractive = true
        controller.platformView?.claimsUnhandledHit = { _ in true }
        media.audioLevel = { [weak controller] level in
            controller?.set("level", .double(level))
        }
    }

    private(set) lazy var view = controller.view

    var frame: NSRect {
        get { view.frame }
        set {
            let sizeChanged = view.frame.size != newValue.size || controller.platformView?.frame.size != newValue.size
            view.frame = newValue
            if sizeChanged { controller.viewDidResized(newValue.size) }
        }
    }

    func resize(to size: NSSize) {
        if frame.size != size || controller.platformView?.frame.size != size {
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

    static func run(dark: Bool, environment: LoomUIEnvironment? = nil, onLoaded: ((LoomScreenController, PeerCallMedia) -> Void)? = nil) {
        autoreleasepool {
            _ = try? LoomScreenSource.bundled(id: "call.peer", bundle: .module).bundledDocument()
            LoomMaterialWarmup.warm("dark", dark: dark)
            guard let environment else { return }
            let media = PeerCallMedia()
            guard let controller = LoomScreens.controller("call.peer", environment: environment, native: ["media": media]) as? LoomScreenController else { return }
            withExtendedLifetime(media) {
                controller.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 720, height: 560))
                let size = NSSize(width: 720, height: 560)
                media.update(PeerCallSurfaceUpdate(state: PeerCallState(), arguments: Arguments(openSettings: {}, addMembers: { _ in }), size: size, animated: false, videos: []))
                controller.platformView?.updateNow()
                onLoaded?(controller, media)
            }
        }
    }
}
