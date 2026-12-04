import Cocoa
import TGUIKit
import TelegramCore
import TelegramTheme
import TelegramContext
import Postbox
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

final class ForumSidebarView: View {
    private(set) var screen: LoomScreenController?
    private(set) var rowsContent: (any ForumSidebarRowsContent)?
    private var items: [MonoforumItem] = []
    private var selectedThreadId: Int64?
    private var peerId: PeerId?
    private var kind: ChatSidebarKind = .forum
    private var parentPeer: EngineRenderedPeer?
    private(set) var searchQuery: String?

    var onSelect: ((Int64?, MessageId?) -> Void)?
    var onNewTopic: (() -> Void)?

    init(frame: NSRect, context: (any AccountContextProtocol)? = nil, rowsContent: (any ForumSidebarRowsContent)? = nil, environment: LoomUIEnvironment? = nil) {
        super.init(frame: frame)
        self.rowsContent = rowsContent
        if let context {
            self.rowsContent = ChatUIHooks.shared.makeForumSidebarRows?(context, { [weak self] threadId, messageId in
                self?.onSelect?(threadId, messageId)
            })
        }
        layer?.masksToBounds = false
        guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return }
        let libraries = LoomLibraries([LoomTelegramLibraries.forumSidebar])
        libraries.implementAction("forumSidebar.search") { [weak self] args, _ in
            self?.search(args.first?.text ?? "")
        }
        libraries.implementAction("forumSidebar.newTopic") { [weak self] _, _ in
            self?.onNewTopic?()
        }
        guard let screen = LoomScreens.make(.bundled(id: "forum.sidebar", bundle: .module), environment: environment, account: context, libraries: libraries, media: { [weak self] element, _ in
            guard let content = self?.rowsContent else { return nil }
            let name = element.style.image
            if name == "forum:rows" { return ForumSidebarRowsControl(view: content.view) }
            if name == "forum:search" { return ForumSidebarRowsControl(view: content.searchView) }
            return nil
        }) as? LoomScreenController else { return }
        screen.isEmbeddedPage = true
        screen.view.frame = bounds
        screen.view.autoresizingMask = [.width, .height]
        addSubview(screen.view)
        self.screen = screen
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = .clear
        rowsContent?.updateLocalizationAndTheme(theme: theme)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { rowsContent?.setBackingScale(window.backingScaleFactor) }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let window { rowsContent?.setBackingScale(window.backingScaleFactor) }
    }

    private func search(_ text: String) {
        let query: String? = text.isEmpty ? nil : text
        searchQuery = query
        guard let peerId else { return }
        rowsContent?.search(query: query, peerId: peerId, loadingUpdated: { _ in })
    }

    func set(items: [MonoforumItem], selectedThreadId: Int64?, title: String, peerId: PeerId, kind: ChatSidebarKind, parentPeer: EngineRenderedPeer) {
        self.peerId = peerId
        self.kind = kind
        self.parentPeer = parentPeer
        self.items = items
        self.selectedThreadId = selectedThreadId
        let canCreateTopics = kind.showsNewTopic && (parentPeer.peer?._asPeer() as? TelegramChannel)?.hasPermission(.createTopics) == true
        _ = screen?.handle("update", [.string(title), .bool(canCreateTopics)])
        rowsContent?.update(items: items.compactMap(\.item), selectedThreadId: selectedThreadId, kind: kind, parentPeer: parentPeer)
    }

    func focusSearch() {
        _ = screen?.handle("focusSearch")
    }

    @discardableResult func cancelSearch() -> Bool {
        guard searchQuery != nil else { return false }
        _ = screen?.handle("cancelSearch")
        search("")
        return true
    }

    func activateSearchResult() -> Bool {
        guard searchQuery != nil else { return false }
        rowsContent?.selectSearchResult()
        return true
    }
}

private final class ForumSidebarRowsControl: LoomNativeControl {
    let view: NSView

    init(view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
