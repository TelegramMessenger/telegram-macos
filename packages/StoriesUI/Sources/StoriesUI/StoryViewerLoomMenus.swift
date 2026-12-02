import AppKit
import InputDataUI
import InlineStickerLayer
import LocalAnimations
import LoomTelegram
import LoomUI
import TelegramTheme
import TGUIKit

public enum StoryViewerLoomMenus {
    private static let name = "stories.viewer.menu"

    static func make(presentation: AppMenu.Presentation? = nil, betterInside: Bool = false) -> ContextMenu {
        let menu = presentation.map { ContextMenu(presentation: $0, betterInside: betterInside) } ?? ContextMenu(betterInside: betterInside)
        menu.name = name
        return menu
    }

    static func bridge(for presentation: AppMenu.Presentation) -> LoomContextMenuRecords {
        LoomContextMenuRecords(icon: { item in
            (item.itemImage?(presentation.primaryColor(item), item) as? AppMenuAnimatedImage)?.localSticker.rawValue
        }, spans: { LoomContextMenuRecords.spans($0, emoji: InlineStickerItem.loomEmojiId) })
    }

    public static func present(_ menu: ContextMenu, event: NSEvent, for anchor: NSView, media: @escaping LoomNativeControlFactory) -> Bool {
        guard menu.name == name else { return false }
        guard let window = anchor.window, event.window === window,
              let view = viewerLoomView(for: anchor), view.window === window,
              let context = InputDataUIHooks.shared.loomEnvironment(theme.withUpdatedColors(menu.presentation.colors))?.context else {
            menu.onClose()
            return true
        }

        let bridge = bridge(for: menu.presentation)
        guard let records = bridge.records(menu.contextItems) else {
            menu.onClose()
            return true
        }

        var options = LoomMenuOptions(menu, event: event, anchor: anchor)
        options.style = LoomMenuDocument.style(menu.presentation)
        options.blocksParentInput = true
        options.announceAccessibility = { view in
            guard TGUIKitAccessibility.isEnabled, NSWorkspace.shared.isVoiceOverEnabled else { return }
            DispatchQueue.main.async { [weak view] in
                guard let view, view.window?.isVisible == true, let first = view.accessibilityChildren()?.first else { return }
                NSAccessibility.post(element: view, notification: .layoutChanged, userInfo: [.uiElements: [first]])
            }
        }
        var presented = false
        view.withMenu(options) {
            presented = view.showMenu(LoomMenuItem.parse(records), context: context, media: media, hasIcon: { LocalAnimatedSticker(rawValue: $0) != nil }, hover: { bridge.hover($0.reply) }, pick: { bridge.pick($0.reply) }) != nil
        }
        if !presented { menu.onClose() }
        return true
    }

    private static func viewerLoomView(for anchor: NSView) -> LoomView? {
        let nearest = sequence(first: anchor, next: { $0.superview }).lazy.compactMap { $0 as? LoomView }.first { view in
            LoomScreenController.owner(of: view)?.screenId == "stories.viewer"
        }
        if let nearest { return nearest }
        guard let window = anchor.window as? Window else { return nil }
        return activeModalControllers(for: window).lazy.reversed().compactMap { ($0 as? StoryViewerModalController)?.screen.loomView }.first
    }
}
