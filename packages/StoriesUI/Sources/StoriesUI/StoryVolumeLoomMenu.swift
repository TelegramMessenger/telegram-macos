import AppKit
import InputDataUI
import Localization
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

public enum StoryVolumeLoomMenu {
    private struct Adjustment {
        let volume: Float
        let change: (Float) -> Void
    }

    private static let name = "volume"
    private static let scope = "stories.viewer-volume"
    private static var active: LoomMenuPresenter?

    static func make(volume: Float, change: @escaping (Float) -> Void) -> ContextMenu {
        let menu = ContextMenu()
        menu.name = name
        let item = ContextMenuItem("")
        item.contextObject = Adjustment(volume: volume, change: change)
        menu.addItem(item)
        return menu
    }

    public static func present(_ menu: ContextMenu, event: NSEvent, for anchor: NSView, media: @escaping LoomNativeControlFactory) -> Bool {
        guard menu.name == name, let adjustment = menu.contextItems.first?.contextObject as? Adjustment else { return false }
        guard let window = anchor.window, event.window === window, !contextMenuOnScreen(),
              let document = try? LoomScreenSource.bundled(id: scope, bundle: .module).bundledDocument(),
              let environment = InputDataUIHooks.shared.loomEnvironment(theme.withUpdatedColors(menu.presentation.colors)) else {
            menu.onClose()
            return true
        }

        var context = environment.context
        context.theme.colors["storyVolumeTrack"] = menu.presentation.borderColor.darker(amount: 0.4).cgColor
        context.theme.colors["storyVolumeThumb"] = menu.presentation.textColor.cgColor
        let presenter = LoomMenuPresenter(entries: [LoomMenuEntry(title: "", enabled: false)], style: LoomMenuDocument.style(menu.presentation)) { _ in
            makeContent(document, context: context, value: adjustment.volume, media: media, change: adjustment.change)
        }
        presenter.name = name
        presenter.blocksParentInput = true
        presenter.onShow = { [weak anchor] in
            menu.isShown = true
            menu.onShow(menu)
            (anchor as? Control)?.isSelected = true
        }
        presenter.onClose = { [weak anchor, weak presenter] in
            menu.isShown = false
            (anchor as? Control)?.isSelected = false
            if active === presenter { active = nil }
            menu.onClose()
        }
        presenter.announceAccessibility = { view in
            guard TGUIKitAccessibility.isEnabled, NSWorkspace.shared.isVoiceOverEnabled else { return }
            DispatchQueue.main.async { [weak view] in
                guard let view, view.window?.isVisible == true, let slider = view.accessibilityChildren()?.first else { return }
                NSAccessibility.post(element: view, notification: .layoutChanged, userInfo: [.uiElements: [slider]])
            }
        }
        NSCursor.arrow.set()
        active = presenter
        presenter.show(event: event, from: anchor)
        if presenter.windows.isEmpty {
            presenter.close()
        }
        return true
    }

    static func makeContent(_ document: Document, context: LoomUIContext, value: Float, media: LoomNativeControlFactory? = nil, change: @escaping (Float) -> Void) -> LoomView {
        let slider = StoryVolumeSlider(value: CGFloat(value), change: change)
        let view = LoomView(document: document, context: context, initialState: ["volume": .double(Double(value))], media: { element, changed in
            element.style.image == "storyVolume:input" ? slider : media?(element, changed)
        }, trust: .app)
        slider.showValue = { [weak view] value in
            view?.runtime.set("volume", .double(Double(value)))
        }
        return view
    }
}

private final class StoryVolumeSlider: NSView, LoomNativeControl {
    private var value: CGFloat
    private let change: (Float) -> Void
    var showValue: ((CGFloat) -> Void)?
    var view: NSView { self }

    init(value: CGFloat, change: @escaping (Float) -> Void) {
        self.value = value
        self.change = change
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        adjust(at: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseDragged(with event: NSEvent) {
        adjust(at: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseUp(with event: NSEvent) {
        change(Float(value))
    }

    private func adjust(at x: CGFloat) {
        let position = (x - 7) / 139
        let next: CGFloat
        switch position {
        case ...0.08: next = 0
        case let midpoint where midpoint > 0.42 && midpoint < 0.58: next = 0.5
        case 0.92...: next = 1
        default: next = position
        }
        guard next != value else { return }
        setVolume(next)
    }

    private func setVolume(_ next: CGFloat) {
        value = min(1, max(0, next))
        change(Float(value))
        showValue?(value)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { L.voiceOver.commonVolume }
    override func accessibilityValue() -> Any? { "\(Int((value * 100).rounded()))%" }

    override func accessibilityPerformIncrement() -> Bool {
        setVolume(value + 0.05)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        setVolume(value - 0.05)
        return true
    }
}
