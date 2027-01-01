import Foundation
import PlatformServices
import ChatHeaderPanels
import ChatInputPanel
import TelegramContext
import TelegramMedia
import TelegramTheme
import InputDataUI
import Localization
import LoomApp
import Colors
import LoomUI

final class ChatScreenLoomHost {
    private let embedded: LoomEmbeddedScreen?
    let view: any LoomPageView
    let slots = ChatScreenSlots()
    var onEvent: ((String, [Value]) -> Void)?
    private(set) lazy var layout = ChatScreenLoomLayout(view: view)
    private weak var page: LoomScreenController?
    private let wallpapers = ChatScreenWallpaperImages()
    let images: LoomMediaImages
    private let headerSources: ChatHeaderSceneSources?
    let pins: ChatHistoryPinSources?
    private let composerSources: ChatComposerSceneSources?
    var partClaims: ((CGPoint) -> Bool)?
    let avatars: any LoomPeerAvatarSource
    private var wake: PlatformObservation?
    private let environment: LoomUIEnvironment
    private var wallpaper: LoomRecord
    private var mode: TableBackgroundMode?
    private var average: String?
    private var chatTheme: TelegramPresentationTheme
    private var skinObserver: NSObjectProtocol?

    init?(context: any AccountContextProtocol, frame: NSRect, chatTheme: TelegramPresentationTheme, page: LoomScreenController?, profile: Bool = false) {
        environment = (context as? LoomUIContextProviding)?.loomUI ?? InputDataUIHooks.loomEnvironment(chatTheme) ?? LoomUIEnvironment {
            LoomUIContext(theme: chatTheme.colors.isDark ? .dark : .light, localize: _NSLocalizedString)
        }
        wallpaper = ChatScreenWallpaper.make(.plain, background: chatTheme.colors.background, isDark: chatTheme.colors.isDark, pattern: { _ in "" })
        avatars = LoomPeerAvatars.make(account: context.account, fallback: ChatTopicImages(account: context.account, fallback: wallpapers), placeholderFont: { _ in .avatar(13) })
        images = LoomMediaImages(fallback: avatars)
        let fallback = (context as? LoomUIContextProviding)?.loomMedia
        composerSources = profile ? nil : ChatComposerSceneSources(scene: images)
        pins = profile ? nil : ChatHistoryPinSources(fallback: (context as? LoomUIContextProviding)?.loomImages)
        headerSources = composerSources.map { [pins] in ChatHeaderSceneSources(scene: $0, fallback: pins) }
        let source: LoomImageSource = headerSources ?? images
        let media: LoomNativeControlFactory = { [slots, headerSources, composerSources] element, changed in
            slots.control(named: element.style.image) ?? headerSources?.media(element) ?? composerSources?.media(element) ?? fallback?(element, changed)
        }
        let layers: LoomHostedLayerFactory = { [pins, headerSources] in pins?.pins?.photos.layer($0.style.image) ?? headerSources?.layer($0) }
        if let page {
            embedded = nil
            guard let pageView = page.platformView else { return nil }
            view = pageView
            page.images = source
            page.media = media
            page.layers = layers
        } else {
            embedded = LoomEmbeddedScreen(.bundled(id: "chat.screen", bundle: .module), environment: environment, account: context, frame: frame, images: source, media: media, layers: layers)
            guard let embedded else { return nil }
            view = embedded.platformView
        }
        self.page = page
        self.chatTheme = chatTheme
        average = chatTheme.colors.chatBackground.loomSRGBHex
        let forward = page?.onEvent
        let receive: (String, [Value]) -> Void = { [weak self] in if self?.receive($0, $1) != true { forward?($0, $1) } }
        if let page { page.onEvent = receive } else { embedded?.onEvent = receive }
        if !profile {
            attachChrome()
            view.dispatch("open", [.double(frame.width), .double(frame.height), wallpaperValue])
        }
        slots.ensure(in: view)
        guard !profile else { return }
        skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { [weak self] _ in
            self?.refreshWallpaper()
        }
    }

    private var wallpaperMode: TableBackgroundMode { chatTheme.skinBackground(mode ?? .plain) }

    var header: ChatHeaderScene {
        guard let headerSources else { preconditionFailure("Profile history has no header") }
        return ChatHeaderScene(view: view, sources: headerSources, viewport: { [weak self] in
            self?.slots.viewportFrame ?? .zero
        }, popup: { [weak self] in
            if $1 { self?.slots.mount($0, slot: .header) } else { self?.slots.unmount($0, animated: false) }
        }, plugin: { [weak self] plugin in
            self?.slots.show(plugin, slot: .header, as: .plugin)
        })
    }

    var composer: ChatComposerScene {
        guard let composerSources else { preconditionFailure("Profile history has no composer") }
        return ChatComposerScene(view: view, sources: composerSources, viewport: { [weak self] in self?.slots.viewportFrame ?? .zero })
    }

    private var wallpaperValue: Value { .record(wallpaper.merging(["average": average.map(Value.string) ?? .null])) }

    private static let identifier = "chat.screen"

    func claims(_ point: CGPoint) -> Bool {
        (view.pageTakesClick(at: point) || partClaims?(point) == true) && !slots.covers(point)
    }

    private func attachChrome() {
        view.slotName = Self.identifier
        view.pointerTrackingRects = []
        view.claimsHitBeforeSubviews = { [weak self] in self?.claims($0) == true }
        if let view = view as? LoomView { Hosts.current.stage(view) { [weak view] image, native in
            guard let view, image == "frames:app.improving_video:loop:tint", let frame = view.pageRect(id: "video") else { return nil }
            return native.convert(NSPoint(x: frame.midX, y: frame.midY), from: view)
        } }
        wake = Platform.current.workspace.observe(.didWake) { [weak self] in self?.send("wake") }
    }

    private func receive(_ name: String, _ args: [Value]) -> Bool {
        if name == "tap" || name == "anchor" || name == "sidebarToggled" || name.hasPrefix("monoforum") {
            onEvent?(name, args)
        } else if name == "pointerRegions", args.count == 2 {
            track(hover: args[0].asList ?? [], press: args[1].asList ?? [])
        } else {
            return pins?.pins?.perform(name, args) == true || headerSources?.perform(name, args) == true || composerSources?.perform(name, args) == true || layout?.receive(name, args) == true
        }
        return true
    }

    private func track(hover: [Value], press: [Value]) {
        view.pointerTrackingRects = hover.compactMap(ChatScreenLoomLayout.rect)
        guard let view = view as? LoomView else { return }
        Hosts.current.pressRegions(press.compactMap { value in
            guard let fields = value.asList, let scale = fields.last?.asFiniteDouble, let rect = ChatScreenLoomLayout.rect(.list(Array(fields.dropLast()))) else { return nil }
            return LoomHostedSubviewPressRegion(rect: rect, scale: scale)
        }, in: view)
    }

    func send(_ name: String, _ arguments: Value...) {
        Platform.current.compositor.batch(animated: false) { view.dispatch(name, arguments); view.updateNow() }
    }

    func update(_ name: String, _ arguments: Value...) {
        view.dispatch(name, arguments)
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
        view.dispatch("wallpaper", [wallpaperValue])
    }

    private(set) var security: LoomEmbeddedScreen?
    private var securityTimer: DispatchSourceTimer?
    private var securityFacts: [Bool] = []

    func watchSecurity(serviceChat: Bool, activeCall: @escaping () -> Bool, back: @escaping () -> Void,
                       confirm: @escaping (_ title: String, _ text: String, _ button: String, _ confirmed: @escaping () -> Void) -> Void) {
        guard serviceChat, security == nil else { return }
        guard let security = LoomEmbeddedScreen(.bundled(id: "chat.security", bundle: .module), environment: environment, account: nil, frame: slots.viewportFrame) else { return }
        self.security = security
        security.platformView.isHidden = true
        let cover = LoomViewSlot(security.platformView)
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
        let facts = [true, call, Platform.current.screens.showsCaptureIndicator]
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
