import ChatCore
import PlatformServices
import ChatHistoryModel
import LoomUI; import FoundationUtils
import SwiftSignalKit
import TelegramCore
import OnDeviceSpeech
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import LoomCore
import InputDataUI

public struct EmojiTag : Equatable {
    public let emoji: String
    public let tag: SavedMessageTags.Tag
    public let file: TelegramMediaFile

    public init(emoji: String, tag: SavedMessageTags.Tag, file: TelegramMediaFile) {
        self.emoji = emoji
        self.tag = tag
        self.file = file
    }
}

public struct ChatHeaderState : Equatable {
    public enum Value : Equatable {
        case none
        case search(ChatSearchInteractions, EnginePeer?, String?, [EmojiTag]?, EmojiTag?, ChatLocation)
        case addContact(block: Bool, autoArchived: Bool)
        case requestChat(requester: String, chat: String, date: Int32, isChannel: Bool)
        case shareInfo
        case pinned(ChatPinnedMessage, ChatLiveTranslateContext.State.Result?, doNotChangeTable: Bool)
        case report(autoArchived: Bool, status: PeerEmojiStatus?, invitedBot: PeerStatusSettings.Flags = [])
        case promo(EngineChatList.AdditionalItem.PromoInfo.Content)
        case pendingRequests(Int, [PeerInvitationImportersState.Importer])
        case restartTopic
        case removePaidMessages(payer: EnginePeer, amount: StarsAmount, isDirectMessages: Bool)
        case setBotPhoto
        
        public static func == (lhs: Value, rhs: Value) -> Bool {
            guard lhs.stableId == rhs.stableId else { return false }
            switch lhs {
            case let .pinned(message, translate, keepTable):
                if case .pinned(message, translate, keepTable) = rhs { return true }
            case let .report(archived, status, invitedBot):
                if case .report(archived, status, invitedBot) = rhs { return true }
            case let .addContact(block, archived):
                if case .addContact(block, archived) = rhs { return true }
            case let .search(_, _, _, tags, selected, location):
                if case .search(_, _, _, tags, selected, location) = rhs { return true }
            case let .pendingRequests(count, importers):
                if case let .pendingRequests(otherCount, otherImporters) = rhs {
                    return count == otherCount && importers == otherImporters
                }
            case let .promo(content):
                if case .promo(content) = rhs { return true }
            case let .requestChat(requester, chat, date, isChannel):
                if case .requestChat(requester, chat, date, isChannel) = rhs { return true }
            case let .removePaidMessages(payer, amount, isDirectMessages):
                if case .removePaidMessages(payer, amount, isDirectMessages) = rhs { return true }
            case .none, .shareInfo, .restartTopic, .setBotPhoto:
                return true
            }
            return false
        }

        var stableId: Int {
            switch self {
            case .none: return 0
            case .search: return 1
            case .report: return 2
            case .addContact: return 3
            case .pinned: return 4
            case .promo: return 5
            case .shareInfo: return 6
            case .pendingRequests: return 7
            case .requestChat: return 8
            case .restartTopic: return 9
            case .removePaidMessages: return 10
            case .setBotPhoto: return 11
            }
        }
    }
    
    public struct BotAdMessage: Equatable {
        let message: EngineMessage

        public init(message: EngineMessage) {
            self.message = message
        }

        public static func == (lhs: BotAdMessage, rhs: BotAdMessage) -> Bool { isEqualMessages(lhs.message._asMessage(), rhs.message._asMessage()) }
    }

    public struct MonoforumData : Equatable {
        public static func threadId(_ item: EngineChatList.Item) -> Int64 {
            switch item.id {
            case let .chatList(peer): return peer.toInt64()
            case let .forum(thread): return thread
            }
        }

        public func records(_ interaction: ChatInteraction, image: (EngineChatList.Item, Int64) -> String?) -> LoomRecord {
            chatTopicSnapshot(items: items, peer: interaction.presentation.mainPeer, monochrome: theme.colors.parent.isMonochrome, media: image).merging([
                "peerId": .string(String(interaction.peerId.toInt64())), "scale": .double(System.backingScale),
                "selectedId": selected.map { .int(Int($0)) } ?? .null
            ])
        }

        public var items: [EngineChatList.Item]
        public var selected: Int64?

        public init(items: [EngineChatList.Item], selected: Int64?) {
            self.items = items
            self.selected = selected
        }
    }

    public var main: Value
    public var pinnedBesideSearch: Value? = nil
    public var voiceChat: ChatActiveGroupCallInfo?
    public var translate: ChatPresentationInterfaceState.TranslateState?
    public var botManager: ChatBotManagerData?
    public var botAd: BotAdMessage?
    public var monoforumHorizontal: MonoforumData?

    public init(main: Value, pinnedBesideSearch: Value? = nil, voiceChat: ChatActiveGroupCallInfo? = nil, translate: ChatPresentationInterfaceState.TranslateState? = nil, botManager: ChatBotManagerData? = nil, botAd: BotAdMessage? = nil, monoforumHorizontal: MonoforumData? = nil) {
        self.main = main
        self.pinnedBesideSearch = pinnedBesideSearch
        self.voiceChat = voiceChat
        self.translate = translate
        self.botManager = botManager
        self.botAd = botAd
        self.monoforumHorizontal = monoforumHorizontal
    }
    
    public var stableId: Int { main.stableId }

    public var pinnedValue: Value? {
        if case .pinned = main {
            return main
        }
        return pinnedBesideSearch
    }
}

public class ChatHeaderController {

    private var _headerState:ChatHeaderState = .init(main: .none)
    private let chatInteraction:ChatInteraction

    private var besideSearchPinnedView: ChatPinnedLoomView?

    public weak var glassStack: ChatHeaderBubblesView?

    private var primaryView: ChatHeaderLoomPanelView?
    private var secondView: ChatHeaderLoomPanelView?
    private var thirdView: ChatHeaderLoomPanelView?
    private var fourthView: ChatHeaderLoomPanelView?

    private let pinnedViews = NSHashTable<ChatPinnedLoomView>(options: [.weakMemory, .objectPointerPersonality])
    private var isCopyProtectionEnabled = false
    private var language = appCurrentLanguage

    public func updateCopyProtection(_ enabled: Bool) {
        isCopyProtectionEnabled = enabled
        for part in pinnedViews.allObjects {
            part.updateCopyProtection(enabled)
        }
    }

    public var state:ChatHeaderState {
        return _headerState
    }
    
    public func applyAppearance(_ theme: PresentationTheme) {
        guard document != nil else { return }
        let translated = language !== appCurrentLanguage
        language = appCurrentLanguage
        for part in documentParts where ChatHeaderLoomPanels.followsHeaderState(type(of: part).screenId) {
            if translated { part.update(with: part.headerState, animated: false) } else { part.push(part.stateRecord()) }
        }
        if let presentation = theme as? TelegramPresentationTheme {
            searchController?.updateTheme(presentation)
        }
    }

    public func updateLayout(_ widths: [Value], animated: Bool) {
        document?.batch {
            for (slot, width) in zip(slots, widths) {
                slot.resize?(CGFloat(width.asFiniteDouble ?? 0), animated)
            }
        }
    }

    public var facts: (panels: Value, animated: Bool) { (.list(slots.map(\.facts)), documentAnimated) }

    private var slots: [(facts: Value, resize: ((CGFloat, Bool) -> Void)?)] {
        func slot(_ part: ChatHeaderLoomPanelView?, beside: Bool = false) -> (facts: Value, resize: ((CGFloat, Bool) -> Void)?)? {
            guard let part, let kind = ChatHeaderLoomPanels.documentKind(part) else { return nil }
            let pinned = part as? ChatPinnedLoomView
            return (["key": .string(part.documentKey), "kind": .string(kind), "beside": .bool(beside)], pinned.map { pinned in { width, _ in pinned.resize(width) } })
        }
        let search = searchController.map { search in
            (facts: ["key": .string(search.documentRowKey), "kind": "search", "tags": .string(search.documentTagsKey)] as Value,
             resize: search.updateLayout as ((CGFloat, Bool) -> Void)?)
        }
        return [slot(documentMonoforum), slot(secondView), slot(primaryView), search, slot(thirdView), slot(fourthView), slot(besideSearchPinnedView, beside: true)].compactMap { $0 }
    }

    public func updateState(_ state: ChatHeaderState, animated: Bool, width: CGFloat) {
        guard let document else { return }
        document.batch {
            updateDocumentState(state, animated: animated, width: max(0, width), document: document)
        }
    }

    public func searchMessages(from peer: EnginePeer) {
        if let searchController { searchController.selectSender(peer); return }
        chatInteraction.update { $0.updatedSearchMode(.init(inSearch: true, peer: peer)) }
    }

    public func applySearchResponder(animated: Bool = true) { searchController?.applySearchResponder(animated) }
    public var searchResponder: LoomFocusTarget? { chatInteraction.presentation.searchMode.inSearch ? searchController?.searchView.field.textInput : nil }
    
    public init(_ chatInteraction:ChatInteraction) {
        self.chatInteraction = chatInteraction
    }

    private var document: ChatHeaderDocumentView? {
        glassStack?.headerDocument
    }

    private var documentMonoforum: ChatHeaderLoomPanelView?
    private(set) var searchController: ChatSearchController?

    private var documentAnimated = false

    private func updateDocumentState(_ state: ChatHeaderState, animated: Bool, width: CGFloat, document: ChatHeaderDocumentView) {
        guard _headerState != state else { return }
        _headerState = state
        documentAnimated = animated
        var removed: [ChatHeaderLoomPanelView] = []

        func updatePanel(_ current: ChatHeaderLoomPanelView?, type: ChatHeaderLoomPanelView.Type?, updateOnCreation: Bool = false) -> ChatHeaderLoomPanelView? {
            if let current {
                if let type, Swift.type(of: current) == type,
                   !(current is ChatHeaderActionsLoomView) || current.headerState.stableId == state.stableId {
                    current.update(with: state, animated: animated)
                    return current
                }
                removed.append(current)
            }
            let created = type?.init(chatInteraction, state: state, document: document)
            if let pinned = created as? ChatPinnedLoomView {
                pinned.updateCopyProtection(isCopyProtectionEnabled)
                pinnedViews.add(pinned)
            }
            if updateOnCreation {
                created?.update(with: state, animated: false)
            }
            return created
        }

        documentMonoforum = updatePanel(documentMonoforum, type: state.monoforumHorizontal == nil ? nil : ChatTopicTabs.self)

        let primaryType = ChatHeaderLoomPanels.loomClass(state.main)
        if primaryType != ChatPinnedLoomView.self, state.pinnedBesideSearch != nil, besideSearchPinnedView == nil, let pinned = primaryView as? ChatPinnedLoomView {
            besideSearchPinnedView = pinned
            primaryView = nil
        } else if primaryType == ChatPinnedLoomView.self, !(primaryView is ChatPinnedLoomView), let beside = besideSearchPinnedView {
            if let primaryView {
                removed.append(primaryView)
            }
            primaryView = beside
            besideSearchPinnedView = nil
        }

        if state.pinnedBesideSearch != nil {
            if let beside = besideSearchPinnedView {
                beside.update(with: state, animated: animated)
            } else {
                besideSearchPinnedView = updatePanel(nil, type: ChatPinnedLoomView.self) as? ChatPinnedLoomView
            }
        } else if let beside = besideSearchPinnedView {
            removed.append(beside)
            besideSearchPinnedView = nil
        }

        primaryView = updatePanel(primaryView, type: primaryType)
        secondView = updatePanel(secondView, type: state.voiceChat == nil ? nil : ChatGroupCallLoomView.self, updateOnCreation: true)
        thirdView = updatePanel(thirdView, type: state.translate == nil ? nil : ChatTranslateLoomView.self, updateOnCreation: true)
        let fourthType: ChatHeaderLoomPanelView.Type? = state.botAd != nil ? ChatBotAdContent.self : (state.botManager != nil ? ChatBotManagerLoomView.self : nil)
        fourthView = updatePanel(fourthView, type: fourthType)

        var searchGone: ChatSearchController?
        if case .search = state.main {
            if let searchController {
                searchController.update(with: state, animated: animated)
            } else {
                searchController = ChatSearchController(chatInteraction, state: state, width: width, document: document)
            }
        } else if let searchController {
            searchGone = searchController
            self.searchController = nil
        }

        let parts = documentParts
        let gone = removed.filter { view in !parts.contains(where: { $0 === view }) }
        if !gone.isEmpty || searchGone != nil || parts.isEmpty && searchController == nil {
            document.prepareRemoval(animated: animated)
        }
        withExtendedLifetime(gone) {}
        searchGone?.remove()
    }

    private var documentParts: [ChatHeaderLoomPanelView] {
        [documentMonoforum, secondView, primaryView, thirdView, fourthView, besideSearchPinnedView].compactMap { $0 }
    }
}

public struct ChatSearchInteractions {
    public let jump: (EngineMessage, TableScrollState?) -> Void
    public let cancel:()->Void
    public let searchRequest:(String, EnginePeer.Id?, SearchMessagesState?, [EmojiTag]) -> Signal<([EngineRawMessage], SearchMessagesState?, Int32), NoError>

    public init(jump: @escaping (EngineMessage, TableScrollState?) -> Void, cancel: @escaping () -> Void, searchRequest: @escaping (String, EnginePeer.Id?, SearchMessagesState?, [EmojiTag]) -> Signal<([EngineRawMessage], SearchMessagesState?, Int32), NoError>) {
        self.jump = jump
        self.cancel = cancel
        self.searchRequest = searchRequest
    }
}

extension EngineChatList.AdditionalItem.PromoInfo.Content {
    var title: String {
        switch self {
        case .proxy:
            return L.chat.proxySponsoredCapTitle
        case .psa:
            return L.psa.chatTitle
        }
    }
    var text: String {
        switch self {
        case .proxy:
            return L.chat.proxySponsoredCapDesc
        case let .psa(type, _):
            return localizedPsa("psa.chat.text", type: type)
        }
    }
    var learnMore: String? {
        switch self {
        case .proxy:
            return nil
        case let .psa(type, _):
            let localized = localizedPsa("psa.chat.alert.learnmore", type: type)
            return localized != localized ? localized : nil
        }
    }
}
