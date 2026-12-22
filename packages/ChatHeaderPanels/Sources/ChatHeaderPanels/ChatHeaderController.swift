import ChatCore
import ChatHistoryModel
import HeaderStackFacts
import LoomAppKit; import FoundationUtils
import SwiftSignalKit
import TelegramCore
import OnDeviceSpeech
import Postbox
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
        case search(ChatSearchInteractions, Peer?, String?, [EmojiTag]?, EmojiTag?, ChatLocation)
        case addContact(block: Bool, autoArchived: Bool)
        case requestChat(requester: String, chat: String, date: Int32, isChannel: Bool)
        case shareInfo
        case pinned(ChatPinnedMessage, ChatLiveTranslateContext.State.Result?, doNotChangeTable: Bool)
        case report(autoArchived: Bool, status: PeerEmojiStatus?, invitedBot: PeerStatusSettings.Flags = [])
        case promo(EngineChatList.AdditionalItem.PromoInfo.Content)
        case pendingRequests(Int, [PeerInvitationImportersState.Importer])
        case restartTopic
        case removePaidMessages(Peer, StarsAmount)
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
                    return HeaderPendingRequests.same(count, importers, otherCount, otherImporters)
                }
            default:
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
    
    public final class BotAdMessage: Equatable {
        let message: Message
        private(set) var panel: LoomRecord = [:]

        public init(message: Message) {
            self.message = message
        }

        var height: CGFloat { panel["height"]?.asFiniteDouble ?? 0 }

        func measure(_ width: CGFloat) {
            panel = ChatHeaderPanelHeights.current.request("botAdMetrics", [
                "width": .double(width), "ad": .string(L.chat.botAdAd), "what": .string(L.chat.adWhatThis),
                "header": .string(message.author?.displayTitle ?? ""), "body": .string(message.text),
                "entities": LoomInputRichText.displayRecords(message.entities)
            ])
        }

        public static func == (lhs: BotAdMessage, rhs: BotAdMessage) -> Bool {
            lhs.message == rhs.message && lhs.panel == rhs.panel
        }
    }

    public struct MonoforumData : Equatable {
        public static func threadId(_ item: EngineChatList.Item) -> Int64 {
            switch item.id {
            case let .chatList(peer): return peer.toInt64()
            case let .forum(thread): return thread
            }
        }

        public static var snapshot: ([EngineChatList.Item], Peer?, Bool, (EngineChatList.Item, Int64) -> String?) -> LoomRecord = { _, _, _, _ in ["items": .list([])] }

        public func records(_ interaction: ChatInteraction, image: (EngineChatList.Item, Int64) -> String?) -> LoomRecord {
            Self.snapshot(items, interaction.presentation.mainPeer, theme.colors.parent.isMonochrome, image).merging([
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

    public var monoforumHeight: CGFloat { monoforumHorizontal != nil ? 40 : 0 }

    public var pinnedValue: Value? {
        if case .pinned = main {
            return main
        }
        return pinnedBesideSearch
    }

    public var displaysMainInline: Bool {
        switch main {
        case .pinned, .shareInfo: return true
        default: return false
        }
    }

    public var displaysTranslateInline: Bool {
        return !displaysMainInline && pinnedBesideSearch == nil && translate != nil
    }

    public var canDisplayPinnedInline: Bool {
        return displaysMainInline || pinnedBesideSearch != nil || translate != nil
    }

    public var inlinePinnedHeight: CGFloat {
        if displaysMainInline {
            return primaryHeight
        }
        if displaysTranslateInline {
            return thirdHeight
        }
        return 0
    }

    public var height: CGFloat { monoforumHeight + primaryHeight + secondaryHeight + thirdHeight + fourthHeight }

    public var primaryHeight: CGFloat {
        let heights = ChatHeaderPanelHeights.current
        switch main {
        case .none: return 0
        case let .search(_, _, _, tags, _, _): return heights.size(tags == nil ? "search" : "searchTags")
        case let .report(_, status, _): return heights.size(status == nil ? "report" : "reportStatus")
        case .pinned: return heights.size("pinned")
        case .removePaidMessages: return heights.size("paid")
        case .pendingRequests: return heights.size("requests")
        case .addContact, .shareInfo, .promo, .requestChat, .restartTopic, .setBotPhoto: return heights.size("compact")
        }
    }

    public var canDisplayInline: Bool {
        guard height == primaryHeight else { return false }
        switch main {
        case .pinned, .restartTopic, .search(_, _, _, nil, _, _): return true
        default: return false
        }
    }

    var secondaryHeight: CGFloat { voiceChat == nil ? 0 : ChatHeaderPanelHeights.current.size("call") }
    var thirdHeight: CGFloat { translate == nil ? 0 : ChatHeaderPanelHeights.current.size("translate") }

    var fourthHeight: CGFloat {
        return botAd?.height ?? (botManager != nil ? ChatHeaderPanelHeights.current.size("manager") : 0)
    }

    public var toleranceHeight: CGFloat { 0 }
    
    public func measure(_ width: CGFloat) {
        self.botAd?.measure(width)
    }
}

public class ChatHeaderController {

    private var _headerState:ChatHeaderState = .init(main: .none)
    private let chatInteraction:ChatInteraction

    public private(set) var hasLayout = false
    private var besideSearchPinnedView: ChatPinnedLoomView?

    public weak var glassStack: ChatHeaderBubblesView?

    private var primaryView: ChatHeaderLoomPanelView?
    private var secondView: ChatHeaderLoomPanelView?
    private var thirdView: ChatHeaderLoomPanelView?
    private var fourthView: ChatHeaderLoomPanelView?

    private let pinnedViews = NSHashTable<ChatPinnedLoomView>(options: [.weakMemory, .objectPointerPersonality])
    private var isCopyProtectionEnabled = false

    public func updateCopyProtection(_ enabled: Bool) {
        isCopyProtectionEnabled = enabled
        for part in pinnedViews.allObjects {
            part.updateCopyProtection(enabled)
        }
    }

    public var state:ChatHeaderState {
        return _headerState
    }
    
    public func measure(_ width: CGFloat) {
        primaryView?.measure(width)
        secondView?.measure(width)
        thirdView?.measure(width)
        fourthView?.measure(width)
    }

    public func updateLocalizationAndTheme(theme: PresentationTheme) {
        guard document != nil else { return }
        for part in documentParts {
            part.updateLocalizationAndTheme(theme: theme)
        }
        if let presentation = theme as? TelegramPresentationTheme {
            searchController?.updateTheme(presentation)
        }
    }

    public func updateLayout(size: NSSize, containerFrame: NSRect, inlinePinnedFrame: NSRect? = nil, transition: ContainedViewLayoutTransition) {
        guard let document else { return }
        document.batch {
            updateDocumentLayout(size: size, containerFrame: containerFrame, inlinePinnedFrame: inlinePinnedFrame, transition: transition, document: document)
        }
    }

    public func updateState(_ state: ChatHeaderState, animated: Bool, width: CGFloat) {
        guard let document else { return }
        document.batch {
            updateDocumentState(state, animated: animated, width: max(0, width), document: document)
        }
    }

    public func applySearchResponder() {
         searchController?.applySearchResponder(true)
    }
    
    public init(_ chatInteraction:ChatInteraction) {
        self.chatInteraction = chatInteraction
    }

    private var document: ChatHeaderDocumentView? {
        glassStack?.headerDocument
    }

    private var documentMonoforum: ChatHeaderLoomPanelView?
    private(set) var searchController: ChatSearchController?

    private var documentAnimated = false

    public var hasDocumentContent: Bool {
        document != nil && (!documentParts.isEmpty || searchController != nil)
    }

    private func documentSlot(_ part: ChatHeaderLoomPanelView, height: CGFloat) -> ChatHeaderDocumentSlot? {
        guard !part.documentKey.isEmpty, let kind = ChatHeaderLoomPanels.documentKind(part) else { return nil }
        return ChatHeaderDocumentSlot(key: part.documentKey, kind: kind, height: height)
    }

    private func updateDocumentState(_ state: ChatHeaderState, animated: Bool, width: CGFloat, document: ChatHeaderDocumentView) {
        guard _headerState != state else { return }
        _headerState = state
        documentAnimated = animated
        guard ChatHeaderLoomPanels.environment(chatInteraction) != nil else { return }
        var removed: [ChatHeaderLoomPanelView] = []

        func updatePanel(_ current: ChatHeaderLoomPanelView?, type: ChatHeaderLoomPanelView.Type?, height: CGFloat, updateOnCreation: Bool = false) -> ChatHeaderLoomPanelView? {
            if let current {
                if let type, Swift.type(of: current) == type,
                   !(current is ChatHeaderActionsLoomView) || current.headerState.stableId == state.stableId {
                    current.update(with: state, animated: animated)
                    return current
                }
                removed.append(current)
            }
            let size = NSMakeSize(width, height)
            let created = type?.init(chatInteraction, state: state, size: size, document: document)
            if let pinned = created as? ChatPinnedLoomView {
                pinned.updateCopyProtection(isCopyProtectionEnabled)
                pinnedViews.add(pinned)
            }
            if updateOnCreation {
                created?.update(with: state, animated: false)
            }
            return created
        }

        documentMonoforum = updatePanel(documentMonoforum, type: state.monoforumHorizontal == nil ? nil : ChatTopicTabs.self, height: state.monoforumHeight)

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
                besideSearchPinnedView = updatePanel(nil, type: ChatPinnedLoomView.self, height: 40) as? ChatPinnedLoomView
            }
        } else if let beside = besideSearchPinnedView {
            removed.append(beside)
            besideSearchPinnedView = nil
        }

        primaryView = updatePanel(primaryView, type: primaryType, height: state.primaryHeight)
        secondView = updatePanel(secondView, type: state.voiceChat == nil ? nil : ChatGroupCallLoomView.self, height: state.secondaryHeight, updateOnCreation: true)
        thirdView = updatePanel(thirdView, type: state.translate == nil ? nil : ChatTranslateLoomView.self, height: state.thirdHeight, updateOnCreation: true)
        let fourthType: ChatHeaderLoomPanelView.Type? = state.botAd != nil ? ChatBotAdContent.self : (state.botManager != nil ? ChatBotManagerLoomView.self : nil)
        fourthView = updatePanel(fourthView, type: fourthType, height: state.fourthHeight)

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

        if parts.isEmpty && searchController == nil {
            hasLayout = false
            document.update(stack: ChatHeaderDocumentStack(animated: animated), inline: .init(animated: animated))
        }
    }

    private var documentParts: [ChatHeaderLoomPanelView] {
        [documentMonoforum, secondView, primaryView, thirdView, fourthView, besideSearchPinnedView].compactMap { $0 }
    }

    private func updateDocumentLayout(size: NSSize, containerFrame: NSRect, inlinePinnedFrame: NSRect?, transition: ContainedViewLayoutTransition, document: ChatHeaderDocumentView) {
        let state = self.state
        let origin = document.frame.origin
        let stackFrame = containerFrame.offsetBy(dx: -origin.x, dy: -origin.y)
        let inlineFrame = inlinePinnedFrame.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        let inlineView: ChatHeaderLoomPanelView?
        if inlinePinnedFrame == nil {
            inlineView = nil
        } else if state.pinnedBesideSearch != nil {
            inlineView = besideSearchPinnedView
        } else if state.displaysTranslateInline {
            inlineView = thirdView
        } else if state.displaysMainInline {
            inlineView = primaryView
        } else {
            inlineView = nil
        }

        var slots: [ChatHeaderDocumentSlot] = []
        func append(_ view: ChatHeaderLoomPanelView?, _ height: CGFloat) {
            guard let view, view !== inlineView, let slot = self.documentSlot(view, height: height) else { return }
            slots.append(slot)
            view.updateLayout(size: NSMakeSize(size.width, height), transition: transition)
        }
        append(documentMonoforum, state.monoforumHeight)
        append(secondView, state.secondaryHeight)
        let primaryHeight = state.canDisplayInline && inlinePinnedFrame == nil ? size.height : state.primaryHeight
        append(primaryView, primaryHeight)
        let searchController = searchController.flatMap { $0.documentRowKey.isEmpty ? nil : $0 }
        if let searchController {
            let slot = ChatHeaderDocumentSlot(key: searchController.documentRowKey, kind: "search", tags: searchController.documentTagsKey, height: primaryHeight)
            slots.append(slot)
            searchController.updateLayout(size: NSMakeSize(size.width, primaryHeight), transition: transition)
        }
        append(thirdView, state.thirdHeight)
        append(fourthView, state.fourthHeight)

        var inlineSlot: ChatHeaderDocumentSlot?
        if let inlineView, let inlineFrame {
            inlineSlot = documentSlot(inlineView, height: inlineFrame.height)
            inlineView.updateLayout(size: inlineFrame.size, transition: transition)
        }
        let motion = ChatHeaderLoomMotion.named(transition)
        let stack = ChatHeaderDocumentStack(slots, frame: size.height > 0 ? stackFrame : nil, motion: motion, animated: documentAnimated)
        let inline = ChatHeaderDocumentInline(inlineSlot, frame: inlineFrame, motion: motion, animated: documentAnimated)
        document.update(stack: stack, inline: inline, preserveMotion: true)
        hasLayout = true
    }
}

public struct ChatSearchInteractions {
    public let jump:(Message)->Void
    public let calendarAction:(Date)->Void
    public let cancel:()->Void
    public let searchRequest:(String, PeerId?, SearchMessagesState?, [EmojiTag]) -> Signal<([Message], SearchMessagesState?, Int32), NoError>

    public init(jump: @escaping (Message) -> Void, calendarAction: @escaping (Date) -> Void, cancel: @escaping () -> Void, searchRequest: @escaping (String, PeerId?, SearchMessagesState?, [EmojiTag]) -> Signal<([Message], SearchMessagesState?, Int32), NoError>) {
        self.jump = jump
        self.calendarAction = calendarAction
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
