import HostedRows
import InputDataUI
import Foundation
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import PlatformServices; import FoundationUtils

final class ChatUnsupportedPreviewMount: HostedRowPreviewMount {
    private static let icons = LoomChainedImageSource(.matching { $0 == "unsupportedWarning.silhouette" || $0 == "unsupportedWarning.foreground" }, fallback: nil) { name, _, _, _, update in
        update(TelegramThemeHooks.shared.image(name == "unsupportedWarning.silhouette" ? .iconUnsupportedBackground : .iconUnsupportedForeground).cgImage, false)
        return nil
    }

    private let screen: LoomEmbeddedScreen
    private var item: ChatCompactUnsupportedItem
    private let menuRequest = MetaDisposable()
    private var menuRevision = 0
    private var published = Value.null

    var view: LoomView { screen.view }

    init?(item: ChatCompactUnsupportedItem, frame: CGRect) {
        let appearance: LoomTheme = item.presentation.colors.isDark ? .dark : .light
        let environment = (item.chatInteraction.interactionContext as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment {
            LoomUIContext(theme: appearance, localize: { $0 })
        }
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.history.unsupported-warning", bundle: .module), environment: environment, account: nil,
                                              frame: frame, images: Self.icons, automaticallyUpdatesAppearance: false, prefetchImages: false,
                                              rendersInitially: false) else { return nil }
        self.screen = screen
        self.item = item
        screen.onEvent = { [weak self] action, _ in self?.onEvent(action) }
        view.autoresizingMask = []
        view.layer?.masksToBounds = true
        update()
    }

    deinit { menuRequest.dispose() }

    func bind(_ next: HostedRowItem, in frame: CGRect, animated: Bool) -> Bool {
        guard let next = next as? ChatCompactUnsupportedItem else { return false }
        if item !== next {
            item = next
            menuRevision += 1
            menuRequest.set(nil)
        }
        place(in: frame)
        return true
    }

    func place(in frame: CGRect) {
        view.frame = frame
        update()
    }

    func updateBackground(animated: Bool, rotated: Bool) { update() }

    private func update() {
        screen.presentationOverride = item.presentation
        let row = view.bounds.size
        let next: Value = .record([
            "width": .double(row.width), "height": .double(row.height), "selected": .bool(item.accessibilityIsSelected),
            "selecting": .bool(item.isSelectable && item.chatInteraction.presentation.selectionState != nil),
            "left": .double(item.warningLeftInset), "right": .double(ChatCompactRowGeometry.rightInset),
            "top": .double(ChatCompactUnsupportedItem.verticalInset), "incoming": .bool(item.isIncoming), "bubbled": .bool(item.isBubbled),
            "title": .string(item.layout.title), "subtitle": .string(item.layout.subtitle), "update": .string(item.layout.action),
            "card": item.warningCard
        ])
        guard published != next else { return }
        published = next
        view.publish("warning", next)
        view.updateNow()
    }

    private func onEvent(_ action: String) {
        switch action {
        case "update": item.updateApp()
        case "select": _ = item.accessibilityPerformPress()
        case "menu": showMenu()
        default: break
        }
    }

    private func showMenu() {
        guard let event = view.menuEvent, let window = view.window else { return }
        let item = self.item
        menuRevision += 1
        let revision = menuRevision
        let entries = item.menuItems(in: view.convert(event.locationInWindow, from: nil)) |> deliverOnMainQueue |> take(1)
        menuRequest.set(entries.start(next: { [weak self, weak item, weak window] items in
            guard let self, let item, let window, self.item === item, self.view.window === window, self.menuRevision == revision else { return }
            self.view.showMenu(items, event: event, appearance: item.menuPresentation)
        }))
    }
}
