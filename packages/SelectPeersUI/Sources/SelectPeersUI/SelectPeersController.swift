import Cocoa
import FoundationUtils
import IdentifiedEquatable
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import TelegramTheme
import TelegramContext
import TelegramUtils
import HiddenChatHooks
import InputDataUI
import BasicAlerts
import TelegramIconsTheme

public enum SelectPeerEntryStableId : ValueEquatable, Hashable {
    case search
    case peerId(PeerId, Int32)
    case searchEmpty
    case requirements
    case separator(Int32)
    case inviteLink(Int)
    case botRequestEmpty

    public func isValueEqual(to rhs: SelectPeerEntryStableId) -> Bool {
        switch (self, rhs) {
        case (.search, .search), (.searchEmpty, .searchEmpty), (.requirements, .requirements), (.botRequestEmpty, .botRequestEmpty):
            return true
        case let (.peerId(lhsPeerId, lhsIndex), .peerId(rhsPeerId, rhsIndex)):
            return lhsPeerId == rhsPeerId && lhsIndex == rhsIndex
        case let (.separator(lhsIndex), .separator(rhsIndex)):
            return lhsIndex == rhsIndex
        case let (.inviteLink(lhsIndex), .inviteLink(rhsIndex)):
            return lhsIndex == rhsIndex
        default:
            return false
        }
    }
}

public enum SelectPeerEntry : ValueEquatable, ValueComparable, Identifiable {
    case peer(SelectPeerValue, Int32, Bool)
    case searchEmpty(SelectPeersTheme, CGImage)
    case botRequestEmpty(requirements: NSAttributedString, button: String, create: (() -> Void)?)
    case separator(Int32, SelectPeersTheme, String)
    case actionButton(String, CGImage, Int, SelectPeersTheme, (Int)->Void, Bool, NSColor)
    case requirements(NSAttributedString)
    case search(SelectPeersTheme)
    public var stableId: SelectPeerEntryStableId {
        switch self {
        case .searchEmpty:
            return .searchEmpty
        case .requirements:
            return .requirements
        case .search:
            return .search
        case .botRequestEmpty:
            return .botRequestEmpty
        case .separator(let index, _, _):
            return .separator(index)
        case let .peer(peer, index, _):
            return .peerId(peer.peer.id, index)
        case let .actionButton(_, _, index, _, _, _, _):
            return .inviteLink(index)
        }
    }
    
    public func isValueEqual(to rhs: SelectPeerEntry) -> Bool {
        let lhs = self
        switch lhs {
        case let .searchEmpty(theme, _):
            if case .searchEmpty(theme, _) = rhs {
                return true
            } else {
                return false
            }
        case let .botRequestEmpty(requirements, button, _):
            if case let .botRequestEmpty(otherRequirements, otherButton, _) = rhs {
                return requirements.isEqual(to: otherRequirements) && button == otherButton
            } else {
                return false
            }
        case let .requirements(string):
            if case .requirements(string) = rhs {
                return true
            } else {
                return false
            }
        case let .separator(index, customTheme, text):
            if case .separator(index, customTheme, text) = rhs {
                return true
            } else {
                return false
            }
        case let .actionButton(text, image, index, customTheme, _, _, _):
            if case .actionButton(text, image, index, customTheme, _, _, _) = rhs {
                return true
            } else {
                return false
            }
        case let .search(theme):
            if case .search(theme) = rhs {
                return true
            } else {
                return false
            }
        case let .peer(peer, index, enabled):
            switch rhs {
            case .peer(peer, index, enabled):
                return true
            default:
                return false
            }
        }
    }

    public var index:Int32 {
        switch self {
        case .botRequestEmpty:
            return 0
        case .searchEmpty:
            return 1
        case .actionButton:
            return -1
        case .requirements:
            return -2
        case .search:
            return -3
        case .separator(let index, _, _):
            return index
        case .peer(_, let index, _):
            return index
        }
    }
    
    public func isValueLess(than rhs: SelectPeerEntry) -> Bool {
        return self.index < rhs.index
    }
}

private extension PeerIndexNameRepresentation {
    func isLessThan(other: PeerIndexNameRepresentation) -> ComparisonResult {
        switch self {
        case let .title(lhsTitle, _):
            switch other {
            case let .title(title, _):
                return lhsTitle.compare(title)
            case let .personName(_, last, _, _):
                let lastResult = lhsTitle.compare(last)
                if lastResult == .orderedSame {
                    return .orderedAscending
                } else {
                    return lastResult
                }
            }
        case let .personName(lhsFirst, lhsLast, _, _):
            switch other {
            case let .title(title, _):
                let lastResult = lhsFirst.compare(title)
                if lastResult == .orderedSame {
                    return .orderedDescending
                } else {
                    return lastResult
                }
            case let .personName(first, last, _, _):
                let lastResult = lhsLast.compare(last)

                if lastResult == .orderedSame {
                    let f = lhsFirst.prefix(1)
                    if let character = f.first {
                        let characterString = String(character)
                        let scalars = characterString.unicodeScalars

                        if !CharacterSet.letters.contains(scalars[scalars.startIndex]) {
                            return .orderedDescending
                        }
                    }
                    return lhsFirst.compare(first)
                } else {
                    return lastResult
                }
            }
        }
    }
}

private func isPeerLess(_ lhs: Peer, _ rhs: Peer) -> Bool {
    return lhs.indexName.isLessThan(other: rhs.indexName) == .orderedAscending
}

public struct TemporaryPeer {
    public let peer:Peer
    public let presence:PeerPresence?
}

public struct SelectPeersTheme: ValueEquatable {
    public let backgroundColor: NSColor
    public let grayBackground: NSColor
    public let highlightColor: NSColor
    public let borderColor: NSColor
    public let accentColor: NSColor
    public let textColor: NSColor
    public let grayTextColor: NSColor
    public let underSelectedColor: NSColor
    public let accentSelectColor: NSColor
    public let redColor: NSColor
    public let appearance: NSAppearance

    public init(backgroundColor: NSColor = theme.colors.background,
                grayBackground: NSColor = theme.colors.grayBackground,
                highlightColor: NSColor = theme.colors.grayHighlight,
                borderColor: NSColor = theme.colors.border,
                accentColor: NSColor = theme.colors.accent,
                textColor: NSColor = theme.colors.text,
                grayTextColor: NSColor = theme.colors.grayText,
                underSelectedColor: NSColor = theme.colors.underSelectedColor,
                accentSelectColor: NSColor = theme.colors.accentSelect,
                redColor: NSColor = theme.colors.redUI,
                appearance: NSAppearance = theme.colors.appearance) {
        self.backgroundColor = backgroundColor
        self.grayBackground = grayBackground
        self.highlightColor = highlightColor
        self.borderColor = borderColor
        self.accentColor = accentColor
        self.textColor = textColor
        self.grayTextColor = grayTextColor
        self.underSelectedColor = underSelectedColor
        self.accentSelectColor = accentSelectColor
        self.redColor = redColor
        self.appearance = appearance
    }

    public static func initialize(_ presentation: TelegramPresentationTheme) -> SelectPeersTheme {
        return SelectPeersTheme(backgroundColor: presentation.colors.background,
                                grayBackground: presentation.colors.grayBackground,
                                highlightColor: presentation.colors.grayHighlight,
                                borderColor: presentation.colors.border,
                                accentColor: presentation.colors.accent,
                                textColor: presentation.colors.text,
                                grayTextColor: presentation.colors.grayText,
                                underSelectedColor: presentation.colors.underSelectedColor,
                                accentSelectColor: presentation.colors.accentSelect,
                                redColor: presentation.colors.redUI,
                                appearance: presentation.colors.appearance)
    }

    public func isValueEqual(to rhs: SelectPeersTheme) -> Bool {
        return self.backgroundColor == rhs.backgroundColor
            && self.grayBackground == rhs.grayBackground
            && self.highlightColor == rhs.highlightColor
            && self.borderColor == rhs.borderColor
            && self.accentColor == rhs.accentColor
            && self.textColor == rhs.textColor
            && self.grayTextColor == rhs.grayTextColor
            && self.underSelectedColor == rhs.underSelectedColor
            && self.accentSelectColor == rhs.accentSelectColor
            && self.redColor == rhs.redColor
            && self.appearance == rhs.appearance
    }
}

public struct SelectPeerRightActions: ValueEquatable {
    public func isValueEqual(to rhs: SelectPeerRightActions) -> Bool {
        return self.actions == rhs.actions
    }

    public struct RightAction: ValueEquatable {
        public var icon: CGImage
        public var index: Int
        public var accessibilityLabel: String?
        public init(icon: CGImage, index: Int, accessibilityLabel: String? = nil) {
            self.icon = icon
            self.index = index
            self.accessibilityLabel = accessibilityLabel
        }
        public func isValueEqual(to rhs: RightAction) -> Bool {
            return self.icon == rhs.icon && self.index == rhs.index && self.accessibilityLabel == rhs.accessibilityLabel
        }
    }
    public var actions: [RightAction] = []
    public var callback: (PeerId, Int) -> Void = { _, _ in }
    public init(actions: [RightAction] = [], callback: @escaping (PeerId, Int) -> Void = { _, _ in }) {
        self.actions = actions
        self.callback = callback
    }
}

public struct SelectPeerValue : ValueEquatable {
    
    
    public let peer: Peer
    public let presence: PeerPresence?
    public let subscribers: Int?
    public let customTheme: SelectPeersTheme?
    public let ignoreStatus: Bool
    public let isLookSavedMessage: Bool
    public let savedStatus: String?
    public let selectLeft: Bool
    public let passLeftAction: Bool
    public let rightActions:SelectPeerRightActions
    public init(peer: Peer, presence: PeerPresence?, subscribers: Int?, customTheme: SelectPeersTheme? = nil, ignoreStatus: Bool = false, isLookSavedMessage: Bool = true, savedStatus: String? = nil, selectLeft: Bool = false, passLeftAction: Bool = false, rightActions:SelectPeerRightActions = .init()) {
        self.peer = peer
        self.presence = presence
        self.subscribers = subscribers
        self.customTheme = customTheme
        self.ignoreStatus = ignoreStatus
        self.isLookSavedMessage = isLookSavedMessage
        self.savedStatus = savedStatus
        self.selectLeft = selectLeft
        self.passLeftAction = passLeftAction
        self.rightActions = rightActions
    }
    
    public func isValueEqual(to rhs: SelectPeerValue) -> Bool {
        let lhs = self
        if !lhs.peer.isEqual(rhs.peer) {
            return false
        }
        if let lhsPresence = lhs.presence, let rhsPresence = rhs.presence {
            if !lhsPresence.isEqual(to: rhsPresence) {
                return false
            }
        } else if (lhs.presence != nil) != (rhs.presence != nil) {
            return false
        }
        if lhs.ignoreStatus != rhs.ignoreStatus {
            return false
        }
        
        if lhs.subscribers != rhs.subscribers {
            return false
        }
        if lhs.customTheme != rhs.customTheme {
            return false
        }
        if lhs.savedStatus != rhs.savedStatus {
            return false
        }
        if lhs.isLookSavedMessage != rhs.isLookSavedMessage {
            return false
        }
        if lhs.selectLeft != rhs.selectLeft {
            return false
        }
        if lhs.passLeftAction != rhs.passLeftAction {
            return false
        }
        if lhs.rightActions != rhs.rightActions {
            return false
        }
        return true
    }
    
    func presenceStatus(_ account: Account) -> (text: String, color: NSColor)? {
        guard let presence = presence as? TelegramUserPresence else { return nil }
        let serverTime = account.network.globalTime
        let difference = serverTime > 0 ? floor(serverTime - Date().timeIntervalSince1970) : 0
        let timestamp = CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970
        let colors = customTheme.map { UserPresenceColors(grayTextColor: $0.grayTextColor, accentColor: $0.accentColor) }
        let (text, _, color) = userPresenceText(presence, timeDifference: difference, relativeTo: Int32(timestamp), customTheme: colors)
        return (text, color)
    }
}

private func entriesForView(_ view: EngineContactList, accountPeer: Peer?, searchPeers:[PeerId], searchView:MultiplePeersView, recentPeers: RecentPeers? = nil, excludeIds:[PeerId] = [], blocks: [SelectPeersBlock] = [], defaultSelected: [PeerId] = [], linkInvation: ((Int)->Void)? = nil, theme: SelectPeersTheme, additionTopItem: SelectPeers_AdditionTopItem? = nil, isLookSavedMessage: Bool = true, savedStatus: String? = nil, excludeBots: Bool, visibility: FeatureHiddenChatsVisibility) -> [SelectPeerEntry] {
    var entries: [SelectPeerEntry] = []
    
    if let linkInvation = linkInvation {
        let icon = TelegramThemeHooks.shared.image(.iconInviteViaLink).precomposed(theme.accentColor, flipVertical: true)
        entries.append(SelectPeerEntry.actionButton(L.peerSelect.inviteViaLink, icon, 0, theme, linkInvation, true, theme.accentColor))
    }
    if let item = additionTopItem {
        entries.append(SelectPeerEntry.actionButton(item.title, item.icon, 0, theme, { _ in
            item.callback()
        }, false, item.color))
    }
        
    var index:Int32 = 0
    
    if let accountPeer = accountPeer {
        let isVisible: (Peer) -> Bool = { !$0.isDeleted && (!excludeBots || !$0.isBot) }
        let searchPeers = searchView.peers.map { $0.value }.filter(isVisible).sorted(by: isPeerLess)
        var peers = view.peers.map { $0._asPeer() }.filter { isVisible($0) && visibility.allowsActivity(from: $0.id) }.sorted(by: isPeerLess)
        
        let allPeers = peers + [accountPeer]

        
        var isset:[PeerId:PeerId] = [:]
        for peer in searchPeers {
            if isset[peer.id] == nil {
                isset[peer.id] = peer.id
                if let peer = peer as? TelegramUser, let botInfo = peer.botInfo {
                    if !botInfo.flags.contains(.worksWithGroups) {
                        continue
                    }
                }
                
                entries.append(.peer(SelectPeerValue(peer: peer, presence: searchView.presences[peer.id], subscribers: nil, customTheme: theme, isLookSavedMessage: isLookSavedMessage, savedStatus: savedStatus), index, !excludeIds.contains(peer.id)))
                index += 1
            }
        }
        
        if !blocks.isEmpty {
            for block in blocks {
                let found = allPeers.filter({ block.peerIds.contains($0.id) })
                if !found.isEmpty {
                    entries.append(.separator(index, theme, block.separator))
                    index += 1
                    for peer in found {
                        if isset[peer.id] == nil {
                            isset[peer.id] = peer.id
                            entries.append(.peer(SelectPeerValue(peer: peer, presence: view.presences[peer.id]?._asPresence(), subscribers: nil, customTheme: theme, isLookSavedMessage: isLookSavedMessage, savedStatus: savedStatus), index, !excludeIds.contains(peer.id)))
                            index += 1
                        }
                    }
                }
            }
        }
        
        if !defaultSelected.isEmpty {
            let found = peers.filter({ defaultSelected.contains($0.id) })
            for peer in found {
                if isset[peer.id] == nil {
                    isset[peer.id] = peer.id
                    entries.append(.peer(SelectPeerValue(peer: peer, presence: view.presences[peer.id]?._asPresence(), subscribers: nil, customTheme: theme, isLookSavedMessage: isLookSavedMessage, savedStatus: savedStatus), index, !excludeIds.contains(peer.id)))
                    index += 1
                }
            }
        }
        
        if let recentPeers = recentPeers {
            switch recentPeers {
            case let .peers(recent):
                let recent = recent.filter({
                    isset[$0.id] == nil && (!excludeBots || isVisible($0)) && visibility.allowsActivity(from: $0.id)
                })
                if !recent.isEmpty {
                    entries.append(.separator(index, theme, L.selectPeers.frequent))
                    for peer in recent {
                        if !peer.isEqual(accountPeer) {
                            isset[peer.id] = peer.id
                            entries.append(.peer(SelectPeerValue(peer: peer, presence: view.presences[peer.id]?._asPresence(), subscribers: nil, customTheme: theme, isLookSavedMessage: isLookSavedMessage, savedStatus: savedStatus), index, !excludeIds.contains(peer.id)))
                            index += 1
                        }
                    }
                    peers = peers.filter({
                        isset[$0.id] == nil
                    })
                    if !peers.isEmpty {
                        entries.append(.separator(index, theme, L.selectPeers.contacts))
                    }
                }
            default:
                break
            }
        }
        
        for peer in peers {
            if !peer.isEqual(accountPeer), isset[peer.id] == nil {
                isset[peer.id] = peer.id
                if let peer = peer as? TelegramUser, let botInfo = peer.botInfo {
                    if !botInfo.flags.contains(.worksWithGroups) {
                        continue
                    }
                }
                
                entries.append(.peer(SelectPeerValue(peer: peer, presence: view.presences[peer.id]?._asPresence(), subscribers: nil, customTheme: theme, isLookSavedMessage: isLookSavedMessage, savedStatus: savedStatus), index, !excludeIds.contains(peer.id)))
                index += 1
            }
        }

    }
    
    if entries.isEmpty {
        entries.append(.searchEmpty(.init(), TelegramThemeHooks.shared.image(.iconEmptySearchResults).precomposed(theme.grayTextColor)))
    }
    
    return entries
}

private func searchEntriesForPeers(_ peers:[SelectPeerValue], _ global: [SelectPeerValue], account: Account, isLoading: Bool, customTheme: SelectPeersTheme, excludeIds:Set<PeerId> = Set()) -> [SelectPeerEntry] {
    var entries: [SelectPeerEntry] = []
    
    var excludeIds = excludeIds
    var index:Int32 = 0
    for peer in peers {
        if account.peerId != peer.peer.id {
            if let peer = peer.peer as? TelegramUser, let botInfo = peer.botInfo {
                if !botInfo.flags.contains(.worksWithGroups) {
                    continue
                }
            }
            
            entries.append(.peer(peer, index, !excludeIds.contains(peer.peer.id)))
            excludeIds.insert(peer.peer.id)
            index += 1
        }
    }
    
    if !global.isEmpty {
       
        let global = global.filter { peer in
            if account.peerId != peer.peer.id, !excludeIds.contains(peer.peer.id) {
                if let peer = peer.peer as? TelegramUser, let botInfo = peer.botInfo {
                    if !botInfo.flags.contains(.worksWithGroups) {
                        return false
                    }
                }
                return true
            } else {
                return false
            }
        }
        
        if !global.isEmpty {
            entries.append(.separator(index, customTheme, L.search.separatorGlobalPeers))
            index += 1
            
        }
        
        for peer in global {
            entries.append(.peer(peer, index, !excludeIds.contains(peer.peer.id)))
            excludeIds.insert(peer.peer.id)
            index += 1
        }
    }
    
    if entries.isEmpty && !isLoading {
        entries.append(.searchEmpty(customTheme, theme.icons.emptySearch))
    }
    
    return entries
}

public struct SelectPeerSettings: OptionSet {
    public var rawValue: UInt32
    
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
    
    
    public static let remote = SelectPeerSettings(rawValue: 1 << 1)
    public static let contacts = SelectPeerSettings(rawValue: 1 << 2)
    public static let groups = SelectPeerSettings(rawValue: 1 << 3)
    public static let excludeBots = SelectPeerSettings(rawValue: 1 << 4)
    public static let channels = SelectPeerSettings(rawValue: 1 << 5)
    public static let bots = SelectPeerSettings(rawValue: 1 << 6)
    public static let checkInvite = SelectPeerSettings(rawValue: 1 << 7)
    public static let botAdminChannels = SelectPeerSettings(rawValue: 1 << 8)
    
}

open class SelectPeersBehavior {
    public typealias CustomTheme = SelectPeersTheme
    public var contextMenuItems: ((Peer, @escaping () -> Void) -> Signal<[ContextMenuItem], NoError>)?
    open var result:[PeerId:TemporaryPeer] {
        return _peersResult.modify({$0})
    }
    
    fileprivate let _peersResult:Atomic<[PeerId:TemporaryPeer]> = Atomic(value: [:])
    
    open var participants:[PeerId:RenderedChannelParticipant] {
        return [:]
    }
    
    open var okTitle: String? {
        return nil
    }
    
    fileprivate let inSearchSelected:Atomic<[PeerId]> = Atomic(value:[])
    
    fileprivate let settings:SelectPeerSettings
    fileprivate let excludePeerIds:[PeerId]
    public let limit:Int32
    public let customTheme:()->SelectPeersTheme
    public init(settings:SelectPeerSettings = [.contacts, .remote], excludePeerIds:[PeerId] = [], limit: Int32 = INT32_MAX, customTheme: @escaping()->SelectPeersTheme = { SelectPeersTheme() }) {
        self.settings = settings
        self.excludePeerIds = excludePeerIds
        self.limit = limit
        self.customTheme = customTheme
    }
    
    open func limitReached() {
        NSSound.beep()
    }
    
    fileprivate var showsHiddenStrangers: Bool {
        return false
    }
    
    open func filterPeer(_ peer: Peer) -> Bool {
        
        if excludePeerIds.contains(peer.id) {
            return false
        }
        if settings.contains(.botAdminChannels) {
            guard let channel = peer as? TelegramChannel, case .broadcast = channel.info, channel.participationStatus == .member else {
                return false
            }
            return channel.hasPermission(.addAdmins)
        }
        if peer.isGroup || peer.isSupergroup || peer.isGigagroup {
            if settings.contains(.groups) {
                return !settings.contains(.checkInvite) || peer.canInviteUsers
            }
        }
        
        if peer.isUser, !peer.isBot {
            if settings.contains(.contacts) {
                return true
            }
            
        }
        if peer.isChannel {
            if settings.contains(.channels) {
                return !settings.contains(.checkInvite) || peer.canInviteUsers
            }
        }
        if peer.isBot {
            if settings.contains(.bots) {
                return true
            }
        }
        return false
    }
    
    open func makeEntries(_ peers: [Peer], _ presence: [PeerId: PeerPresence], isSearch: Bool) -> [SelectPeerEntry] {
        var entries: [SelectPeerEntry] = []
       
        var index:Int32 = 0
        for value in peers {
            if filterPeer(value) {
                entries.append(.peer(SelectPeerValue(peer: value, presence: presence[value.id], subscribers: nil, ignoreStatus: true), index, true))
                index += 1
            }
        }
        
        if entries.isEmpty {
            entries.append(.searchEmpty(.init(), theme.icons.emptySearch))
        }
        return entries
    }
    
    
    open func start(context: any AccountContextProtocol, search:Signal<SearchState, NoError>, linkInvation: ((Int)->Void)? = nil) -> Signal<([SelectPeerEntry], Bool), NoError> {
        return .complete()
    }

}



public class SelectGroupMembersBehavior : SelectPeersBehavior {
    fileprivate let peerId:PeerId
    private let _renderedResult:Atomic<[PeerId:RenderedChannelParticipant]> = Atomic(value: [:])
    public override var participants:[PeerId:RenderedChannelParticipant] {
        return _renderedResult.modify({$0})
    }
    
    public init(peerId:PeerId, limit: Int32 = .max, settings: SelectPeerSettings = [.remote]) {
        self.peerId = peerId
        super.init(settings: settings, limit: limit)
    }
    
    open override func start(context: any AccountContextProtocol, search: Signal<SearchState, NoError>, linkInvation: ((Int)->Void)? = nil) -> Signal<([SelectPeerEntry], Bool), NoError> {
        let peerId = self.peerId
        let _renderedResult = self._renderedResult
        let account = context.account

        let previousSearch =  Atomic<String?>(value: nil)
        
        return search |> map { SearchState(state: .Focus, request: $0.request) } |> distinctUntilChanged |> mapToSignal { search -> Signal<([SelectPeerEntry], Bool), NoError>  in
            
            let participantsPromise: Promise<[RenderedChannelParticipant]> = Promise()
            
            
            let viewKey = PostboxViewKey.peer(peerId: peerId, components: .all)
            
            participantsPromise.set(account.postbox.combinedView(keys: [viewKey]) |> map { combinedView in
                let peerView = combinedView.views[viewKey] as? PeerView
                
                if let peerView = peerView {
                    if let cachedData = peerView.cachedData as? CachedGroupData, let participants = cachedData.participants {
                        
                        var creatorPeer: Peer?
                        for participant in participants.participants {
                            if let peer = peerView.peers[participant.peerId] {
                                switch participant {
                                case .creator:
                                    creatorPeer = peer
                                default:
                                    break
                                }
                            }
                        }
                        guard let creator = creatorPeer else {
                            return []
                        }
                        
                        return participants.participants.compactMap { participant in
                            
                            if let peer = peerView.peers[participant.peerId] {
                                
                                let rendered: RenderedChannelParticipant
                                
                                switch participant {
                                case .creator:
                                    rendered = RenderedChannelParticipant(participant: .creator(id: peer.id, adminInfo: nil, rank: nil), peer: .init(peer))
                                case .admin:
                                    var peers: [PeerId: EnginePeer] = [:]
                                    peers[creator.id] = .init(creator)
                                    peers[peer.id] = .init(peer)
                                    rendered = RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: .internal_groupSpecific), promotedBy: creator.id, canBeEditedByAccountPeer: creator.id == account.peerId), banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(peer), peers: peers)
                                case .member:
                                    var peers: [PeerId: EnginePeer] = [:]
                                    peers[creator.id] = .init(creator)
                                    peers[peer.id] = .init(peer)
                                    rendered = RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(peer), peers: peers)
                                }
                                
                                if search.request.isEmpty {
                                    return rendered
                                } else {
                                    let found = !rendered.peer._asPeer().displayTitle.lowercased().components(separatedBy: " ").filter {$0.hasPrefix(search.request.lowercased())}.isEmpty
                                    if found {
                                        return rendered
                                    } else {
                                        return nil
                                    }
                                }
                            } else {
                                return nil
                            }
                        }
                        
                    }
                }
                return []
            })
            
            return participantsPromise.get() |> map { participants in
                _ = _renderedResult.swap(participants.toDictionary(with: { $0.peer.id }))
                let updatedSearch = previousSearch.swap(search.request) != search.request
                return (channelMembersEntries(participants, users: [], remote: [], account: account, isLoading: false), updatedSearch)
            }
        }
    }
    
    deinit {
        _ = _renderedResult.swap([:])
        
    }
}

public class SelectChannelMembersBehavior : SelectPeersBehavior {
    fileprivate let peerId:PeerId
    private let _renderedResult:Atomic<[PeerId:RenderedChannelParticipant]> = Atomic(value: [:])
    private let peerChannelMemberContextsManager: PeerChannelMemberCategoriesContextsManager
    private let loadDisposable = MetaDisposable()
    public var additionTopItem:SelectPeers_AdditionTopItem?

    public override var participants:[PeerId:RenderedChannelParticipant] {
        return _renderedResult.modify({$0})
    }

    public init(peerId:PeerId, peerChannelMemberContextsManager: PeerChannelMemberCategoriesContextsManager, limit: Int32 = .max, settings: SelectPeerSettings = [.remote], additionTopItem:SelectPeers_AdditionTopItem? = nil) {
        self.peerId = peerId
        self.peerChannelMemberContextsManager = peerChannelMemberContextsManager
        self.additionTopItem = additionTopItem
        super.init(settings: settings, limit: limit)
    }
    
    fileprivate override var showsHiddenStrangers: Bool {
        return true
    }
    
    public override func start(context: any AccountContextProtocol, search: Signal<SearchState, NoError>, linkInvation: ((Int)->Void)? = nil) -> Signal<([SelectPeerEntry], Bool), NoError> {
        let peerId = self.peerId
        let _renderedResult = self._renderedResult
        let _peersResult = self._peersResult
        let settings = self.settings
        let loadDisposable = self.loadDisposable
        let account = context.account
        let peerChannelMemberContextsManager = self.peerChannelMemberContextsManager
        let previousSearch = Atomic<String?>(value: nil)
        let additionTopItem = self.additionTopItem

        return search |> mapToSignal { query -> Signal<SearchState, NoError> in
            if query.request.isEmpty {
                return .single(query)
            } else {
                return .single(query) |> delay(0.2, queue: .mainQueue())
            }
        } |> map { SearchState(state: .Focus, request: $0.request) } |> distinctUntilChanged |> mapToSignal { search -> Signal<([SelectPeerEntry], Bool), NoError> in
            
            let participantsPromise: Promise<[RenderedChannelParticipant]> = Promise()
            
            var isListLoading: Bool = false
            
            let value = peerChannelMemberContextsManager.recent(peerId: peerId, searchQuery: search.request.isEmpty ? nil : search.request, requestUpdate: true, updated: { state in
                
                let applyList: Bool
                
                if case .loading = state.loadingState {
                    isListLoading = true
                    applyList = search.request.isEmpty
                } else {
                    applyList = true
                    isListLoading = false
                }
                if applyList {
                    participantsPromise.set(.single(state.list))
                    _ = _renderedResult.swap(state.list.toDictionary(with: {$0.peer.id}))
                }
            })

            
            loadDisposable.set(value.0)

            let foundLocalPeers = account.postbox.searchContacts(query: search.request.lowercased())
            
            let foundRemotePeers:Signal<([Peer], [Peer], Bool), NoError> = context.engine.contacts.searchRemotePeers(query: search.request.lowercased()) |> map {($0.map { $0.peer._asPeer() }, $1.map { $0.peer._asPeer() }, false)}
            
            
            let contactsSearch: Signal<([TemporaryPeer], [TemporaryPeer], Bool), NoError>
            
            if settings.contains(.remote) {
                contactsSearch = combineLatest(foundLocalPeers |> map {$0.0}, foundRemotePeers) |> map { values -> ([Peer], [Peer], Bool) in
                    return (values.0 + values.1.0, values.1.1, values.1.2 && search.request.length >= 5)
                    }
                    |> mapToSignal { values -> Signal<([Peer], [Peer], MultiplePeersView, Bool), NoError> in
                        return account.postbox.multiplePeersView(values.0.map {$0.id}) |> take(1) |> map { views in
                            return (values.0, values.1, views, values.2)
                        }
                    }
                    |> map { value -> ([TemporaryPeer], [TemporaryPeer], Bool) in
                        
                        let hiddenChats = FeatureHiddenChatsHooks.context(for: account).current
                        let contacts = value.0.filter {($0.isUser || ($0.isBot && !settings.contains(.excludeBots))) && hiddenChats.allowsActivity(from: $0.id)}.map({TemporaryPeer(peer: $0, presence: value.2.presences[$0.id])})
                        let global = (value.0.filter { hiddenChats.showsAsStranger($0, query: search.request) } + value.1).filter {$0.isUser || ($0.isBot && !settings.contains(.excludeBots))}.map({TemporaryPeer(peer: $0, presence: hiddenChats.allowsActivity(from: $0.id) ? value.2.presences[$0.id] : nil)})
                        
                        let _ = _peersResult.swap((contacts + global).reduce([:], { current, peer in
                            var current = current
                            current[peer.peer.id] = peer
                            return current
                        }));
                        
                        return (contacts, global, value.3)
                    }
            } else {
                contactsSearch = .single(([], [], false))
            }
            
            
            if !search.request.isEmpty {
                return combineLatest(participantsPromise.get(), contactsSearch) |> map { participants, peers in
                    let updatedSearch = previousSearch.swap(search.request) != search.request
                    return (channelMembersEntries(participants, users: peers.0, remote: peers.1, account: account, isLoading: isListLoading && peers.2, additionTopItem: additionTopItem), updatedSearch)
                }
            } else {
                return participantsPromise.get() |> map { participants in
                    let updatedSearch = previousSearch.swap(search.request) != search.request
                    return (channelMembersEntries(participants, account: account, isLoading: isListLoading, additionTopItem: additionTopItem), updatedSearch)
                }
            }
        }
    }
    
    deinit {
        loadDisposable.dispose()
        _ = _renderedResult.swap([:])

    }
}

public class SelectChannelOwnerBehavior : SelectPeersBehavior {
    fileprivate let peerId: PeerId
    private let _renderedResult: Atomic<[PeerId:RenderedChannelParticipant]> = Atomic(value: [:])
    private let peerChannelMemberContextsManager: PeerChannelMemberCategoriesContextsManager
    private let adminsDisposable = MetaDisposable()
    private let membersDisposable = MetaDisposable()

    public override var participants: [PeerId:RenderedChannelParticipant] {
        return _renderedResult.modify({$0})
    }

    public init(peerId: PeerId, peerChannelMemberContextsManager: PeerChannelMemberCategoriesContextsManager, limit: Int32 = .max) {
        self.peerId = peerId
        self.peerChannelMemberContextsManager = peerChannelMemberContextsManager
        super.init(settings: [], limit: limit)
    }

    public override func start(context: any AccountContextProtocol, search: Signal<SearchState, NoError>, linkInvation: ((Int)->Void)? = nil) -> Signal<([SelectPeerEntry], Bool), NoError> {
        let peerId = self.peerId
        let _renderedResult = self._renderedResult
        let adminsDisposable = self.adminsDisposable
        let membersDisposable = self.membersDisposable
        let account = context.account
        let peerChannelMemberContextsManager = self.peerChannelMemberContextsManager
        let previousSearch = Atomic<String?>(value: nil)

        return search |> mapToSignal { query -> Signal<SearchState, NoError> in
            if query.request.isEmpty {
                return .single(query)
            } else {
                return .single(query) |> delay(0.2, queue: .mainQueue())
            }
        } |> map { SearchState(state: .Focus, request: $0.request) } |> distinctUntilChanged |> mapToSignal { search -> Signal<([SelectPeerEntry], Bool), NoError> in

            let adminsPromise: Promise<[RenderedChannelParticipant]> = Promise()
            let membersPromise: Promise<[RenderedChannelParticipant]> = Promise()

            var isAdminsLoading: Bool = false
            var isMembersLoading: Bool = false

            let adminsValue = peerChannelMemberContextsManager.admins(peerId: peerId, searchQuery: search.request.isEmpty ? nil : search.request, updated: { state in
                if case .loading = state.loadingState {
                    isAdminsLoading = true
                } else {
                    isAdminsLoading = false
                }
                adminsPromise.set(.single(state.list))
            })

            let membersValue = peerChannelMemberContextsManager.recent(peerId: peerId, searchQuery: search.request.isEmpty ? nil : search.request, requestUpdate: true, updated: { state in
                if case .loading = state.loadingState {
                    isMembersLoading = true
                } else {
                    isMembersLoading = false
                }
                membersPromise.set(.single(state.list))
            })

            adminsDisposable.set(adminsValue.0)
            membersDisposable.set(membersValue.0)

            return combineLatest(adminsPromise.get(), membersPromise.get()) |> map { admins, members in
                let updatedSearch = previousSearch.swap(search.request) != search.request
                var allParticipants = admins.toDictionary(with: { $0.peer.id })
                for member in members {
                    if allParticipants[member.peer.id] == nil {
                        allParticipants[member.peer.id] = member
                    }
                }
                _ = _renderedResult.swap(allParticipants)
                return (channelOwnerEntries(admins: admins, members: members, account: account, isLoading: isAdminsLoading || isMembersLoading), updatedSearch)
            }
        }
    }

    deinit {
        adminsDisposable.dispose()
        membersDisposable.dispose()
        _ = _renderedResult.swap([:])
    }
}

private func channelOwnerEntries(admins: [RenderedChannelParticipant], members: [RenderedChannelParticipant], account: Account, isLoading: Bool) -> [SelectPeerEntry] {
    var entries: [SelectPeerEntry] = []
    var peerIds: Set<PeerId> = Set()

    let filteredAdmins = admins.filter { participant in
        if account.peerId == participant.peer.id { return false }
        if case .creator = participant.participant { return false }
        if participant.peer._asPeer().isBot { return false }
        if peerIds.contains(participant.peer.id) { return false }
        peerIds.insert(participant.peer.id)
        return true
    }

    let filteredMembers = members.filter { participant in
        if account.peerId == participant.peer.id { return false }
        if participant.peer._asPeer().isBot { return false }
        if peerIds.contains(participant.peer.id) { return false }
        peerIds.insert(participant.peer.id)
        return true
    }

    var index: Int32 = 0

    if !filteredAdmins.isEmpty {
        entries.append(.separator(index, SelectPeersTheme(), L.admins.groupAdmins))
        index += 1
        for participant in filteredAdmins {
            entries.append(.peer(SelectPeerValue(peer: participant.peer._asPeer(), presence: participant.presences[participant.peer.id], subscribers: nil), index, true))
            index += 1
        }
    }

    if !filteredMembers.isEmpty {
        if !filteredAdmins.isEmpty {
            entries.append(.separator(index, SelectPeersTheme(), L.stats.groupMembersTitle))
            index += 1
        }
        for participant in filteredMembers {
            entries.append(.peer(SelectPeerValue(peer: participant.peer._asPeer(), presence: participant.presences[participant.peer.id], subscribers: nil), index, true))
            index += 1
        }
    }

    if entries.isEmpty && !isLoading {
        entries.append(.searchEmpty(.init(), theme.icons.emptySearch))
    }

    return entries
}

private func channelMembersEntries(_ participants:[RenderedChannelParticipant], users:[TemporaryPeer]? = nil, remote:[TemporaryPeer] = [], account: Account, isLoading: Bool, additionTopItem: SelectPeers_AdditionTopItem? = nil) -> [SelectPeerEntry] {
    var entries: [SelectPeerEntry] = []
    var peerIds:[PeerId:PeerId] = [:]
    
    if let item = additionTopItem {
        entries.append(SelectPeerEntry.actionButton(item.title, item.icon, 0, .initialize(theme), { _ in
            item.callback()
        }, false, item.color))
    }
    
    let participants = participants.filter({ participant -> Bool in
        let result = peerIds[participant.participant.peerId] == nil
        peerIds[participant.participant.peerId] = participant.participant.peerId
        return result
    })
    
    let users = users?.filter({ peer -> Bool in
        let result = peerIds[peer.peer.id] == nil
        peerIds[peer.peer.id] = peer.peer.id
        return result
    })
    let remote = remote.filter({ peer -> Bool in
        let result = peerIds[peer.peer.id] == nil
        peerIds[peer.peer.id] = peer.peer.id
        return result
    })
    
    var index:Int32 = 0
    if !participants.isEmpty {
        index += 1
        for participant in participants {
            if account.peerId != participant.peer.id {
                
                entries.append(.peer(SelectPeerValue(peer: participant.peer._asPeer(), presence: participant.presences[participant.peer.id], subscribers: nil), index, true))
                index += 1
            }
        }
    }
    if let users = users, !users.isEmpty {
        entries.append(.separator(index, SelectPeersTheme(), L.channel.selectPeersContacts))
        index += 1
        for peer in users {
            if account.peerId != peer.peer.id {
                
                entries.append(.peer(SelectPeerValue(peer: peer.peer, presence: peer.presence, subscribers: nil), index, true))
                index += 1
            }
        }
    }
    
    if !remote.isEmpty {
        entries.append(.separator(index, SelectPeersTheme(), L.channel.selectPeersGlobal))
        index += 1
        for peer in remote {
            if account.peerId != peer.peer.id {
                entries.append(.peer(SelectPeerValue(peer: peer.peer, presence: peer.presence, subscribers: nil), index, true))
                index += 1
            }
        }
    }
    
    if entries.isEmpty && !isLoading {
        entries.append(.searchEmpty(.init(), theme.icons.emptySearch))
    }
    
    return entries
}


open class SelectChatsBehavior: SelectPeersBehavior {
    

    
    public var premiumBlock: Bool
    public var miniappsBlock: Bool
    public var additionTopItem: SelectPeers_AdditionTopItem?
    public init(settings: SelectPeerSettings = [.contacts, .remote], excludePeerIds: [PeerId] = [], limit: Int32 = INT32_MAX, customTheme: @escaping () -> SelectPeersTheme = { SelectPeersTheme() }, premiumBlock: Bool = false, miniappsBlock: Bool = false, additionTopItem: SelectPeers_AdditionTopItem? = nil) {
        self.premiumBlock = premiumBlock
        self.miniappsBlock = miniappsBlock
        self.additionTopItem = additionTopItem
        super.init(settings: settings, excludePeerIds: excludePeerIds, limit: limit, customTheme: customTheme)
    }
    
    public func makeChatEntries(_ peers: [Peer], _ presence: [PeerId: PeerPresence], isSearch: Bool) -> [SelectPeerEntry] {
        var entries: [SelectPeerEntry] = []
       
        var index:Int32 = 0
        
        if let item = additionTopItem {
            entries.append(SelectPeerEntry.actionButton(item.title, item.icon, 0, customTheme(), { _ in
                item.callback()
            }, false, item.color))
        }

        if premiumBlock {
            entries.append(.separator(index, customTheme(), L.selectPeers.userTypes))
            index += 1

            entries.append(.peer(SelectPeerValue(peer: TelegramFilterCategory(category: .premiumUsers), presence: nil, subscribers: nil, ignoreStatus: true), index, true))
            index += 1
            
            entries.append(.separator(index, customTheme(), L.selectPeers.chats))
            index += 1

        }
        
        if miniappsBlock {
            entries.append(.separator(index, customTheme(), L.selectPeers.userTypes))
            index += 1

            entries.append(.peer(SelectPeerValue(peer: TelegramFilterCategory(category: .miniApps), presence: nil, subscribers: nil, ignoreStatus: true), index, true))
            index += 1
            
            entries.append(.separator(index, customTheme(), L.selectPeers.chats))
            index += 1

        }
        
        for value in peers {
            if filterPeer(value) {
                entries.append(.peer(SelectPeerValue(peer: value, presence: presence[value.id], subscribers: nil, ignoreStatus: true), index, true))
                index += 1
            }
        }
        
        if entries.isEmpty {
            entries.append(.searchEmpty(.init(), theme.icons.emptySearch))
        }
        return entries
    }
    
    public override func start(context: any AccountContextProtocol, search: Signal<SearchState, NoError>, linkInvation: ((Int)->Void)? = nil) -> Signal<([SelectPeerEntry], Bool), NoError> {
        
        let previousSearch = Atomic<String?>(value: nil)
        let account = context.account
        let makeEntries = self.makeChatEntries
        
        
        return search |> distinctUntilChanged |> mapToSignal { search -> Signal<([SelectPeerEntry], Bool), NoError> in
            
            if search.request.isEmpty {
                return account.viewTracker.tailChatListView(groupId: .root, count: 100) |> deliverOn(prepareQueue) |> mapToQueue {  value -> Signal<([SelectPeerEntry], Bool), NoError> in
                    var entries:[Peer] = []
                    
                    for entry in value.0.entries.reversed() {
                        switch entry {
                        case let .MessageEntry(data):
                            if let peer = data.renderedPeer.chatMainPeer {
                                entries.append(peer)
                            }
                        default:
                            break
                        }
                    }
                    
                    let updatedSearch = previousSearch.swap(search.request) != search.request
                    return .single((makeEntries(entries, [:], !search.request.isEmpty), updatedSearch))
                }
            } else {
                return account.postbox.searchPeers(query: search.request.lowercased()) |> map {
                    return $0.compactMap({$0.chatMainPeer})
                } |> deliverOn(prepareQueue) |> map { entries -> ([SelectPeerEntry], Bool) in
                    let updatedSearch = previousSearch.swap(search.request) != search.request
                    return (makeEntries(entries, [:], false), updatedSearch)
                }
            }
            
        }
    }
}

public final class SelectCommunityChatsBehavior: SelectPeersBehavior {
    public init(excludePeerIds: [PeerId] = [], limit: Int32 = INT32_MAX) {
        super.init(settings: [.groups, .channels], excludePeerIds: excludePeerIds, limit: limit)
    }

    public override func filterPeer(_ peer: Peer) -> Bool {
        return !excludePeerIds.contains(peer.id)
    }

    public override func start(context: any AccountContextProtocol, search: Signal<SearchState, NoError>, linkInvation: ((Int)->Void)? = nil) -> Signal<([SelectPeerEntry], Bool), NoError> {
        let previousSearch = Atomic<String?>(value: nil)
        let makeEntries = self.makeEntries
        return context.engine.peers.adminedPublicChannels(scope: .forCommunity)
        |> map { $0.map { $0.peer._asPeer() } }
        |> mapToSignal { peers -> Signal<([SelectPeerEntry], Bool), NoError> in
            return search |> distinctUntilChanged |> map { search -> ([SelectPeerEntry], Bool) in
                let query = search.request.lowercased()
                let filtered = query.isEmpty ? peers : peers.filter { $0.displayTitle.lowercased().contains(query) }
                let updatedSearch = previousSearch.swap(search.request) != search.request
                return (makeEntries(filtered, [:], !search.request.isEmpty), updatedSearch)
            }
        }
    }
}

public struct SelectPeersBlock {
    public let separator: String
    public let peerIds: [PeerId]

    public init(separator: String, peerIds: [PeerId]) {
        self.separator = separator
        self.peerIds = peerIds
    }
}

public struct SelectPeers_AdditionTopItem {
    public var title: String
    public var color: NSColor
    public var icon: CGImage
    public var callback:()->Void

    public init(title: String, color: NSColor, icon: CGImage, callback: @escaping()->Void) {
        self.title = title
        self.color = color
        self.icon = icon
        self.callback = callback
    }
}

public class SelectContactsBehavior : SelectPeersBehavior {
    
  
    
    fileprivate let index: PeerNameIndex = .lastNameFirst
    private var previousGlobal:Atomic<[SelectPeerValue]> = Atomic(value: [])
   
    public var defaultSelected: [PeerId] = []
    public var blocks: [SelectPeersBlock] = []
    public var additionTopItem:SelectPeers_AdditionTopItem?
    public let isLookSavedMessage: Bool
    public let savedStatus: String?
    
    public init(settings:SelectPeerSettings = [.contacts, .remote], excludePeerIds:[PeerId] = [], limit: Int32 = INT32_MAX, blocks: [SelectPeersBlock] = [], additionTopItem: SelectPeers_AdditionTopItem? = nil, defaultSelected: [PeerId] = [], customTheme: @escaping()->SelectPeersTheme = { SelectPeersTheme() }, isLookSavedMessage: Bool = true, savedStatus: String? = nil) {
        self.defaultSelected = defaultSelected
        self.blocks = blocks
        self.additionTopItem = additionTopItem
        self.isLookSavedMessage = isLookSavedMessage
        self.savedStatus = savedStatus
        super.init(settings: settings, excludePeerIds: excludePeerIds, limit: limit, customTheme: customTheme)
    }
    
    deinit {
        var bp:Int = 0
        bp += 1
        _ = previousGlobal.swap([])
    }
    
    fileprivate override var showsHiddenStrangers: Bool {
        return settings.contains(.remote)
    }
    
    public override func start(context: any AccountContextProtocol, search:Signal<SearchState, NoError>, linkInvation: ((Int)->Void)? = nil) -> Signal<([SelectPeerEntry], Bool), NoError> {
        
        let previousGlobal = self.previousGlobal
        let previousSearch = Atomic<String?>(value: nil)
        let account = context.account
        let theme = self.customTheme()
        let settings = self.settings
        let excludePeerIds = self.excludePeerIds
        let defaultSelected = self.defaultSelected
        let blocks = self.blocks
        let additionTopItem = self.additionTopItem
        let isLookSavedMessage = self.isLookSavedMessage
        let savedStatus = self.savedStatus
        
        return search |> mapToSignal { [weak self] search -> Signal<([SelectPeerEntry], Bool), NoError> in
            
            
            if search.request.isEmpty {
                let inSearch:[PeerId] = self?.inSearchSelected.modify({$0}) ?? []
                
                let accountPeer = context.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId)
                )
                
                return combineLatest(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true)), account.postbox.multiplePeersView(inSearch), accountPeer, context.engine.peers.recentPeers(), FeatureHiddenChatsHooks.context(for: account).visibility)
                    |> deliverOn(prepareQueue)
                    |> map { view, searchView, accountPeer, recentPeers, hiddenChats -> ([SelectPeerEntry], Bool) in
                        let updatedSearch = previousSearch.swap(search.request) != search.request
                        return (entriesForView(view, accountPeer: accountPeer?._asPeer(), searchPeers: inSearch, searchView: searchView, recentPeers: recentPeers, excludeIds: excludePeerIds, blocks: blocks, defaultSelected: defaultSelected, linkInvation: linkInvation, theme: theme, additionTopItem: additionTopItem, isLookSavedMessage: isLookSavedMessage, savedStatus: savedStatus, excludeBots: settings.contains(.excludeBots), visibility: hiddenChats), updatedSearch)
                }
                
            } else  {
                
                let foundLocalPeers = account.postbox.searchContacts(query: search.request.lowercased())
                let foundRemotePeers:Signal<([Peer], [Peer], Bool), NoError> = settings.contains(.remote) ? .single(([], [], true)) |> then (context.engine.contacts.searchRemotePeers(query: search.request.lowercased()) |> map {($0.map { $0.peer._asPeer() }, $1.map { $0.peer._asPeer() }, false)} ) : .single(([], [], false))
                
                return combineLatest(foundLocalPeers |> map {$0.0}, foundRemotePeers) |> map { values -> ([Peer], [Peer], Bool) in
                    return (uniquePeers(from: values.0), values.1.0 + values.1.1, values.1.2 && search.request.length >= 5)
                }
                    |> runOn(prepareQueue)
                    |> mapToSignal { values -> Signal<([SelectPeerEntry], Bool), NoError> in
                        var values = values
                        if settings.contains(.excludeBots) {
                            values.0 = values.0.filter { !$0.isBot }
                            values.1 = values.1.filter { !$0.isBot }
                        }
                        values.0 = values.0.filter {(!$0.isChannel || settings.contains(.channels)) && (settings.contains(.groups) || (!$0.isSupergroup && !$0.isGroup))}
                        values.1 = values.1.filter {(!$0.isChannel || settings.contains(.channels)) && (settings.contains(.groups) || (!$0.isSupergroup && !$0.isGroup))}
                        
                        let hiddenChats = FeatureHiddenChatsHooks.context(for: account).current
                        let showsPeer: (Peer) -> Bool = { peer in
                            return hiddenChats.allowsActivity(from: peer.id) || hiddenChats.showsAsStranger(peer, query: search.request)
                        }
                        let local = values.0.filter { !$0.isDeleted && hiddenChats.allowsActivity(from: $0.id) }
                        let global = values.1.filter { !$0.isDeleted && showsPeer($0) }
                        
                        return account.postbox.transaction { transaction -> [PeerId : PeerPresence] in
                            var presences: [PeerId : PeerPresence] = [:]
                            for peer in local {
                                if let presence = transaction.getPeerPresence(peerId: peer.id) {
                                    presences[peer.id] = presence
                                }
                            }
                            return presences
                            } |> map { presences -> ([SelectPeerEntry], Bool) in
                                let local:[SelectPeerValue] = local.map { peer in
                                    return SelectPeerValue(peer: peer, presence: presences[peer.id], subscribers: nil, customTheme: theme, isLookSavedMessage: isLookSavedMessage, savedStatus: savedStatus)
                                }
                                
                                var filteredLocal:[SelectPeerValue] = []
                                var excludeIds = Set<PeerId>()
                                for peer in local {
                                    if account.peerId != peer.peer.id {
                                        if let peer = peer.peer as? TelegramUser, let botInfo = peer.botInfo {
                                            if !botInfo.flags.contains(.worksWithGroups) {
                                                continue
                                            }
                                        }
                                        excludeIds.insert(peer.peer.id)
                                        filteredLocal.append(peer)
                                    }
                                }
                                
                                var global:[SelectPeerValue] = global.map { peer in
                                    return SelectPeerValue(peer: peer, presence: presences[peer.id], subscribers: nil, customTheme: theme, isLookSavedMessage: isLookSavedMessage, savedStatus: savedStatus)
                                }.filter { peer in
                                    if account.peerId != peer.peer.id, !excludeIds.contains(peer.peer.id) {
                                        if let peer = peer.peer as? TelegramUser, let botInfo = peer.botInfo {
                                            if !botInfo.flags.contains(.worksWithGroups) {
                                                return false
                                            }
                                        }
                                        return true
                                    } else {
                                        return false
                                    }
                                }
                                
                                
                                if !global.isEmpty {
                                    _ = previousGlobal.swap(global)
                                } else {
                                    global = previousGlobal.with { $0 }.filter { showsPeer($0.peer) }
                                }
                                let updatedSearch = previousSearch.swap(search.request) != search.request
                                return (searchEntriesForPeers(filteredLocal, global, account: account, isLoading: values.2, customTheme: theme), updatedSearch)
                        }
                }
            }
            
        }
        
    }
    
}

public func closeSelectModalPeers(in window: Window? = nil) {
    let target = window ?? InputDataUIHooks.shared.mainWindow()
    for case let modal as LoomModalController in activeModalControllers(for: target) where modal.screen.screenId == "app.peer_picker" {
        modal.close()
    }
}

public func selectModalPeers(window: Window, context: any AccountContextProtocol, title: String, status: String? = nil, settings: SelectPeerSettings = [.contacts, .remote], excludePeerIds: [PeerId] = [], limit: Int32 = INT_MAX, behavior: SelectPeersBehavior? = nil, confirmation: @escaping ([PeerId]) -> Signal<Bool, NoError> = { _ in return .single(true) }, linkInvation: ((Int) -> Void)? = nil, selectedPeerIds: Set<PeerId> = Set(), okTitle: String = translate(key: "Modal.OK", []), morphSource: (() -> NSView?)? = nil, preventsConcurrentConfirmation: Bool = false) -> Signal<[PeerId], NoError> {
    let resultPromise: Promise<[PeerId]> = Promise()
    let dismissed = DisposableSet()
    guard let modal = makeSelectPeersModalController(
        context: context,
        title: title,
        status: status,
        settings: settings,
        excludePeerIds: excludePeerIds,
        limit: limit,
        confirmation: confirmation,
        behavior: behavior,
        linkInvation: linkInvation,
        selectedPeerIds: selectedPeerIds,
        okTitle: okTitle,
        preventsConcurrentConfirmation: preventsConcurrentConfirmation,
        onResult: { peerIds in
            resultPromise.set(.single(peerIds))
        },
        onClose: {
            dismissed.dispose()
        }
    ) else {
        return .complete()
    }

    showModal(with: modal, for: window, morphSource: morphSource)

    let result = resultPromise.get() |> take(1)
    let previousDeinit = modal.onDeinit
    modal.onDeinit = {
        previousDeinit?()
        dismissed.dispose()
    }

    return Signal { subscriber in
        let disposable = result.start(next: { peerIds in
            subscriber.putNext(peerIds)
        }, completed: {
            subscriber.putCompletion()
        })
        dismissed.add(ActionDisposable {
            disposable.dispose()
            subscriber.putCompletion()
        })
        return disposable
    }
}

func hiddenChatsFiltered(_ behavior: SelectPeersBehavior, context: any AccountContextProtocol, search: Signal<SearchState, NoError>, linkInvation: ((Int)->Void)? = nil) -> Signal<([SelectPeerEntry], Bool), NoError> {
    let showsStrangers = behavior.showsHiddenStrangers
    let currentQuery = Atomic<String>(value: "")
    let signal = behavior.start(context: context, search: search |> map { state -> SearchState in
        _ = currentQuery.swap(state.request)
        return state
    }, linkInvation: linkInvation)
    return combineLatest(signal, FeatureHiddenChatsHooks.context(for: context.account).visibility) |> map { value, visibility in
        guard visibility.isPrivate || !visibility.hiddenPeerIds.isEmpty else {
            return value
        }
        let query = showsStrangers ? currentQuery.with { $0 } : ""
        let entries = value.0.filter { entry in
            if case let .peer(peer, _, _) = entry {
                return visibility.allowsActivity(from: peer.peer.id) || visibility.showsAsStranger(peer.peer, query: query)
            }
            return true
        }
        return (entries, value.1)
    }
}
