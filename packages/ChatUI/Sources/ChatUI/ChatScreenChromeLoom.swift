import Cocoa
import LoomAppKit; import ColorEquality
import TelegramContext
import TelegramMedia
import TelegramTheme
import InputDataUI
import TelegramUtils
import LoomCore
import LoomUI

final class ChatScreenChromeHost {
    typealias Motion = ChatInputRootGlassLoomHost.Motion

    private static let navigationIdentifier = NSUserInterfaceItemIdentifier("chat.screen.navigation")

    static func isRecordingNavigationHit(in window: NSWindow, at point: NSPoint) -> Bool {
        var view = window.contentView?.hitTest(point)
        while let current = view {
            if let loom = current as? LoomView, loom.identifier == navigationIdentifier {
                return containsNavigationHit(in: loom, at: loom.convert(point, from: nil))
            }
            view = current.superview
        }
        return false
    }

    static func containsNavigationHit(in view: LoomView, at point: CGPoint) -> Bool {
        view.interactiveElement(at: point)?.style.id.hasPrefix("nav.") == true
    }

    let screen: LoomEmbeddedScreen
    var view: LoomView { screen.view }
    var onNavigation: ((String) -> Void)?
    var onOverlay: ((String) -> Void)?
    private let images: ChatHeaderClusterImages
    private let mediaImages: LoomMediaImages
    private var glassValue: Value
    private var tint: Value
    private var appearance: String
    private var size: NSSize
    private var pushedNavigation: Value = .list([])
    private var pushedProgress: NSRect?
    private weak var navigationTheme: TelegramPresentationTheme?
    private var liteBlur = false

    convenience init?(context: any AccountContextProtocol, environment: LoomUIEnvironment, frame: NSRect, chatTheme: TelegramPresentationTheme) {
        self.init(account: context as AnyObject, environment: environment, frame: frame, chatTheme: chatTheme)
    }

    init?(account: AnyObject?, environment: LoomUIEnvironment, frame: NSRect, chatTheme: TelegramPresentationTheme, navigationOnly: Bool = false) {
        let size = frame.size
        let tint = ChatScreenChromeHost.tint(chatTheme)
        let appearance = ChatInputRootGlassLoomHost.appearance(chatTheme)
        let glassValue = ChatScreenChromeHost.glassRecord(size: size, tint: tint, appearance: appearance)
        let images = ChatHeaderClusterImages()
        let mediaImages = LoomMediaImages(fallback: images)
        var state: [String: Value] = ["g": glassValue, "input": .list([]), "nav": .list([])]
        if navigationOnly { state["navigationOnly"] = .bool(true) }
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.screen.chrome", bundle: .module), environment: environment, account: account, frame: NSRect(origin: .zero, size: size), state: state, images: mediaImages) else { return nil }
        self.screen = screen
        self.images = images
        self.mediaImages = mediaImages
        self.glassValue = glassValue
        self.tint = tint
        self.appearance = appearance
        self.size = size
        screen.presentationOverride = chatTheme
        if navigationOnly { view.identifier = Self.navigationIdentifier }
        screen.view.nativeAppearanceSpringPivot = { [weak loomView = screen.view] element, nativeView in
            loomView.flatMap { Self.videoAppearanceSpringPivot(in: $0, for: element, nativeView: nativeView) }
        }
        view.passesThroughNonInteractive = true
        view.bypassesLoomParentResponder = true
        view.pointerTrackingRects = []
        screen.onEvent = { [weak self] name, args in
            guard let self else { return }
            if let id = args.first?.asString {
                if name == "tapOverlay" { self.onOverlay?(id) }
                if name == "tap" { self.onNavigation?(id) }
                return
            }
            guard name == "pointerRegions", args.count == 2 else { return }
            let view = self.view
            view.pointerTrackingRects = (args[0].asList ?? []).compactMap(Self.pointerRect)
            view.hostedSubviewPressRegions = (args[1].asList ?? []).compactMap { value in
                guard let rect = Self.pointerRect(value), let scale = value.asList?.last?.asFiniteDouble else { return nil }
                return LoomHostedSubviewPressRegion(rect: rect, scale: scale)
            }
        }
    }

    private static func pointerRect(_ value: Value) -> CGRect? {
        guard let fields = value.asList, fields.count >= 4,
              let x = fields[0].asFiniteDouble, let y = fields[1].asFiniteDouble,
              let width = fields[2].asFiniteDouble, let height = fields[3].asFiniteDouble else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func videoAppearanceSpringPivot(in loomView: LoomView, for element: Element, nativeView: NSView) -> CGPoint? {
        guard element.style.image == "lottie:improving_video:tint" else {
            return nil
        }
        var ancestor = element.parent
        while let panel = ancestor {
            if panel.style.id == "video" {
                let frame = loomView.rect(of: panel)
                let scale = loomView.window?.backingScaleFactor ?? 2
                let center = NSPoint(x: frame.minX + floorToScreenPixels(scale, frame.width / 2),
                                     y: frame.minY + floorToScreenPixels(scale, frame.height / 2))
                return nativeView.convert(center, from: loomView)
            }
            ancestor = panel.parent
        }
        return nil
    }

    static func tint(_ chatTheme: TelegramPresentationTheme) -> Value {
        ChatInputRootGlassLoomHost.tintValue(chatTheme.colors.background.withAlphaComponent(0.3))
    }

    static func glassRecord(size: NSSize, tint: Value, appearance: String) -> Value {
        .record(LoomRecord([
            "w": .double(Double(max(0, size.width))),
            "h": .double(Double(max(0, size.height))),
            "tint": tint,
            "appearance": .string(appearance),
        ]))
    }

    private func icon(_ id: String, _ image: CGImage, _ active: CGImage) -> Value {
        .record(["icon": .string(images.name(id, image: image)), "active": .string(images.name(id + ".active", image: active)),
                 "iw": .double(image.backingSize.width), "ih": .double(image.backingSize.height)])
    }

    func layout(size next: NSSize) {
        guard next != size else { return }
        size = next
        view.setFrameSize(next)
        glassValue = ChatScreenChromeHost.glassRecord(size: next, tint: tint, appearance: appearance)
        updateGlass()
    }

    func update(chatTheme: TelegramPresentationTheme) {
        screen.presentationOverride = chatTheme
        let nextTint = ChatScreenChromeHost.tint(chatTheme)
        let nextAppearance = ChatInputRootGlassLoomHost.appearance(chatTheme)
        guard nextTint != tint || nextAppearance != appearance else { return }
        tint = nextTint
        appearance = nextAppearance
        glassValue = ChatScreenChromeHost.glassRecord(size: size, tint: tint, appearance: appearance)
        updateGlass()
    }

    private func updateGlass() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("glass", [glassValue])
        CATransaction.commit()
    }

    func update(_ frames: ChatScreenLoomLayout.FloatingFrames, theme: TelegramPresentationTheme, motion: Motion) {
        let lite = frames.progress != nil && TelegramUtilsHooks.shared.isLite(.blur)
        guard pushedNavigation != frames.navigation || pushedProgress != frames.progress || lite != liteBlur || theme !== navigationTheme else { return }
        if frames.navigation == .list([]), frames.progress == nil, pushedNavigation == frames.navigation, pushedProgress == nil { return }
        let icons = theme.icons
        let assets: Value = frames.navigation == .list([]) ? .null : .record([
            "scroller": icon("scroller", icons[.chatScrollUp], icons[.chatScrollUpActive]),
            "mentions": icon("mentions", icons[.chatMention], icons[.chatMentionActive]),
            "reactions": icon("reactions", icons[.chat_reactions_badge], icons[.chat_reactions_badge_active]),
            "pollVotes": icon("pollVotes", icons[.chat_poll_votes_badge], icons[.chat_poll_votes_badge_active])
        ])
        let progress: Value = frames.progress.map { rect in
            .record(["on": .bool(true), "x": .double(rect.minX), "y": .double(rect.minY), "blur": .bool(theme.shouldBlurService && !lite),
                     "fill": .string(theme.chatServiceItemColor.loomSRGBHex), "tint": .string(theme.blurServiceColor.loomSRGBHex),
                     "color": .string(theme.chatServiceItemTextColor.loomSRGBHex)])
        } ?? .record(["on": .bool(false)])
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("prepareColumn", [frames.navigation, .bool(frames.progress != nil), .bool(motion.isAnimated)])
        CATransaction.commit()
        pushedNavigation = frames.navigation
        pushedProgress = frames.progress
        navigationTheme = theme
        liteBlur = lite
        CATransaction.begin()
        CATransaction.setDisableActions(!motion.isAnimated)
        _ = screen.handle("showColumn", [frames.navigation, assets, .double(System.backingScale), progress, .double(motion.isAnimated ? motion.duration : 0), .string(motion.curve)])
        CATransaction.commit()
    }

    func update(edges: [Value], selecting: Bool, motion: Motion) {
        CATransaction.begin()
        CATransaction.setDisableActions(!motion.isAnimated)
        _ = screen.handle("paintEdgeFacts", [.list(edges), .bool(selecting), .double(motion.duration), .string(motion.curve)])
        CATransaction.commit()
    }

    func update(overlays: ChatScreenOverlays, motion: Motion) {
        CATransaction.begin()
        CATransaction.setDisableActions(!motion.isAnimated)
        _ = screen.handle("overlays", overlays.values(motion: motion))
        screen.view.updateNow()
        CATransaction.commit()
    }

    func setVideoThumbnail(_ item: LoomMediaImages.Item?) {
        if let item {
            mediaImages.update(["videoThumb": item])
        } else {
            mediaImages.remove(["videoThumb"])
        }
    }
}
