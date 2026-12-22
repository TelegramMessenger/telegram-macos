import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramTheme
import LoomAppKit
import PlatformServices

struct StoryMenuPlan {
    let rows: Value
    let pick: (String) -> Void
}

public enum StoryViewerLoomMenus {
    static let name = "stories.viewer.menu"

    static func show(_ plan: StoryMenuPlan, event: PlatformInputEvent, for anchor: PlatformHost, topWindow: Window? = nil) {
        let presentation = darkAppearance.colors
        guard let window = anchor.hostWindow, event.hostWindow === window,
              let view = viewerLoomView(for: anchor), view.window === window,
              let context = InputDataUIHooks.shared.loomEnvironment(theme.withUpdatedColors(presentation))?.context else {
            return
        }
        let topPanel = topWindow.flatMap(LoomMenuOptions.topPanel)
        var options = LoomMenuOptions(event: event, topPanel: topPanel, anchor: anchor)
        options.style = LoomMenuDocument.style(presentation)
        options.blocksParentInput = true
        options.announceAccessibility = announce
        let rows = LoomMenuItem.parse(plan.rows).filter { $0.separator || $0.reply.asString != nil }
        view.withMenu(options) {
            _ = view.showMenu(rows, context: context, media: LoomAppMenuHooks.media, hasIcon: LoomAppMenuHooks.hasIcon, pick: { row in
                if let id = row.reply.asString { plan.pick(id) }
            })
        }
    }

    private static func announce(_ view: LoomView) {
        guard Platform.accessibilityTreeEnabled, Platform.current.accessibility.voiceOverEnabled else { return }
        DispatchQueue.main.async { [weak view] in
            guard let view, view.window?.isVisible == true, let first = view.accessibilityChildren()?.first else { return }
            NSAccessibility.post(element: view, notification: .layoutChanged, userInfo: [.uiElements: [first]])
        }
    }

    public static func present(_ menu: LoomMenuHost, event: PlatformInputEvent, for anchor: PlatformHost, media: @escaping LoomNativeControlFactory) -> Bool {
        guard menu.name == name else { return false }
        guard let window = anchor.hostWindow, event.hostWindow === window,
              let view = viewerLoomView(for: anchor), view.window === window,
              let context = InputDataUIHooks.shared.loomEnvironment(theme.withUpdatedColors(menu.presentation))?.context else {
            menu.options.onClose?()
            return true
        }

        let bridge = LoomContextMenuRecords()
        guard let records = bridge.records(menu.items) else {
            menu.options.onClose?()
            return true
        }

        var options = LoomMenuOptions(menu, event: event, anchor: anchor)
        options.style = LoomMenuDocument.style(menu.presentation)
        options.blocksParentInput = true
        options.announceAccessibility = announce
        var presented = false
        view.withMenu(options) {
            presented = view.showMenu(LoomMenuItem.parse(records), context: context, media: media, hasIcon: LoomAppMenuHooks.hasIcon, hover: { bridge.hover($0.reply) }, pick: { bridge.pick($0.reply) }) != nil
        }
        if !presented { menu.options.onClose?() }
        return true
    }

    private static func viewerLoomView(for anchor: PlatformHost) -> LoomView? {
        let nearest = sequence(first: anchor, next: { $0.parentHost }).lazy.compactMap { $0 as? LoomView }.first { view in
            LoomScreenController.owner(of: view)?.screenId == "stories.viewer"
        }
        if let nearest { return nearest }
        guard let window = anchor.hostWindow as? Window else { return nil }
        return LoomModals.controllers(in: window).reversed().compactMap { ($0 as? LoomScreenModal)?.screen }
            .first { $0.screenId == "stories.viewer" }?.loomView
    }
}
