import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI

enum ChatScreenLoom {
    static var screenOverride: Bool?

    static var isEnabled: Bool {
        if let screenOverride {
            return screenOverride
        }
        return true
    }
}

final class ChatScreenLoomHost {
    struct Geometry: Equatable {
        var screen: NSRect
        var wallpaper: NSRect

        var root: NSRect {
            screen.union(wallpaper)
        }
    }

    let view = ChatScreenLoomRootView()
    let screen: LoomEmbeddedScreen
    let chrome: ChatScreenChromeHost?
    private let slots: ChatScreenSlots
    private let images: ChatScreenWallpaperImages
    private var geometry: Geometry
    private var wallpaper: ChatScreenWallpaper
    var onSlotChange: (() -> Void)?
    private var mode: TableBackgroundMode?
    private var pushed: (layout: Value, wallpaper: Value)?

    init?(context: any AccountContextProtocol, frame: NSRect, chatTheme: TelegramPresentationTheme) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let screenRect = NSRect(origin: .zero, size: frame.size)
        let chrome = ChatScreenChromeHost(context: context, environment: environment, frame: screenRect, chatTheme: chatTheme)
        let slots = ChatScreenSlots(chrome: chrome?.view)
        let geometry = Geometry(screen: screenRect, wallpaper: screenRect)
        let wallpaper = ChatScreenWallpaper.make(.plain, background: presentation.colors.background, isDark: presentation.colors.isDark, pattern: { _ in "" })
        let root = geometry.root
        let layout = ChatScreenLoomHost.layoutValue(geometry)
        let wallpaperValue = wallpaper.value(geometry.wallpaper.offsetBy(dx: -root.minX, dy: -root.minY))
        let resolved = slots.byMedia
        let images = ChatScreenWallpaperImages()
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.screen", bundle: .module), environment: environment, account: nil, frame: NSRect(origin: .zero, size: root.size), state: ["s": layout, "bg": wallpaperValue], images: images, media: { element, _ in
            resolved[element.style.image].map { $0 as LoomNativeControl }
        }) else { return nil }
        self.screen = screen
        self.images = images
        self.slots = slots
        self.geometry = geometry
        self.wallpaper = wallpaper
        self.pushed = (layout, wallpaperValue)
        self.chrome = chrome
        view.frame = root
        screen.view.frame = view.bounds
        view.addSubview(screen.view)
        view.loomView = screen.view
        ensureSlots()
        var runtime = ObjectIdentifier(screen.view.runtime)
        screen.view.onUpdate = { [weak self] _ in
            guard let self else { return }
            let current = ObjectIdentifier(self.screen.view.runtime)
            if runtime != current {
                runtime = current
                self.ensureSlots()
                self.onSlotChange?()
            }
        }
    }

    var headerSlot: View? {
        slots.view(.header) as? View
    }

    func add(_ view: NSView, to slot: ChatScreenSlot, positioned place: NSWindow.OrderingMode = .above, relativeTo other: NSView? = nil) {
        guard let container = slots.view(slot) else { return }
        if let other, other.superview === container {
            container.addSubview(view, positioned: place, relativeTo: other)
        } else {
            container.addSubview(view)
        }
    }

    static func layoutValue(_ geometry: Geometry) -> Value {
        let root = geometry.root
        return .record(LoomRecord([
            "w": .double(Double(root.width)),
            "h": .double(Double(root.height)),
            "x": .double(Double(geometry.screen.minX - root.minX)),
            "y": .double(Double(geometry.screen.minY - root.minY)),
            "sw": .double(Double(geometry.screen.width)),
            "sh": .double(Double(geometry.screen.height)),
        ]))
    }

    func update(screen screenRect: NSRect, wallpaper wallpaperRect: NSRect, transition: ContainedViewLayoutTransition = .immediate) {
        let next = Geometry(screen: screenRect, wallpaper: wallpaperRect)
        guard next != geometry else { return }
        let previous = geometry
        geometry = next
        apply()
        if case let .animated(duration, curve) = transition {
            slideFrom(previous, duration: duration, curve: curve)
        }
    }

    private func slideFrom(_ previous: Geometry, duration: Double, curve: ContainedViewLayoutTransitionCurve) {
        let rootShift = previous.root.minY - geometry.root.minY
        ChatLoomHistoryListHost.slide(view, by: rootShift, duration: duration, curve: curve)
        let slotShift = (previous.screen.minY - previous.root.minY) - (geometry.screen.minY - geometry.root.minY)
        for slotView in slots.views {
            ChatLoomHistoryListHost.slide(slotView, by: slotShift, duration: duration, curve: curve)
        }
    }

    func updateWallpaper(_ mode: TableBackgroundMode) {
        self.mode = mode
        refreshWallpaper()
    }

    func updateTheme(_ chatTheme: TelegramPresentationTheme) {
        refreshWallpaper()
        chrome?.update(chatTheme: chatTheme)
    }

    private func refreshWallpaper() {
        let next = ChatScreenWallpaper.make(mode ?? .plain, background: presentation.colors.background, isDark: presentation.colors.isDark, pattern: { [images] image in
            images.name(for: image)
        })
        guard next != wallpaper else { return }
        wallpaper = next
        apply()
    }

    private func apply() {
        let root = geometry.root
        let layout = ChatScreenLoomHost.layoutValue(geometry)
        let wallpaperValue = wallpaper.value(geometry.wallpaper.offsetBy(dx: -root.minX, dy: -root.minY))
        if view.frame != root {
            view.frame = root
        }
        if screen.view.frame != view.bounds {
            screen.view.frame = view.bounds
        }
        if pushed?.layout != layout || pushed?.wallpaper != wallpaperValue {
            pushed = (layout, wallpaperValue)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            _ = screen.handle("update", [layout, wallpaperValue])
            screen.view.updateNow()
            CATransaction.commit()
        }
        ensureSlots()
    }

    private func ensureSlots() {
        slots.ensure(in: screen.view, rect: geometry.screen.offsetBy(dx: -geometry.root.minX, dy: -geometry.root.minY))
    }

    var accessibleSubviews: [NSView] {
        slots.accessibleSubviews(chrome: chrome?.screen.view)
    }
}
