import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import ShortPeerRow
import TelegramContext

final class InputContextLoomHost {
    private let screen: LoomScreenController
    private let session: InputContextLoomSession
    private let images: InputContextLoomImages

    init?(context: any AccountContextProtocol, chatInteraction: ChatInteraction, highlightOnly: Bool,
          widgetHeights: InputContextLoomWidgetHeights, onSearchMessageSelected: @escaping (Message) -> Void) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let (libraries, session, images) = InputContextLoomLibrary.make(context: context, chatInteraction: chatInteraction, widgetHeights: widgetHeights,
                                                                        onSearchMessageSelected: onSearchMessageSelected)
        let layers: LoomHostedLayerFactory = { [weak session] element in
            guard let clue = InputContextLoomMedia.clue(element.style.image),
                  let file = session?.animatedClue(clue.key, file: clue.file) else { return nil }
            return InputContextLoomAnimatedClue(account: context.account, file: file)
        }
        let media = InputContextLoomMedia.factory(session: session, context: context)
        guard let screen = LoomScreens.make(.bundled(id: "chat.inputcontext", bundle: .module), environment: environment,
                                            account: context, state: ["highlightOnly": .bool(highlightOnly)], libraries: libraries,
                                            media: media, layers: layers, images: images) as? LoomScreenController else { return nil }
        self.screen = screen
        self.session = session
        self.images = images
        screen.isEmbeddedPage = true
        _ = screen.view
        session.view = screen.loomView
        screen.loomView?.keepsLayoutOnResize = true
        InputContextLoomLibrary.installRowHeightHint(in: screen.loomView)
        screen.onScroll = { [weak session] y, height in session?.didScroll(y: y, height: height) }
        session.onWidgetHeight = { [weak screen] id, height, widgetWidth, widgetHeight, contentWidth in
            _ = screen?.handle("widgetHeight", [.string(id), .double(Double(height)), .double(Double(widgetWidth)),
                                            .double(Double(widgetHeight)), .double(Double(contentWidth))])
        }
    }

    var view: NSView { screen.view }
    var listHeight: CGFloat { screen.listHeight }
    var rowCount: Int { screen.loomView?.runtime.value(of: "rows")?.asList?.count ?? 0 }

    var onScroll: (() -> Void)? {
        get { session.onScroll }
        set { session.onScroll = newValue }
    }

    func connect(to controller: InputContextViewController) {
        session.connect(to: controller)
    }

    func update(_ rows: InputContextLoomRows, selectIndex: Int?, result: ChatPresentationInputQueryResult?,
                loadInlinePage: (() -> Void)?, inlinePage: Bool) {
        let pendingTop = session.prepare(rows, result: result, loadInlinePage: loadInlinePage, inlinePage: inlinePage)
        images.update(rows.peers, kind: rows.kind, emojis: rows.emojis)
        screen.handle("update", [rows.value, .string(rows.kind), .int(selectIndex ?? -1), .bool(pendingTop)])
    }

    func placed() {
        if let runtime = screen.loomView?.runtime,
           runtime.value(of: "pendingTop")?.isTruthy == true || runtime.value(of: "pendingCenter")?.asString?.isEmpty == false {
            screen.handle("placed")
        }
        session.finishPlacement()
    }

    func navKey(_ name: String) -> Bool {
        screen.loomView?.handleTaking("navKey", [.string(name)]) ?? false
    }

    func clear() {
        session.clear()
        images.update([], kind: "", emojis: [:])
        screen.handle("clear")
        session.finishPlacement()
    }

    #if DEBUG
    var loomView: LoomView? { screen.loomView }
    #endif
}
