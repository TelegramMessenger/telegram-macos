import InlineStickerLayer
import ChatDrawnRows
import HostedRows
import ChatMessageContent
import InputDataUI
import Foundation; import InputTextView
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import PlatformServices; import FoundationUtils

final class ChatLoomHistoryServiceMount: HostedRowPreviewMount {
    private static let icons = LoomChainedImageSource(.matching { $0 == "unsupportedWarning.silhouette" || $0 == "unsupportedWarning.foreground" }, fallback: nil) { name, _, _, _, update in
        update(TelegramThemeHooks.shared.image(name == "unsupportedWarning.silhouette" ? .iconUnsupportedBackground : .iconUnsupportedForeground).cgImage, false)
        return nil
    }

    func bind(_ next: HostedRowItem, in frame: CGRect, animated: Bool) -> Bool {
        guard let next = next as? ChatCompactUnsupportedItem else { return false }
        view.frame = frame
        update(item: next)
        return true
    }

    func place(in frame: CGRect) {
        view.frame = frame
        update(item: item)
    }

    func updateBackground(animated: Bool, rotated: Bool) { update(item: item) }

    typealias Row = HostedRowItem & ChatHistoryMessageRow

    static func row(_ item: HostedRowItem) -> (any Row)? {
        if let item = item as? ChatLoomHistoryServiceItem { return item }
        if let item = item as? ChatCompactServiceCardItem, item.supportsLoomFallback { return item }
        return nil
    }

    private let screen: LoomEmbeddedScreen
    private let registry: LoomHostText
    var isWarning: Bool { item is ChatCompactUnsupportedItem }
    private var item: any Row
    private var title: TelegramTextLayout?
    private var displayedText: ChatHostSelectableText?
    private var paletteIdentity: Int?
    private var spans: Value = .list([])
    private var contours: [Value] = []
    private var inkOrigin = CGPoint.zero
    private var links: [String: (Any, NSRange)] = [:]
    private var hoverRegions: [Value] = []
    private let linkHover = ChatTextLinkHover()
    private let menuRequest = MetaDisposable()
    private var menuRevision = 0
    private var published = Value.null

    var view: LoomView { screen.view }

    init?(item: any Row, frame: CGRect, list: ChatLoomHistoryList? = nil) {
        let context = item.chatInteraction.interactionContext
        let appearance: LoomTheme = item.presentation.colors.isDark ? .dark : .light
        let environment = (context as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment {
            LoomUIContext(theme: appearance, localize: { $0 })
        }
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        let warning = item is ChatCompactUnsupportedItem
        let id = warning ? "chat.history.unsupported-warning" : "chat.history.service-fallback"
        guard let screen = LoomEmbeddedScreen(.bundled(id: id, bundle: .module),
                                              environment: environment, account: warning ? nil : context as AnyObject, frame: frame, images: warning ? Self.icons : nil,
                                              automaticallyUpdatesAppearance: false, prefetchImages: false,
                                              rendersInitially: false, hostTextRegistry: registry) else { return nil }
        self.screen = screen
        self.registry = registry
        self.item = item
        screen.forwardScroll(to: list?.root)
        screen.onEvent = { [weak self] action, values in self?.onEvent(action, values) }
        view.autoresizingMask = []
        view.layer?.masksToBounds = true
        update(item: item)
    }

    deinit { menuRequest.dispose() }

    func update(item: any Row) {
        let changed = self.item !== item
        if changed {
            self.item = item
            menuRevision += 1
            menuRequest.set(nil)
        }
        screen.presentationOverride = item.presentation
        let row = view.bounds.size
        var state: [String: Value] = [
            "width": .double(row.width), "height": .double(row.height),
            "selected": .bool(item.accessibilityIsSelected), "selecting": .bool(item.chatInteraction.presentation.isSelecting && item.isSelectable)
        ]
        if let warning = item as? ChatCompactUnsupportedItem {
            state["left"] = .double(warning.warningLeftInset)
            state["right"] = .double(ChatCompactRowGeometry.rightInset)
            state["top"] = .double(ChatCompactUnsupportedItem.verticalInset)
            state["incoming"] = .bool(warning.isIncoming)
            state["bubbled"] = .bool(warning.isBubbled)
            state["title"] = .string(warning.layout.title)
            state["subtitle"] = .string(warning.layout.subtitle)
            state["update"] = .string(warning.layout.action)
            state["card"] = warning.warningCard
            state["selecting"] = .bool(warning.isSelectable && warning.chatInteraction.presentation.selectionState != nil)
        } else if let service = item as? ChatLoomHistoryServiceItem {
            state["foreground"] = .string(service.accessibilityLabel ?? "")
            let text = service.serviceText
            if changed || displayedText !== text || paletteIdentity != view.theme.identity {
                updateText(text, item: service)
            }
            state["prepared"] = dimensions(service.preparedTextSize)
            state["position"] = service.serviceLayout(width: row.width, textSize: service.preparedTextSize)["position"]
            state["label"] = dimensions(title?.layoutSize ?? .zero)
            state["spans"] = spans
            state["textX"] = .double(inkOrigin.x)
            state["textY"] = .double(inkOrigin.y)
            state["contours"] = .list(contours)
            state["hover"] = .list(hoverRegions)
            state["surface"] = service.servicePill
            state["canReply"] = .bool(service.chatInteraction.presentation.state == .normal)
        } else {
            state["cardFallback"] = .bool(true)
            state["foreground"] = .string(item.accessibilitySpokenLabel ?? "")
            if changed {
                linkHover.cancel()
                title = nil
                displayedText = nil
                spans = .list([])
                contours.removeAll(keepingCapacity: true)
                inkOrigin = .zero
                links.removeAll(keepingCapacity: true)
                hoverRegions.removeAll(keepingCapacity: true)
                registry.unregister("service")
            }
        }
        let next = Value.record(state)
        guard published != next else { return }
        published = next
        view.publish(item is ChatCompactUnsupportedItem ? "warning" : "service", next)
        view.updateNow()
    }

    private func dimensions(_ size: CGSize) -> Value {
        .record(["w": .double(size.width), "h": .double(size.height)])
    }

    private func updateText(_ text: ChatHostSelectableText, item: ChatLoomHistoryServiceItem) {
        displayedText = text
        paletteIdentity = view.theme.identity
        linkHover.cancel()
        links.removeAll(keepingCapacity: true)
        hoverRegions.removeAll(keepingCapacity: true)
        let label = item.fallbackLabel(text)
        title = label
        let pill = item.isBubbled ? ChatEmptyPeerItem.connectedPillLayout(for: label) : nil
        inkOrigin = pill?.textOrigin ?? .zero
        contours = pill?.contours.map { path, frame in
            .record(["path": .string(path), "x": .double(frame.minX), "y": .double(frame.minY),
                     "w": .double(frame.width), "h": .double(frame.height)])
        } ?? []
        var ranges: [(range: NSRange, target: String)] = []
        for (range, value) in label.value.linkRuns {
            let key = "service-link-\(ranges.count)"
            links[key] = (value, range)
            ranges.append((range: range, target: key))
            guard label.interactions.longHoverOnLink != nil else { continue }
            hoverRegions += label.rects(of: range).enumerated().map { index, frame in
                .record(["key": .string(key), "id": .string("\(key)-\(index)"), "x": .double(frame.minX), "y": .double(frame.minY),
                         "w": .double(frame.width), "h": .double(frame.height)])
            }
        }
        guard let host = ChatPlainLabel.hostLayout(label) else {
            registry.unregister("service")
            spans = .list([])
            return
        }
        let generation = registry.register("service", host.withLinks(ranges, paletteIdentity: view.theme.identity))
        spans = LoomHostText.spans(id: "service", generation: generation, text: label.value.string)
    }

    private func onEvent(_ action: String, _ values: [Value]) {
        switch action {
        case "update": (item as? ChatCompactUnsupportedItem)?.updateApp()
        case "select":
            if let warning = item as? ChatCompactUnsupportedItem { _ = warning.accessibilityPerformPress() }
            else { item.toggleSelect() }
        case "pointerDown":
            guard let event = Platform.current.input.nativeEvent, event.type == .leftMouseDown,
                  let window = view.window, window.windowNumber == event.windowNumber else { return }
            view.runtime.handle("servicePointerDown", [.int(event.clickCount)])
        case "reply": _ = item.historyRowActions.reply()
        case "menu": showMenu()
        case "link":
            guard let key = values.first?.asString, let (target, range) = links[key], let title else { return }
            if let window = view.window, let label = view.element(id: "service-ink"),
               let relative = ChatTextLinkGeometry.frame(of: range, lines: title.drawnLines, origins: title.drawnOrigins, lineHeight: title.drawnLineHeight) {
                let origin = view.rect(of: label).origin
                let frame = relative.offsetBy(dx: origin.x, dy: origin.y)
                if let image = LoomModalMorph.controlImage(view, rect: frame) {
                    LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(view.convert(frame, to: nil)))
                }
            }
            title.interactions.processURL(target)
        case "hover":
            guard let key = values.first?.asString, values.last?.isTruthy == true, let (target, range) = links[key], let title else {
                linkHover.cancel()
                return
            }
            linkHover.begin(link: target, range: range, in: title, over: view, isCurrent: { [weak self, weak title] in
                self?.view.window != nil && self?.title === title && self?.links[key] != nil
            })
        default: break
        }
    }

    private func showMenu() {
        guard let event = view.menuEvent, let window = view.window else { return }
        let item = self.item
        menuRevision += 1
        let revision = menuRevision
        let point = view.convert(event.locationInWindow, from: nil)
        let entries = item.menuItems(in: point) |> take(1)
        let source = ChatLoomDrawnRowNative.rowMenuSources(entries, addition: item.menuAdditionView, side: item.menuSideView)
        menuRequest.set(source.start(next: { [weak self, weak item, weak window] items, top, side in
            guard let self, let item, let window, self.item === item, self.view.window === window, self.menuRevision == revision else { return }
            self.view.showMenu(items, event: event, appearance: item.menuPresentation, topWindow: top, sideWindow: side) { [weak self] in
                guard let self, self.menuRevision == revision else { return }
                self.menuRevision += 1
                self.menuRequest.set(nil)
            }
        }))
    }
}
