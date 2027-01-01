import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramTheme
import PlatformServices

enum StoryViewerLoomMenus {
    static let name = "stories.viewer.menu"

    static func show(_ items: [ContextMenuItem], event: PlatformInputEvent, for anchor: PlatformHost, topWindow: PlatformWindow? = nil) {
        guard !items.isEmpty, !LoomMenuPresenter.isShown else { return }
        LoomMenuHost.present(items, event: event, for: anchor, presentation: darkAppearance.colors, topWindow: topWindow, prepare: prepare)
    }

    static func prepare(_ menu: LoomMenuHost) {
        (menu.options.blocksParentInput, menu.options.announceAccessibility) = (true, announce)
    }

    private static func announce(_ view: LoomView) {
        guard Platform.accessibilityTreeEnabled, Platform.current.accessibility.voiceOverEnabled else { return }
        view.announceLayoutChange(focusingFirst: true)
    }
}
