import AppKit
import Postbox
import TGUIKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

struct PeerCallSurfaceUpdate {
    var state: PeerCallState
    var arguments: Arguments
    var size: NSSize
    var hideOutside: Bool
    var largeVideo: Bool
    var keyAnimationDuration: Double
    var corner: String
    var large: PeerCallVideoLoomLibrary.Video?
    var small: PeerCallVideoLoomLibrary.Video?
    var forceVideo: Bool
}

final class PeerCallSurfaceLibrary {
    let chrome: PeerCallChromeLoomLibrary
    let video = PeerCallVideoLoomLibrary()
    private let avatar: PeerCallAvatarImageSource
    private var animationsActive = true
    var drawnLevel: ((Double) -> Void)?

    private let hostsNativeLayers: Bool

#if arch(arm64)
    private var backdropStorage: PeerCallBackdrop?

    private var backdrop: PeerCallBackdrop? {
        if let backdropStorage {
            return backdropStorage
        }
        guard hostsNativeLayers else {
            return nil
        }
        let backdrop = PeerCallBackdrop()
        backdrop.setActive(animationsActive)
        backdropStorage = backdrop
        return backdrop
    }
#endif

    private lazy var audioLevel = PeerCallAudioLevel(drivesNativeBlob: { [weak self] in
        self?.hasNativeBlob ?? false
    }, setNativeScale: { [weak self] scale in
        self?.setNativeBlobScale(scale)
    }, setDrawnLevel: { [weak self] level in
        self?.drawnLevel?(level)
    })

    init(participantAvatars: (any PeerCallParticipantAvatars)? = nil, callAvatar: (any PeerCallAvatarImages)? = nil, hostsNativeLayers: Bool = true) {
        self.hostsNativeLayers = hostsNativeLayers
        let avatar = PeerCallAvatarImageSource(source: callAvatar)
        self.avatar = avatar
        chrome = PeerCallChromeLoomLibrary(participantAvatars: participantAvatars, callAvatar: avatar)
    }

    func make() -> (libraries: LoomLibraries, media: LoomNativeControlFactory, layers: LoomHostedLayerFactory, images: LoomImageSource) {
        let libraries = LoomLibraries([LoomTelegramLibraries.peerCallChrome, LoomTelegramLibraries.peerCallVideo])
        chrome.install(into: libraries)
        video.install(into: libraries)
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            self?.video.control(for: element.style.image)
        }
        let layers: LoomHostedLayerFactory = { [weak self] element in
            self?.hostedLayer(for: element.style.image)
        }
        return (libraries, media, layers, chrome.imageSource)
    }

    private func hostedLayer(for name: String) -> LoomHostedLayer? {
    #if arch(arm64)
        switch name {
        case PeerCallBackdropMedia.background:
            return backdrop?.backgroundHostedLayer()
        case PeerCallBackdropMedia.blob:
            return backdrop?.blobHostedLayer()
        default:
            return nil
        }
    #else
        return nil
    #endif
    }

    var createdNativeBackdrop: Bool {
    #if arch(arm64)
        return backdropStorage != nil
    #else
        return false
    #endif
    }

    var hasNativeBlob: Bool {
    #if arch(arm64)
        return backdropStorage?.hasBlob ?? false
    #else
        return false
    #endif
    }

    var nativeBlobInHierarchy: Bool {
    #if arch(arm64)
        return backdropStorage?.blob.isInHierarchy ?? false
    #else
        return false
    #endif
    }

    private func setNativeBlobScale(_ scale: CGFloat) {
    #if arch(arm64)
        backdropStorage?.setBlobScale(scale)
    #endif
    }

    func setCaptions(_ lines: [PeerCallCaption]) {
        chrome.setCaptions(lines)
    }

    func setAnimationsActive(_ active: Bool) {
        guard animationsActive != active else { return }
        animationsActive = active
    #if arch(arm64)
        backdropStorage?.setActive(active)
    #endif
        audioLevel.setActive(active)
    }

    func updateAudioLevel(_ level: Float) {
        audioLevel.update(level)
    }

    func stopAudioLevel() {
        audioLevel.stop()
    }

    func update(_ update: PeerCallSurfaceUpdate, loomView: LoomView?) {
        var avatarName = ""
        if !update.largeVideo, let peer = update.state.peer?._asPeer() {
            avatarName = avatar.update(peer)
        }
        let appearance = PeerCallSurfaceAppearance(metal: PeerCallBackdropMedia.isAvailable, stateIndex: update.state.stateIndex, avatar: avatarName)
    #if arch(arm64)
        backdrop?.update(stateIndex: update.state.stateIndex, size: update.size, animated: update.keyAnimationDuration > 0)
    #endif
    #if arch(arm64)
        backdropStorage?.setBlobVisible(!update.largeVideo)
    #endif
        audioLevel.setBlobVisible(!update.largeVideo)
        video.update(size: update.size, duration: update.keyAnimationDuration, corner: update.corner, large: update.large, small: update.small, force: update.forceVideo)
        chrome.update(update.state, arguments: update.arguments, size: update.size, hideOutside: update.hideOutside, largeVideo: update.largeVideo, keyAnimationDuration: update.keyAnimationDuration, appearance: appearance, loomView: loomView)
        audioLevel.refresh()
    }
}

final class PeerCallSurfaceHost: NSView {
    let library: PeerCallSurfaceLibrary
    private let controller: ViewController

    init?(environment: LoomUIEnvironment?, participantAvatars: (any PeerCallParticipantAvatars)? = nil, callAvatar: (any PeerCallAvatarImages)? = nil, swap: @escaping (Bool) -> Void = { _ in }, snap: @escaping (String) -> Void = { _ in }) {
        guard let environment else { return nil }
        PrivateCallScreenLoomScreens.ensureRegistered()
        let library = PeerCallSurfaceLibrary(participantAvatars: participantAvatars, callAvatar: callAvatar)
        guard let controller = LoomScreens.controller("call.peer", environment: environment, native: ["library": library]) else { return nil }
        library.video.onSwap = swap
        library.video.onSnap = snap
        self.library = library
        self.controller = controller
        super.init(frame: .zero)
        controller.view.autoresizingMask = [.width, .height]
        addSubview(controller.view)
        loomView?.nativesFollowPaintOrder = true
        loomView?.nativeMovesFollowCurve = true
        loomView?.dragThreshold = 0
        library.drawnLevel = { [weak self] level in
            (self?.controller as? LoomScreenController)?.set("level", .double(max(0, min(1, level))))
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var loomView: LoomView? {
        (controller as? LoomScreenController)?.loomView
    }

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let loomView, !isHidden else { return nil }
        let local = loomView.convert(point, from: superview)
        guard loomView.interactiveElement(at: local) != nil else { return nil }
        return self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        loomView?.acceptsFirstMouse(for: event) ?? false
    }

    override var mouseDownCanMoveWindow: Bool {
        false
    }

    override func mouseDown(with event: NSEvent) {
        loomView?.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        loomView?.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        loomView?.mouseUp(with: event)
    }

    func setCaptions(_ lines: [PeerCallCaption]) {
        library.setCaptions(lines)
    }

    func setAnimationsActive(_ active: Bool) {
        library.setAnimationsActive(active)
        (controller as? LoomScreenController)?.set("animating", .bool(active))
    }

    func updateAudioLevel(_ level: Float) {
        library.updateAudioLevel(level)
    }

    func stopAudioLevel() {
        library.stopAudioLevel()
    }

    func update(_ update: PeerCallSurfaceUpdate) {
        library.update(update, loomView: loomView)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        controller.view.frame = bounds
        (controller as? LoomScreenController)?.viewDidResized(newSize)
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

    static func run(dark: Bool, environment: LoomUIEnvironment?, onLoaded: ((LoomScreenController, PeerCallSurfaceLibrary) -> Void)?) {
        autoreleasepool {
            _ = try? LoomScreenSource.bundled(id: "call.peer", bundle: .module).bundledDocument()
            PeerCallChromeLoomLibrary.prewarmAssets()
            LoomMaterialWarmup.warm("light", dark: dark)
            guard let environment else { return }
            PrivateCallScreenLoomScreens.ensureRegistered()
            let library = PeerCallSurfaceLibrary(hostsNativeLayers: false)
            guard let controller = LoomScreens.controller("call.peer", environment: environment, native: ["library": library]) as? LoomScreenController else { return }
            withExtendedLifetime(library) {
                controller.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 720, height: 560))
                let size = NSSize(width: 720, height: 560)
                library.update(PeerCallSurfaceUpdate(state: PeerCallState(), arguments: Arguments(toggleSecretKey: {}, openSettings: {}, addMembers: {}), size: size, hideOutside: false, largeVideo: false, keyAnimationDuration: 0, corner: "bottomRight", large: nil, small: nil, forceVideo: false), loomView: controller.loomView)
                controller.loomView?.updateNow()
                onLoaded?(controller, library)
            }
        }
    }
}
