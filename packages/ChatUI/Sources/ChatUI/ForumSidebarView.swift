import SwiftSignalKit
import LoomCore
import LoomUI
import ChatHistoryModel
import Foundation
import InputDataUI
import TelegramCore
import TelegramTheme
import TelegramContext
import Postbox

final class ForumSidebarPage: LoomBoundLibrary {
    private let context: any AccountContextProtocol, directory: Bool

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        (self.context, directory) = (context, arguments.state["directory"] == true)
    }

    func attach(_ page: LoomScreenController) {
        let width = LoomSkinHost.token("peerSidebarWidth", screen: "chat.screen")
        page._frameRect = NSMakeRect(0, 0, CGFloat(width ?? 358), 0)
        if width == nil { page.insets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 8) }
        func open<C: AccountContextProtocol>(_ context: C) { page.pageSession = ForumSidebarSession(context: context, page: page, directory: directory) }
        open(context)
        if !directory { page.observeNavigation(context.bindings.rootNavigation()) }
    }
}

final class ForumSidebarSession<Context: AccountContextProtocol>: LoomPageContent {
    private weak var page: LoomScreenController?
    private weak var owner: ChatController<Context>?
    private let context: Context
    private var peerId: PeerId?
    private var stats: Disposable?
    deinit { stats?.dispose() }
    private var presented = false
    private var pending: (() -> Void)?
    private lazy var rows = ChatUIHooks.shared.makeForumSidebarRows?(context, { [weak self] threadId, messageId in
        self?.owner?.selectSidebarChat(threadId: threadId, messageId: messageId)
        self?.page?.handle("selected")
    })

    init(context: Context, page: LoomScreenController, directory: Bool) {
        self.presented = directory
        self.context = context
        self.page = page
        page.media = { [weak self] element, _ in self?.rows?.control(for: element.style.image) }
        page.hostedEscape = { [weak self] in self?.key("escape", hosted: true) ?? .rejected }
        page.onEvent = { [weak self] event, args in
            guard let self else { return }
            switch event {
            case "prepare":
                self.presented = true
                let update = self.pending
                self.pending = nil
                update?()
            case "suspend": self.presented = false
            case "listen": self.installShortcuts()
            case "stop": if let page = self.page { self.context.window.removeAllHandlers(for: page) }
            case "search":
                guard let peerId = self.peerId else { return }
                let text = args.first?.text ?? ""
                self.rows?.search(query: text.isEmpty ? nil : text, peerId: peerId)
            case "selectResult": self.rows?.selectSearchResult()
            case "closeDirectory": self.page?.navigationController?.modal?.close()
            case "dismiss": self.owner?.genericView.screenHost.update("sidebar", .bool(false))
            case "navigate":
                guard let owner = self.owner, let chat = owner.page else { return }
                ChatUIHooks.shared.updateForumSidebarPane?(context, chat, self.page, owner.genericView.forumSidebarOpen)
            case "newTopic":
                guard let owner = self.owner, !context.isFrozen, context.bindings.rootNavigation().controller === owner.page,
                      let channel = owner.chatInteraction.presentation.mainPeer as? TelegramChannel, channel.hasPermission(.createTopics) else { return }
                ChatUIHooks.shared.createForumTopic(channel.id, context)
            default: break
            }
        }
    }

    func pageLoaded() {
        page?.loomView?.onWindowChange = { [weak self] change in
            switch change {
            case let .attachment(window?), let .backingProperties(window): self?.rows?.setBackingScale(window.backingScaleFactor)
            case .attachment(nil): break
            }
        }
        rows?.updateLocalizationAndTheme(theme: appAppearance.presentation)
    }

    func pageThemeChanged(_ theme: PresentationTheme) { if page?.isLoaded() == true { rows?.updateLocalizationAndTheme(theme: theme) } }

    private var acceptsShortcut: Bool { !LoomModals.has(in: context.window) && !LoomMenuPresenter.isShown }

    private func key(_ name: String, hosted: Bool = false) -> KeyHandlerResult {
        (hosted || acceptsShortcut) && page?.loomView?.handleTaking("sidebarKey", [.string(name)]) == true ? .invoked : .rejected
    }

    private func installShortcuts() {
        guard let page else { return }
        context.window.set(handler: { [weak self] _ in self?.key("escape") ?? .rejected }, with: page, for: .Escape, priority: .supreme)
        context.window.set(shortcut: "quick_search", with: page, priority: .high) { [weak self] _ in
            guard let self, self.acceptsShortcut else { return .rejected }
            self.page?.handle("focusSearch")
            return .invoked
        }
        context.window.set(handler: { [weak self] _ in self?.key("return") ?? .rejected }, with: page, for: .Return, priority: .modal, modifierFlags: [])
    }

    func update(owner: ChatController<Context>, items: [EngineChatList.Item], selected: Int64?, title: String, kind: ChatSidebarKind, parent: EngineRenderedPeer) {
        self.owner = owner
        let apply = { [weak self] in
            guard let self else { return }
            if kind == .savedMessages, self.stats == nil, LoomSkinHost.token("profileMediaList", screen: "forum.sidebar") == 1 {
                let stats = self.context.engine.messages.savedMessagesPeersStats() |> distinctUntilChanged |> deliverOnMainQueue
                self.stats = stats.start(next: { [weak self] in self?.page?.set("savedTotal", $0.map(Value.int) ?? .null) })
            }
            self.peerId = parent.peerId
            let canCreate = kind.showsNewTopic && (parent.peer?._asPeer() as? TelegramChannel)?.hasPermission(.createTopics) == true
            self.page?.set("savedCount", .int(kind == .savedMessages ? items.count : -1))
            self.page?.set("title", .string(title))
            self.page?.set("canCreate", .bool(canCreate))
            self.rows?.update(items: items, selectedThreadId: selected, kind: kind, parentPeer: parent)
        }
        if presented { apply() } else { pending = apply }
    }
}
