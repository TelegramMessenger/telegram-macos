import Foundation
import PlatformServices
import ChatHeaderPanels
import ChatInputPanel
import TelegramContext
import TelegramMedia
import TelegramTheme
import InputDataUI
import Localization
import LoomCore
import Colors
import LoomUI

final class ChatScreenLoomHost {
    private let embedded: LoomEmbeddedScreen?
    let view: LoomView
    let slots = ChatScreenSlots()
    var onEvent: ((String, [Value]) -> Void)?
    private weak var page: LoomScreenController?
    private let wallpapers = ChatScreenWallpaperImages()
    let images: LoomMediaImages
    private let headerSources: ChatHeaderSceneSources
    let pins: ChatHistoryPinSources
    private let composerSources: ChatComposerSceneSources
    var partClaims: ((CGPoint) -> Bool)?
    let avatars: any LoomPeerAvatarSource
    private var wake: PlatformObservation?
    private let environment: LoomUIEnvironment
    private var wallpaper: ChatScreenWallpaper
    private var mode: TableBackgroundMode?
    private var average: String?
    private var chatTheme: TelegramPresentationTheme
    private var skinObserver: NSObjectProtocol?

    init?(context: any AccountContextProtocol, frame: NSRect, chatTheme: TelegramPresentationTheme, page: LoomScreenController?) {
        let environment = (context as? LoomUIContextProviding)?.loomUI ?? InputDataUIHooks.shared.loomEnvironment(chatTheme) ?? LoomUIEnvironment {
            LoomUIContext(theme: chatTheme.colors.isDark ? .dark : .light, localize: _NSLocalizedString)
        }
        let wallpaper = ChatScreenWallpaper.make(.plain, background: chatTheme.colors.background, isDark: chatTheme.colors.isDark, pattern: { _ in "" })
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: ChatTopicImages(account: context.account, fallback: wallpapers), placeholderFont: { _ in .avatar(13) })
        let images = LoomMediaImages(fallback: avatars), fallback = (context as? LoomUIContextProviding)?.loomMedia
        let composer = ChatComposerSceneSources(scene: images)
        let pins = ChatHistoryPinSources(fallback: (context as? LoomUIContextProviding)?.loomImages)
        let header = ChatHeaderSceneSources(scene: composer, fallback: pins)
        let media: LoomNativeControlFactory = { [slots] element, changed in
            slots.control(named: element.style.image) ?? header.media(element) ?? composer.media(element) ?? pins.pins?.photos.control(element) ?? fallback?(element, changed)
        }
        let layers: LoomHostedLayerFactory = { header.layer($0) ?? composer.layer($0) ?? pins.pins?.headers.layer($0) ?? pins.pins?.empty.card?.layer($0) }
        if let page, let view = page.loomView {
            embedded = nil
            self.view = view
            page.images = header
            page.media = media
            page.layers = layers
        } else {
            embedded = LoomEmbeddedScreen(.bundled(id: "chat.screen", bundle: .module), environment: environment, account: context, frame: frame, images: header, media: media, layers: layers)
            guard let embedded else { return nil }
            view = embedded.view
        }
        self.page = page
        self.images = images
        headerSources = header
        self.pins = pins
        composerSources = composer
        self.avatars = avatars
        self.environment = environment
        self.chatTheme = chatTheme
        self.wallpaper = wallpaper
        average = chatTheme.colors.chatBackground.loomSRGBHex
        attachChrome()
        _ = view.handle("open", [.double(frame.width), .double(frame.height), wallpaperValue])
        view.updateNow()
        slots.ensure(in: view)
        skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { [weak self] _ in
            self?.refreshWallpaper()
        }
    }

    private var wallpaperMode: TableBackgroundMode {
        let mode = self.mode ?? .plain
        guard let skin = LoomSkinHost.wallpaper(dark: chatTheme.colors.isDark), chatTheme.wallpaper.wallpaper == chatTheme.colors.wallpaper.wallpaper, LoomScreenResolver.lockedScreen?("chat.screen") != true else { return mode }
        let colors = skin.colors.compactMap { LoomSkinMenuStyle.color($0).map { PlatformColor($0) } }
        guard let first = colors.first else { return mode }
        if skin.pattern, case let .background(image, _, _, _) = mode {
            return .background(image: image, intensity: Int32(skin.intensity), colors: colors.map(\.cgColor), rotation: Int32(skin.rotation))
        }
        return colors.count == 1 ? .color(color: first.cgColor) : .gradient(colors: colors.map(\.cgColor), rotation: Int32(skin.rotation))
    }

    var header: ChatHeaderScene {
        ChatHeaderScene(view: view, sources: headerSources, viewport: { [weak self] in
            self?.slots.viewportFrame ?? .zero
        }, popup: { [weak self] popup in
            self?.slots.mount(popup, slot: .header)
        }, plugin: { [weak self] plugin in
            self?.slots.show(plugin, slot: .header, as: .plugin)
        })
    }

    var composer: ChatComposerScene {
        ChatComposerScene(view: view, sources: composerSources, viewport: { [weak self] in self?.slots.viewportFrame ?? .zero })
    }

    private var wallpaperValue: Value {
        guard case let .record(record) = wallpaper.value() else { return .null }
        return .record(record.merging(["average": average.map(Value.string) ?? .null]))
    }

    private static let identifier = "chat.screen"

    static func isRecordingNavigationHit(in window: PlatformWindow, at point: NSPoint) -> Bool {
        guard let view = window.host(at: point) as? LoomView, view.identifier?.rawValue == identifier else { return false }
        return containsNavigationHit(in: view, at: view.convert(point, from: nil))
    }

    static func containsNavigationHit(in view: LoomView, at point: CGPoint) -> Bool {
        view.interactiveElement(at: point)?.style.id.hasPrefix("nav.") == true
    }

    func claims(_ point: CGPoint) -> Bool {
        (view.takesClick(at: point) || partClaims?(point) == true) && !slots.covers(point)
    }

    private func attachChrome() {
        view.identifier = .init(Self.identifier)
        view.pointerTrackingRects = []
        view.hostedLayerFilter = { ChatHeaderSceneSources.claims($0) || ChatComposerSceneSources.claims($0) || ChatHistoryPinSources.claims($0) || LoomScreenController.defaultLayers?.claims($0) == true }
        view.claimsHitBeforeSubviews = { [weak self] in self?.claims($0) == true }
        view.nativeAppearanceSpringPivot = { [weak view] element, native in
            guard let view, element.style.image == "lottie:improving_video:tint", let panel = view.element(id: "video") else { return nil }
            let frame = view.rect(of: panel)
            return native.convert(NSPoint(x: frame.midX, y: frame.midY), from: view)
        }
        let forward = view.onEmit
        view.onEmit = { [weak self] name, args in
            if name == "tap" || name == "anchor" || name == "sidebarToggled" || name.hasPrefix("monoforum") {
                self?.onEvent?(name, args)
            } else if name == "pointerRegions", args.count == 2 {
                self?.track(hover: args[0].asList ?? [], press: args[1].asList ?? [])
            } else if self?.pins.pins?.perform(name, args) != true {
                forward?(name, args)
            }
        }
        wake = Platform.current.workspace.observe(.didWake) { [weak self] in self?.send("wake") }
    }

    private func track(hover: [Value], press: [Value]) {
        view.pointerTrackingRects = hover.compactMap(ChatScreenLoomLayout.rect)
        view.hostedSubviewPressRegions = press.compactMap { value in
            guard let fields = value.asList, let scale = fields.last?.asFiniteDouble, let rect = ChatScreenLoomLayout.rect(.list(Array(fields.dropLast()))) else { return nil }
            return LoomHostedSubviewPressRegion(rect: rect, scale: scale)
        }
    }

    func send(_ name: String, _ arguments: Value...) {
        Platform.current.compositor.batch(animated: false) { _ = view.handle(name, arguments) }
    }

    func update(_ name: String, _ arguments: Value...) {
        _ = view.runtime.handle(name, arguments)
        if view.hasPendingUpdate { flush() }
    }

    func flush() {
        Platform.current.compositor.batch(animated: false) { view.updateNow() }
        slots.ensure(in: view)
    }

    func updateWallpaper(_ mode: TableBackgroundMode) {
        self.mode = mode
        refreshWallpaper()
    }

    func updateTheme(_ chatTheme: TelegramPresentationTheme) {
        self.chatTheme = chatTheme
        refreshWallpaper()
        embedded?.presentationOverride = chatTheme
        page?.presentationOverride = chatTheme
    }

    private func refreshWallpaper() {
        let next = ChatScreenWallpaper.make(wallpaperMode, background: chatTheme.colors.background, isDark: chatTheme.colors.isDark, pattern: { [wallpapers] image in
            wallpapers.name(for: image)
        })
        guard next != wallpaper else { return }
        wallpaper = next
        switch wallpaperMode {
        case .plain: average = chatTheme.colors.chatBackground.loomSRGBHex
        case let .background(image, _, colors, _) where colors?.isEmpty != false: average = averageColor(of: image).loomSRGBHex
        default: average = nil
        }
        _ = view.runtime.handle("wallpaper", [wallpaperValue])
        flush()
    }

    private(set) var security: LoomEmbeddedScreen?
    private var securityTimer: DispatchSourceTimer?
    private var securityFacts: [Bool] = []

    func watchSecurity(serviceChat: Bool, activeCall: @escaping () -> Bool, back: @escaping () -> Void,
                       confirm: @escaping (_ title: String, _ text: String, _ button: String, _ confirmed: @escaping () -> Void) -> Void) {
        guard serviceChat, security == nil else { return }
        guard let security = LoomEmbeddedScreen(.bundled(id: "chat.security", bundle: .module), environment: environment, account: nil, frame: slots.viewportFrame) else { return }
        self.security = security
        security.view.isHidden = true
        let cover = LoomViewSlot(security.view)
        security.onEvent = { [weak self, weak security, weak cover] name, args in
            switch name {
            case "visible":
                guard let cover else { return }
                cover.view.isHidden = args.first?.isTruthy != true
                self?.slots.silence(cover, cover.view.isHidden)
            case "back":
                back()
            case "dismiss":
                guard args.count == 4 else { return }
                confirm(args[0].text, args[1].text, args[2].text) { [weak security] in
                    _ = security?.handle("showChat", [args[3]])
                }
            default:
                break
            }
        }
        cover.onUpdate = { [weak security] element in
            _ = security?.handle("layout", [.double(element.frame.width), .double(element.frame.height)])
        }
        slots.mount(cover, slot: .overlay, placement: .fill)
        slots.silence(cover, true)
        pushSecurity(call: activeCall())
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            self?.pushSecurity(call: activeCall())
        }
        securityTimer = timer
        timer.resume()
    }

    private func pushSecurity(call: Bool) {
        guard let security else { return }
        let facts = [true, call, ScreenCaptureIndicator.isVisible]
        guard facts != securityFacts else { return }
        securityFacts = facts
        _ = security.handle("security", facts.map { .bool($0) })
    }

    deinit {
        wake?.cancel()
        securityTimer?.cancel()
        if let skinObserver { NotificationCenter.default.removeObserver(skinObserver) }
    }
}

enum ScreenCaptureIndicator {
    static var isVisible: Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        return windows.contains { window in
            (window[kCGWindowOwnerName as String] as? String) == "Window Server" && (window[kCGWindowName as String] as? String) == "StatusIndicator"
        }
    }
}
