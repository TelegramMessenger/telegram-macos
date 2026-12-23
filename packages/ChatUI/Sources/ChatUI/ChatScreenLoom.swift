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
    private let embedded: LoomEmbeddedScreen?
    let view: LoomView
    let chrome: ChatScreenChromeHost?
    let slots: ChatScreenSlots
    private let images: ChatScreenWallpaperImages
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
        let screenRect = NSRect(origin: .zero, size: frame.size)
        let chrome = ChatScreenChromeHost(account: context as AnyObject, environment: environment, frame: screenRect, chatTheme: chatTheme)
        let slots = ChatScreenSlots(chrome: chrome?.view)
        let wallpaper = ChatScreenWallpaper.make(.plain, background: chatTheme.colors.background, isDark: chatTheme.colors.isDark, pattern: { _ in "" })
        let images = ChatScreenWallpaperImages()
        let media: LoomNativeControlFactory = { element, _ in slots.control(named: element.style.image) }
        if let page, let view = page.loomView {
            embedded = nil
            self.view = view
            page.images = images
            page.media = media
        } else {
            embedded = LoomEmbeddedScreen(.bundled(id: "chat.screen", bundle: .module), environment: environment, account: nil, frame: frame, images: images, media: media)
            guard let embedded else { return nil }
            view = embedded.view
        }
        self.images = images
        self.environment = environment
        self.slots = slots
        self.chatTheme = chatTheme
        self.wallpaper = wallpaper
        average = chatTheme.colors.chatBackground.loomSRGBHex
        self.chrome = chrome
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

    var headerPopupPlacement: ChatHeaderPopupPlacement {
        ChatHeaderPopupPlacement(viewport: { [weak self] in
            self?.slots.viewportFrame ?? .zero
        }, mount: { [weak self] popup in
            guard let self else { return }
            self.slots.mount(popup, slot: .header)
        })
    }

    private var wallpaperValue: Value {
        guard case let .record(record) = wallpaper.value() else { return .null }
        return .record(record.merging(["average": average.map(Value.string) ?? .null]))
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
        let cover = LoomViewSlot(security.view)
        cover.onUpdate = { [weak security] element in
            _ = security?.handle("layout", [.double(element.frame.width), .double(element.frame.height)])
        }
        slots.mount(cover, slot: .overlay, placement: .fill)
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
