import HostedRows
import InputDataUI
import InputTextView
import Foundation
import LoomApp
import LoomUI
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import PlatformServices; import FoundationUtils

final class ChatHistoryContentFallbackMount: HostedRowPreviewMount {
    private let screen: LoomEmbeddedScreen
    private let labels: [String: ChatPreviewLabel]
    private let hover = ChatTextLinkHover()
    private let menu = MetaDisposable()
    private var menuRevision = 0
    private var published = Value.null
    private var copies = false

    private(set) var item: ChatHistoryContentFallbackItem
    var view: any LoomPageView { screen.platformView }

    init?(item: ChatHistoryContentFallbackItem, frame: CGRect) {
        let appearance: LoomTheme = item.presentation.colors.isDark ? .dark : .light
        let context = item.chatInteraction.interactionContext
        let environment = (context as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment {
            LoomUIContext(theme: appearance, localize: { $0 })
        }
        let registry = LoomHostText(limit: 8, keepsTextForRegistration: true)
        let labels = ["body": ChatPreviewLabel(kind: "body", registry: registry), "update": ChatPreviewLabel(kind: "update", registry: registry)]
        let libraries = LoomLibraries()
        libraries.linkValue = { target in labels.values.lazy.compactMap { $0.links[target]?.value }.first }
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.history.content-fallback", bundle: .module), environment: environment,
                                              account: context as AnyObject, frame: frame, libraries: libraries, automaticallyUpdatesAppearance: false,
                                              prefetchImages: false, rendersInitially: false, hostTextRegistry: registry) else { return nil }
        self.screen = screen
        self.item = item
        self.labels = labels
        screen.onEvent = { [weak self] action, values in self?.perform(action, values) }
        view.autoresizingMask = []
        view.layer?.masksToBounds = true
        view.onHostPointerMove = { [weak self] in self?.moveHover(to: $0) }
        view.preservesPointerFocus = { [weak self] point in
            guard let self, copies else { return true }
            return !self.item.bodyFrame.contains(point) && !self.item.updateFrame.contains(point)
        }
        update()
    }

    deinit { menu.dispose() }

    func bind(_ next: HostedRowItem, in frame: CGRect, animated: Bool) -> Bool {
        guard let next = next as? ChatHistoryContentFallbackItem, next === item || next.supportsPreview else { return false }
        if item !== next {
            item = next
            menuRevision += 1
            menu.set(nil)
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
        let selecting = item.isSelectable && item.chatInteraction.presentation.selectionState != nil
        copies = !selecting && !item.renderedMessage.isCopyProtected(cachedData: item.chatInteraction.presentation.cachedData)
        let size = view.bounds.size, palette = view.theme.identity
        let next: Value = .record([
            "width": .double(size.width), "height": .double(size.height), "content": ChatScreenLoomLayout.rectValue(item.contentFrame),
            "fill": item.isBubbled ? .string(item.bubbleColor.loomSRGBHex) : .null,
            "body": labels["body"]?.value(item.textLayout.label, frame: item.bodyFrame, palette: palette) ?? .null,
            "update": labels["update"]?.value(item.updateLayout?.label, frame: item.updateFrame, palette: palette) ?? .null,
            "spoken": .string(item.accessibilitySpokenLabel ?? ""), "selected": .bool(item.accessibilityIsSelected),
            "selecting": .bool(selecting), "copies": .bool(copies)
        ])
        guard published != next else { return }
        published = next
        hover.cancel()
        view.publish("fallbackRow", next)
        view.updateNow()
    }

    private func moveHover(to point: CGPoint?) {
        guard let target = point.flatMap({ view.linkTarget(at: $0) }), let label = labels.values.first(where: { $0.links[target] != nil }) else {
            return hover.cancel()
        }
        label.hover(target, with: hover, over: view)
    }

    private func perform(_ action: String, _ values: [Value]) {
        switch action {
        case "menu": showMenu()
        case "select": _ = item.accessibilityPerformPress()
        case "updateApp": openAppUpdate(item.chatInteraction.interactionContext)
        case "link":
            guard let name = values.first?.asString, let target = values.last?.asString else { return }
            labels[name]?.open(target, in: view, id: "fallback-" + name)
        default: break
        }
    }

    private func showMenu() {
        guard let event = view.menuInput, let window = view.window else { return }
        let item = self.item
        menuRevision += 1
        let revision = menuRevision
        let entries = item.menuItems(in: view.convert(event.locationInWindow, from: nil)) |> take(1)
        let source = ChatLoomDrawnRowNative.rowMenuSources(entries, addition: item.menuAdditionView, side: item.menuSideView)
        menu.set(source.start(next: { [weak self, weak item, weak window] items, top, side in
            guard let self, let item, let window, self.item === item, self.view.window === window, self.menuRevision == revision else { return }
            self.view.showMenu(items, event: event, appearance: item.menuPresentation, topWindow: top, sideWindow: side)
        }))
    }
}

extension ChatHistoryContentFallbackItem: HostedRowPreviewItem {
    fileprivate var supportsPreview: Bool {
        !messages.contains { message in
            message.attributes.contains { $0 is RichTextMessageAttribute } || message.media.contains { media in
                guard let webpage = media as? TelegramMediaWebpage, case let .Loaded(loaded) = webpage.content else { return false }
                return loaded.instantPage != nil
            }
        }
    }

    func mountPreview(in frame: CGRect) -> (any HostedRowPreviewMount)? {
        guard supportsPreview else { return nil }
        return ChatHistoryContentFallbackMount(item: self, frame: frame)
    }
}
