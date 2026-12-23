import Foundation
import PlatformServices
import ChatHeaderPanels
import TelegramContext
import TelegramTheme
import InputDataUI
import Localization
import LoomCore
import Colors
import LoomUI

final class ChatScreenLoomHost {
    struct Geometry: Equatable {
        var screen: NSRect
        var wallpaper: NSRect
    }

    private let embedded: LoomEmbeddedScreen?
    let view: LoomView
    let chrome: ChatScreenChromeHost?
    let slots: ChatScreenSlots
    private let images: ChatScreenWallpaperImages
    private let environment: LoomUIEnvironment
    private var geometry: Geometry
    private var wallpaper: ChatScreenWallpaper
    private var mode: TableBackgroundMode?
    private var average: String?
    private var chatTheme: TelegramPresentationTheme
    private var skinObserver: NSObjectProtocol?

    init?(context: any AccountContextProtocol, frame: NSRect, chatTheme: TelegramPresentationTheme, page: LoomScreenController?) {
        let environment = (context as? LoomUIContextProviding)?.loomUI ?? InputDataUIHooks.shared.loomEnvironment(chatTheme) ?? LoomUIEnvironment {
            LoomUIContext(theme: chatTheme.colors.isDark ? .dark : .light, localize: _NSLocalizedString)
        }
        let screenRect = NSRect(origin: .zero, size: frame.size)
        let chrome = ChatScreenChromeHost(account: context as AnyObject, environment: environment, frame: screenRect, chatTheme: chatTheme)
        let slots = ChatScreenSlots(chrome: chrome?.view)
        let geometry = Geometry(screen: screenRect, wallpaper: screenRect)
        let wallpaper = ChatScreenWallpaper.make(.plain, background: chatTheme.colors.background, isDark: chatTheme.colors.isDark, pattern: { _ in "" })
        let layout = Self.layoutValue(geometry), wallpaperValue = Self.wallpaperValue(wallpaper, geometry, average: chatTheme.colors.chatBackground.loomSRGBHex)
        let images = ChatScreenWallpaperImages()
        let media: LoomNativeControlFactory = { element, _ in slots.control(named: element.style.image) }
        if let page, let view = page.loomView {
            embedded = nil
            self.view = view
            page.images = images
            page.media = media
            _ = view.handle("update", [layout, wallpaperValue])
            view.updateNow()
        } else {
            embedded = LoomEmbeddedScreen(.bundled(id: "chat.screen", bundle: .module), environment: environment, account: nil, frame: frame, state: ["s": layout, "bg": wallpaperValue], images: images, media: media)
            guard let embedded else { return nil }
            view = embedded.view
        }
        self.images = images
        self.environment = environment
        self.slots = slots
        self.geometry = geometry
        self.chatTheme = chatTheme
        self.wallpaper = wallpaper
        average = chatTheme.colors.chatBackground.loomSRGBHex
        self.chrome = chrome
        ensureSlots()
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

    var headerPopupPlacement: ChatHeaderPopupPlacement {
        ChatHeaderPopupPlacement(viewport: { [weak self] in
            self?.slots.viewportFrame ?? .zero
        }, mount: { [weak self] popup in
            guard let self else { return }
            self.slots.mountHeader(popup, frame: popup.view.frame)
        })
    }

    static func layoutValue(_ geometry: Geometry) -> Value {
        ["w": .double(geometry.screen.width), "h": .double(geometry.screen.height)]
    }

    private static func wallpaperValue(_ wallpaper: ChatScreenWallpaper, _ geometry: Geometry, average: String?) -> Value {
        guard case let .record(record) = wallpaper.value(geometry.wallpaper.offsetBy(dx: -geometry.screen.minX, dy: -geometry.screen.minY)) else { return .null }
        return .record(record.merging(["average": average.map(Value.string) ?? .null]))
    }

    func update(screen screenRect: NSRect, wallpaper wallpaperRect: NSRect, transition: ContainedViewLayoutTransition = .immediate) {
        let next = Geometry(screen: screenRect, wallpaper: wallpaperRect)
        guard next != geometry else { return }
        geometry = next
        apply(transition)
    }

    private static func motion(_ transition: ContainedViewLayoutTransition) -> [Value] {
        guard case let .animated(duration, curve) = transition else { return [.double(0), .string("easeOut")] }
        return [.double(duration), .string(curve.loomMotionCurve)]
    }

    func updateWallpaper(_ mode: TableBackgroundMode) {
        self.mode = mode
        refreshWallpaper()
    }

    func updateTheme(_ chatTheme: TelegramPresentationTheme) {
        self.chatTheme = chatTheme
        refreshWallpaper()
        chrome?.screen.presentationOverride = chatTheme
    }

    private func refreshWallpaper() {
        let next = ChatScreenWallpaper.make(wallpaperMode, background: chatTheme.colors.background, isDark: chatTheme.colors.isDark, pattern: { [images] image in
            images.name(for: image)
        })
        guard next != wallpaper else { return }
        wallpaper = next
        switch wallpaperMode {
        case .plain: average = chatTheme.colors.chatBackground.loomSRGBHex
        case let .background(image, _, colors, _) where colors?.isEmpty != false: average = averageColor(of: image).loomSRGBHex
        default: average = nil
        }
        apply()
    }

    private func apply(_ transition: ContainedViewLayoutTransition = .immediate) {
        Platform.current.compositor.batch(animated: false) {
            _ = view.handle("update", [Self.layoutValue(geometry), Self.wallpaperValue(wallpaper, geometry, average: average)] + Self.motion(transition))
        }
        ensureSlots()
    }

    private func ensureSlots() {
        slots.ensure(in: view, rect: NSRect(origin: .zero, size: geometry.screen.size))
        layoutSecurity()
    }

    private(set) var security: LoomEmbeddedScreen?
    private var securityTimer: DispatchSourceTimer?
    private var securityFacts: [Bool] = []

    func watchSecurity(serviceChat: Bool, activeCall: @escaping () -> Bool, back: @escaping () -> Void,
                       confirm: @escaping (_ title: String, _ text: String, _ button: String, _ confirmed: @escaping () -> Void) -> Void) {
        guard serviceChat, security == nil else { return }
        let frame = NSRect(origin: .zero, size: slots.viewportSize)
        guard let security = LoomEmbeddedScreen(.bundled(id: "chat.security", bundle: .module), environment: environment, account: nil, frame: frame) else { return }
        self.security = security
        security.view.isHidden = true
        security.onEvent = { [weak security, weak view = security.view] name, args in
            switch name {
            case "visible":
                view?.isHidden = args.first?.isTruthy != true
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
        slots.mount(.init(security.view), slot: .overlay)
        layoutSecurity(force: true)
        pushSecurity(call: activeCall())
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            self?.pushSecurity(call: activeCall())
        }
        securityTimer = timer
        timer.resume()
    }

    private func layoutSecurity(force: Bool = false) {
        guard let security else { return }
        let size = slots.viewportSize
        let frame = slots.viewportFrame
        if force || security.view.frame != frame {
            security.view.frame = frame
            _ = security.handle("layout", [.double(Double(size.width)), .double(Double(size.height))])
        }
    }

    private func pushSecurity(call: Bool) {
        guard let security else { return }
        let facts = [true, call, ScreenCaptureIndicator.isVisible]
        guard facts != securityFacts else { return }
        securityFacts = facts
        _ = security.handle("security", facts.map { .bool($0) })
    }

    deinit {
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
