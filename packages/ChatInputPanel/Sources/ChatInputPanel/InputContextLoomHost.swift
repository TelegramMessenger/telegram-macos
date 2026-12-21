import ChatCore
import TelegramMedia
import Foundation
import InlineStickerLayer
import LoomTelegram
import InputDataUI
import LoomUI
import Postbox
import TelegramContext

final class InputContextLoomHost {
    private let screen: LoomEmbeddedScreen
    private let session: InputContextLoomMedia
    private let images: any LoomPeerAvatarSource

    init?(context: any AccountContextProtocol, chatInteraction: any InputContextInteraction, highlightOnly: Bool,
          widgetHeights: InputContextLoomWidgetHeights, frame: NSRect, onSearchMessageSelected: @escaping (Message) -> Void) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let session = InputContextLoomMedia(chatInteraction: chatInteraction, widgetHeights: widgetHeights, onSearchMessageSelected: onSearchMessageSelected)
        session.transfers = ChatInputUIHooks.bindAudio(context, { [weak session] in session?.inlineAudio($0)?.resource }, { [weak session] in session?.playAudio($0) })
        let images = LoomPeerAvatars.make(account: context.account)
        images.inlineEmoji = { [weak context, weak session] id, size, tint in
            guard let emoji = session?.emojis[id], let context else { return nil }
            return LoomAnimatedEmoji.make(InlineStickerItem(source: .attribute(emoji)), size: size, tint: tint, context: context)
        }
        let libraries = LoomTelegramLibraries.mediaPicker(peek: { [weak session] _ in session?.peek() }) { [weak session] key, _, silent, schedule, _ in
            session?.commitMedia(key, silent: silent, schedule: schedule) ?? false
        }
        session.bindSuggestions(libraries)
        let layers = InputContextLoomMedia.layers(session: session, context: context)
        let media = InputContextLoomMedia.factory(session: session)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.inputcontext", bundle: ChatInputPanelBundle.bundle), environment: environment,
                                             account: context, frame: frame, state: ["highlightOnly": .bool(highlightOnly), "transferSession": .string(session.transfers.key)],
                                             libraries: libraries, images: images, media: media, layers: layers) else { return nil }
        self.screen = screen
        self.session = session
        self.images = images
        session.view = screen.view
        screen.view.keepsLayoutOnResize = true
        if #available(macOS 14.0, *) { screen.view.clipsToBounds = false }
        screen.view.layer?.masksToBounds = false
        screen.view.runtime.rowHeightHint = { _, value in
            guard case let .record(row) = value else { return nil }
            return row["height"]?.asDouble.map { CGFloat($0) }
        }
        screen.view.onScroll = { [weak session] scroll in
            let rect = CGRect(origin: CGPoint(x: scroll.scrollOffset.x, y: scroll.scrollOffset.y + scroll.frame.height), size: scroll.contentSize)
            session?.didScroll(y: scroll.scrollOffset.y, rect: rect, allowsPagination: session?.view?.isPlacingMinimalReveal != true)
        }
        session.onWidgetHeight = { [weak screen] id, height in screen?.handle("widgetHeight", [.string(id), .double(Double(height))]) }
    }

    var view: LoomView { screen.view }
    var resultKind: String? { view.runtime.value(of: "kind")?.asString }

    func geometry(containerHeight: CGFloat, containerBottom: CGFloat, anchor: NSRect, anchorHeight: CGFloat,
                  explicitHeight: CGFloat?, fullWidth: Bool, above: Bool) -> (height: CGFloat, y: CGFloat, resizeDuration: Double) {
        let contentHeight = view.firstScroll().map { $0.contentSize.height - $0.contentInsetTop - $0.contentInsetBottom } ?? 0
        let handled = view.runtime.handle("fitPopup", [.double(Double(containerHeight)), .double(Double(containerBottom)),
                                                       .double(Double(anchor.minY)), .double(Double(anchor.maxY)), .double(Double(anchorHeight)),
                                                       explicitHeight.map { .double(Double($0)) } ?? .null,
                                                       .bool(fullWidth), .bool(above), .double(Double(contentHeight)),
                                                       .double(Double(view.frame.height))])
        if handled, let height = view.runtime.value(of: "popupHeight")?.asDouble, let y = view.runtime.value(of: "popupY")?.asDouble {
            return (CGFloat(height), CGFloat(y), view.runtime.value(of: "popupResizeDuration")?.asDouble ?? 0)
        }
        let height = min(contentHeight, explicitHeight ?? floor(containerHeight / 2))
        return (height, above ? anchor.minY - height - 10 : anchor.maxY + 10, above && height < view.frame.height ? 0.5 : 0)
    }

    func connect(to helper: InputContextHelper) {
        session.helper = helper
        session.onScroll = { [weak helper] in helper?.didScroll?() }
    }

    func update(_ rows: InputContextLoomRows, selectIndex: Int?, result: ChatPresentationInputQueryResult?,
                loadInlinePage: (() -> Void)?, inlinePage: Bool) {
        let pendingTop = session.prepare(rows, result: result, loadInlinePage: loadInlinePage, inlinePage: inlinePage)
        images.replacePeers(rows.peers)
        screen.handle("update", [rows.value, .string(rows.kind), .int(selectIndex ?? -1), .bool(pendingTop), .string(session.inputText)])
    }

    func placed() {
        let runtime = view.runtime
        if runtime.value(of: "pendingTop")?.isTruthy == true || runtime.value(of: "pendingCenter")?.asString?.isEmpty == false {
            screen.handle("placed")
        }
        session.finishPlacement()
    }

    func navKey(_ name: String) -> Bool { view.handleTaking("navKey", [.string(name), .string(name == "escape" ? session.inputText : "")]) }

    func clear() {
        session.clear()
        images.replacePeers([])
        screen.handle("clear")
        session.finishPlacement()
    }
}
