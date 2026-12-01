import Cocoa
import TGUIKit
import TelegramCore
import HiddenChats

import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import TelegramTheme
import TelegramContext
import TelegramUtils
import GeneralRows
import InputDataUI
import AlertsUI
import ShortPeerRow
import TelegramIconsTheme

public enum SelectPeerEntryStableId : Hashable {
    case search
    case peerId(PeerId, Int32)
    case searchEmpty
    case requirements
    case separator(Int32)
    case inviteLink(Int)
    case empty
}

public enum SelectPeerEntry : Comparable, Identifiable {
    case peer(SelectPeerValue, Int32, Bool)
    case searchEmpty(GeneralRowItem.Theme, CGImage)
    case empty(GeneralRowItem.Theme, InputDataEquatable?, (NSSize, AnyHashable)->TableRowItem)
    case separator(Int32, GeneralRowItem.Theme, String)
    case actionButton(String, CGImage, Int, GeneralRowItem.Theme, (Int)->Void, Bool, NSColor)
    case requirements(NSAttributedString)
    case search(GeneralRowItem.Theme)
    public var stableId: SelectPeerEntryStableId {
        switch self {
        case .searchEmpty:
            return .searchEmpty
        case .requirements:
            return .requirements
        case .search:
            return .search
        case .empty:
            return .empty
        case .separator(let index, _, _):
            return .separator(index)
        case let .peer(peer, index, _):
            return .peerId(peer.peer.id, index)
        case let .actionButton(_, _, index, _, _, _, _):
            return .inviteLink(index)
        }
    }
    
    public static func ==(lhs:SelectPeerEntry, rhs:SelectPeerEntry) -> Bool {
        switch lhs {
        case let .searchEmpty(theme, _):
            if case .searchEmpty(theme, _) = rhs {
                return true
            } else {
                return false
            }
        case let .empty(theme, equatable, _):
            if case .empty(theme, equatable, _) = rhs {
                return true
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
        case .empty:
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
    
    public static func <(lhs:SelectPeerEntry, rhs:SelectPeerEntry) -> Bool {
       return lhs.index < rhs.index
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

public struct TemporaryPeer {
    public let peer:Peer
    public let presence:PeerPresence?
}

public func <(lhs:Peer, rhs:Peer) -> Bool {
    return lhs.indexName.isLessThan(other: rhs.indexName) == .orderedAscending
}

public struct SelectPeerValue : Equatable {
    
    
    public let peer: Peer
    public let presence: PeerPresence?
    public let subscribers: Int?
    public let customTheme: GeneralRowItem.Theme?
    public let ignoreStatus: Bool
    public let isLookSavedMessage: Bool
    public let savedStatus: String?
    public let selectLeft: Bool
    public let passLeftAction: Bool
    public let rightActions:ShortPeerRowItem.RightActions
    public init(peer: Peer, presence: PeerPresence?, subscribers: Int?, customTheme: GeneralRowItem.Theme? = nil, ignoreStatus: Bool = false, isLookSavedMessage: Bool = true, savedStatus: String? = nil, selectLeft: Bool = false, passLeftAction: Bool = false, rightActions:ShortPeerRowItem.RightActions = .init()) {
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
    
    public static func == (lhs: SelectPeerValue, rhs: SelectPeerValue) -> Bool {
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
    
    public func status(_ account: Account) -> (String?, NSColor) {
        
        let difference: TimeInterval
        if account.network.globalTime > 0 {
            difference =  floor(account.network.globalTime - Date().timeIntervalSince1970)
        } else {
            difference = 0
        }
        
        var color:NSColor = customTheme?.grayTextColor ?? theme.colors.grayText
        var string:String = strings().peerStatusLongTimeAgo
        
        if let count = subscribers, peer.isGroup || peer.isSupergroup {
            let countValue = strings().privacySettingsGroupMembersCountOther(count)
            string = countValue.replacingOccurrences(of: "\(count)", with: count.separatedNumber)
        } else if peer.isGroup || peer.isSupergroup || peer.isChannel {
            return (nil, color)
        } else if let presence = presence as? TelegramUserPresence {
            let timestamp = CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970
            (string, _, color) = stringAndActivityForUserPresence(presence, timeDifference: difference, relativeTo: Int32(timestamp), customTheme: customTheme)
        } else {
            if let addressName = peer.addressName {
                color = customTheme?.accentColor ?? theme.colors.accent
                string = "@\(addressName)"
            }
        }
        if peer.isBot {
            string = strings().presenceBot.lowercased()
            if let addressName = peer.addressName {
                color = customTheme?.accentColor ?? theme.colors.accent
                string = "@\(addressName)" + " (\(string))"
            }
        }
        if ignoreStatus {
            return (nil, customTheme?.grayTextColor ?? theme.colors.grayText)
        }
        return (string, color)
    }
}

private func entriesForView(_ view: EngineContactList, accountPeer: Peer?, searchPeers:[PeerId], searchView:MultiplePeersView, recentPeers: RecentPeers? = nil, excludeIds:[PeerId] = [], blocks: [SelectPeersBlock] = [], defaultSelected: [PeerId] = [], linkInvation: ((Int)->Void)? = nil, theme: GeneralRowItem.Theme, additionTopItem: SelectPeers_AdditionTopItem? = nil, isLookSavedMessage: Bool = true, savedStatus: String? = nil, excludeBots: Bool, visibility: HiddenChatsVisibility) -> [SelectPeerEntry] {
    var entries: [SelectPeerEntry] = []
    
    if let linkInvation = linkInvation {
        let icon = TelegramThemeHooks.shared.image(.iconInviteViaLink).precomposed(theme.accentColor, flipVertical: true)
        entries.append(SelectPeerEntry.actionButton(strings().peerSelectInviteViaLink, icon, 0, theme, linkInvation, true, theme.accentColor))
    }
    if let item = additionTopItem {
        entries.append(SelectPeerEntry.actionButton(item.title, item.icon, 0, theme, { _ in
            item.callback()
        }, false, item.color))
    }
        
    var index:Int32 = 0
    
    if let accountPeer = accountPeer {
        let isVisible: (Peer) -> Bool = { !$0.isDeleted && (!excludeBots || !$0.isBot) }
        let searchPeers = searchView.peers.map { $0.value }.filter(isVisible).sorted(by: <)
        var peers = view.peers.map { $0._asPeer() }.filter { isVisible($0) && visibility.allowsActivity(from: $0.id) }.sorted(by: <)
        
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
                    entries.append(.separator(index, theme, strings().selectPeersFrequent))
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
                        entries.append(.separator(index, theme, strings().selectPeersContacts))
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

private func searchEntriesForPeers(_ peers:[SelectPeerValue], _ global: [SelectPeerValue], account: Account, isLoading: Bool, customTheme: GeneralRowItem.Theme, excludeIds:Set<PeerId> = Set()) -> [SelectPeerEntry] {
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
            entries.append(.separator(index, customTheme, strings().searchSeparatorGlobalPeers))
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

private final class TokenizedRowItem: TableRowItem {
    public let tokenView: TokenizedView
    public let customTheme: GeneralRowItem.Theme
    fileprivate var _rowHeight: CGFloat
    public let topInset: CGFloat

    public init(_ initialSize: NSSize, stableId: AnyHashable, tokenView: TokenizedView, customTheme: GeneralRowItem.Theme, topInset: CGFloat = 10) {
        self.tokenView = tokenView
        self.customTheme = customTheme
        self.topInset = topInset
        self._rowHeight = tokenView.frame.height + topInset + 10
        super.init(initialSize, stableId: stableId)
    }

    public override var height: CGFloat { _rowHeight }
    public override func viewClass() -> AnyClass { TokenizedRowView.self }

    public override var accessibilityLabel: String? {
        return strings().voiceOverCommonSearch
    }
}

private final class TokenizedRowView: TableRowView, TokenizedProtocol {
    public override var backdorColor: NSColor {
        return (item as? TokenizedRowItem)?.customTheme.backgroundColor ?? super.backdorColor
    }

    public override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? TokenizedRowItem else { return }
        if item.tokenView.superview !== self {
            item.tokenView.removeFromSuperview()
            addSubview(item.tokenView)
        }
        item.tokenView.delegate = self
        item.tokenView.frame = NSMakeRect(10, item.topInset, frame.width - 20, item.tokenView.frame.height)
    }

    public override func layout() {
        super.layout()
        if let item = item as? TokenizedRowItem {
            item.tokenView.frame = NSMakeRect(10, item.topInset, frame.width - 20, item.tokenView.frame.height)
        }
    }

    public func tokenizedViewDidChangedHeight(_ view: TokenizedView, height: CGFloat, animated: Bool) {
        guard let item = item as? TokenizedRowItem else { return }
        item._rowHeight = height + item.topInset + 10
        if let table = item.table {
            table.noteHeightOfRow(item.index, animated)
        }
    }
}

fileprivate func prepareEntries(from:[SelectPeerEntry]?, to:[SelectPeerEntry], context: any AccountContextProtocol, initialSize:NSSize, animated:Bool, interactions:SelectPeerInteraction, singleAction:((Peer)->Void)? = nil, contextMenuItems: ((Peer, @escaping () -> Void) -> Signal<[ContextMenuItem], NoError>)? = nil, scroll: TableScrollState = .none(nil), tokenView: TokenizedView? = nil, customTheme: GeneralRowItem.Theme? = nil) -> Signal<TableUpdateTransition, NoError> {
    return Signal { subscriber in
        var cancelled = false
        
        func makeItem(_ entry: SelectPeerEntry) -> TableRowItem {
            var item:TableRowItem
            
            switch entry {
            case let .peer(peer, _, enabled):
                
                let interactionType:ShortPeerItemInteractionType
                if singleAction != nil {
                    interactionType = .plain
                } else {
                    interactionType = .selectable(interactions, side: peer.selectLeft ? .left : .right)
                }
                
                var (status, color) = peer.status(context.account)
                
                status = peer.peer.id == context.peerId ? peer.savedStatus ?? status : status
                color = peer.peer.id == context.peerId  && peer.savedStatus != nil ? theme.colors.grayText : color
                item = ShortPeerRowItem(initialSize, peer: peer.peer, account: context.account, context: context, stableId: entry.stableId, enabled: enabled, height: 42, photoSize: NSMakeSize(32, 32), titleStyle: ControlStyle(font: .medium(.title), foregroundColor: peer.customTheme?.textColor ?? theme.colors.text, highlightColor: .white), statusStyle: ControlStyle(foregroundColor: color), status: status, isLookSavedMessage: peer.isLookSavedMessage, drawLastSeparator: true, inset: NSEdgeInsets(left: 10, right:10), drawSeparatorIgnoringInset: true, interactionType:interactionType, action: {
                    if let singleAction = singleAction {
                        singleAction(peer.peer)
                    }
                }, contextMenuItems: {
                    return contextMenuItems?(peer.peer, interactions.close) ?? .single([])
                }, highlightVerified: true, customTheme: peer.customTheme, passLeftAction: peer.passLeftAction, rightActions: peer.rightActions)
            case let .searchEmpty(theme, icon):
                return SearchEmptyRowItem(initialSize, stableId: entry.stableId, icon: icon, customTheme: theme)
            case let .empty(_, _, callback):
                return callback(initialSize, entry.stableId)
            case let .separator(_, customTheme, text):
                return SeparatorRowItem(initialSize, entry.stableId, string: text.uppercased(), customTheme: customTheme)
            case let .actionButton(text, image, index, customTheme, action, close, color):
                let style = ControlStyle(font: .normal(.title), foregroundColor: color)
                return GeneralInteractedRowItem(initialSize, stableId: entry.stableId, name: text, nameStyle: style, type: .none, action: {
                    action(index)
                    if close {
                        interactions.close()
                    }
                }, drawCustomSeparator: false, thumb: GeneralThumbAdditional(thumb: image, textInset: 41), inset: NSEdgeInsetsMake(0, 6, 0, 0), customTheme: customTheme)
            case let .requirements(string):
                return GeneralTextRowItem(initialSize, stableId: entry.stableId, text: string, border: [.Top], inset: NSEdgeInsets(left: 10, right: 10, top: 0, bottom: 4))
            case .search:
                return TokenizedRowItem(initialSize, stableId: entry.stableId, tokenView: tokenView!, customTheme: customTheme ?? GeneralRowItem.Theme())
            }

            let _ = item.makeSize(initialSize.width)
            
            return item
        }
        

        
        if Thread.isMainThread {
            var initialIndex:Int = 0
            var height:CGFloat = 0
            var firstInsertion:[(Int, TableRowItem)] = []
            let entries = Array(to)
            
            let index:Int = 0
            
            for i in index ..< entries.count {
                let item = makeItem(to[i])
                height += item.height
                firstInsertion.append((i, item))
                if initialSize.height < height {
                    break
                }
            }
            
            
            initialIndex = firstInsertion.count
            subscriber.putNext(TableUpdateTransition(deleted: [], inserted: firstInsertion, updated: [], state: scroll))
            
            prepareQueue.async {
                if !cancelled {
                    
                    
                    var insertions:[(Int, TableRowItem)] = []
                    let updates:[(Int, TableRowItem)] = []
                    
                    for i in initialIndex ..< entries.count {
                        let item:TableRowItem
                        item = makeItem(to[i])
                        insertions.append((i, item))
                    }
                    
                    
                    subscriber.putNext(TableUpdateTransition(deleted: [], inserted: insertions, updated: updates, state: scroll))
                    subscriber.putCompletion()
                }
            }
        } else {
            let (deleted,inserted,updated) = proccessEntriesWithoutReverse(from, right: to, { entry -> TableRowItem in
                return makeItem(entry)
            })
            
            subscriber.putNext(TableUpdateTransition(deleted: deleted, inserted: inserted, updated:updated, animated:animated, state: scroll))
            subscriber.putCompletion()
        }
        
        return ActionDisposable {
            cancelled = true
        }
        
    }
    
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
    
}

open class SelectPeersBehavior {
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
    public let customTheme:()->GeneralRowItem.Theme
    public init(settings:SelectPeerSettings = [.contacts, .remote], excludePeerIds:[PeerId] = [], limit: Int32 = INT32_MAX, customTheme: @escaping()->GeneralRowItem.Theme = { GeneralRowItem.Theme() }) {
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
                        
                        let hiddenChats = HiddenChatsContext.context(for: account).current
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
        entries.append(.separator(index, GeneralRowItem.Theme(), strings().adminsGroupAdmins))
        index += 1
        for participant in filteredAdmins {
            entries.append(.peer(SelectPeerValue(peer: participant.peer._asPeer(), presence: participant.presences[participant.peer.id], subscribers: nil), index, true))
            index += 1
        }
    }

    if !filteredMembers.isEmpty {
        if !filteredAdmins.isEmpty {
            entries.append(.separator(index, GeneralRowItem.Theme(), strings().statsGroupMembersTitle))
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
        entries.append(.separator(index, GeneralRowItem.Theme(), strings().channelSelectPeersContacts))
        index += 1
        for peer in users {
            if account.peerId != peer.peer.id {
                
                entries.append(.peer(SelectPeerValue(peer: peer.peer, presence: peer.presence, subscribers: nil), index, true))
                index += 1
            }
        }
    }
    
    if !remote.isEmpty {
        entries.append(.separator(index, GeneralRowItem.Theme(), strings().channelSelectPeersGlobal))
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
    public init(settings: SelectPeerSettings = [.contacts, .remote], excludePeerIds: [PeerId] = [], limit: Int32 = INT32_MAX, customTheme: @escaping () -> GeneralRowItem.Theme = { GeneralRowItem.Theme() }, premiumBlock: Bool = false, miniappsBlock: Bool = false, additionTopItem: SelectPeers_AdditionTopItem? = nil) {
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
            entries.append(.separator(index, customTheme(), strings().selectPeersUserTypes))
            index += 1

            entries.append(.peer(SelectPeerValue(peer: TelegramFilterCategory(category: .premiumUsers), presence: nil, subscribers: nil, ignoreStatus: true), index, true))
            index += 1
            
            entries.append(.separator(index, customTheme(), strings().selectPeersChats))
            index += 1

        }
        
        if miniappsBlock {
            entries.append(.separator(index, customTheme(), strings().selectPeersUserTypes))
            index += 1

            entries.append(.peer(SelectPeerValue(peer: TelegramFilterCategory(category: .miniApps), presence: nil, subscribers: nil, ignoreStatus: true), index, true))
            index += 1
            
            entries.append(.separator(index, customTheme(), strings().selectPeersChats))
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
    
    public init(settings:SelectPeerSettings = [.contacts, .remote], excludePeerIds:[PeerId] = [], limit: Int32 = INT32_MAX, blocks: [SelectPeersBlock] = [], additionTopItem: SelectPeers_AdditionTopItem? = nil, defaultSelected: [PeerId] = [], customTheme: @escaping()->GeneralRowItem.Theme = { GeneralRowItem.Theme() }, isLookSavedMessage: Bool = true, savedStatus: String? = nil) {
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
                
                return combineLatest(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true)), account.postbox.multiplePeersView(inSearch), accountPeer, context.engine.peers.recentPeers(), HiddenChatsContext.context(for: account).visibility)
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
                        
                        let hiddenChats = HiddenChatsContext.context(for: account).current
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

public final class SelectPeersControllerView: View, TokenizedProtocol {
    public let tableView: TableView = TableView()
    public let tokenView: TokenizedView
    private let separatorView: View = View()
    private let containerView: View = View()

    public static let edgeInset: CGFloat = 20
    public static let topInset: CGFloat = 64
    public static let bottomInset: CGFloat = 20
    public static let containerCornerRadius: CGFloat = 16

    public required init(frame frameRect: NSRect) {
        let containerWidth = max(0, frameRect.width - 2 * Self.edgeInset)
        tokenView = TokenizedView(frame: NSMakeRect(0, 0, max(0, containerWidth - 20), 30), localizationFunc: { key in
            return translate(key: key, [])
        }, placeholderKey: "Compose.SelectGroupUsers.Placeholder")

        super.init(frame: frameRect)

        containerView.layer?.cornerRadius = Self.containerCornerRadius
        containerView.layer?.masksToBounds = true

        addSubview(containerView)
        containerView.addSubview(tableView)
        containerView.addSubview(tokenView)
        containerView.addSubview(separatorView)

        tokenView.delegate = self
        needsLayout = true
        updateLocalizationAndTheme(theme: theme)
    }

    public override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityChildren()
        }
        let ordered: [NSView] = [tokenView, tableView]
        let rest = containerView.subviews.filter { view in !ordered.contains(where: { $0 === view }) } + subviews.filter { $0 !== containerView }
        return NSAccessibility.unignoredChildren(from: ordered + rest)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = .clear
        containerView.backgroundColor = theme.colors.background
        separatorView.backgroundColor = theme.colors.border
    }

    public func tokenizedViewDidChangedHeight(_ view: TokenizedView, height: CGFloat, animated: Bool) {
        tokenView._change(pos: NSMakePoint(tokenView.frame.minX, 10), animated: animated)
        tableView.change(size: NSMakeSize(containerView.frame.width, max(0, containerView.frame.height - height - 20)), animated: animated)
        tableView.change(pos: NSMakePoint(0, height + 20), animated: animated)
        separatorView.change(pos: NSMakePoint(0, tokenView.frame.maxY + 10), animated: animated)
    }

    public override func layout() {
        super.layout()
        let edge = Self.edgeInset
        let topInset = Self.topInset
        let bottomInset = Self.bottomInset
        containerView.frame = NSMakeRect(edge, topInset, max(0, frame.width - 2 * edge), max(0, frame.height - topInset - bottomInset))
        tokenView.frame = NSMakeRect(0, 10, max(0, containerView.frame.width - 20), 30)
        tokenView.centerX()
        tableView.frame = NSMakeRect(0, 50, containerView.frame.width, max(0, containerView.frame.height - 50))
        separatorView.frame = NSMakeRect(0, tokenView.frame.maxY + 10, containerView.frame.width, .borderSize)
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

open class SelectPeersMainController<T,I,R>: GenericViewController<R> where R:NSView {
    public let onChange:Promise<T> = Promise()
    public let onComplete:Promise<T> = Promise()
    public let onCancel:Promise<Void> = Promise()
    public var previousResult:ComposeState<I>? = nil
    public func restart(with result:ComposeState<I>) {
        self.previousResult = result
    }
    
    public let titles:ComposeTitles
    fileprivate(set) var enableNext:Bool = true
    
    public override func getRightBarViewOnce() -> BarView {
        return TextButtonBarView(controller: self, text: titles.done, style: navigationButtonStyle)
    }
    
    public override func executeReturn() -> Void {
        onCancel.set(Signal<Void, NoError>.single(Void()))
        super.executeReturn()
    }
    
    public override func requestUpdateRightBar() {
        super.requestUpdateRightBar()
        rightBarView.style = navigationButtonStyle
    }

    public override func returnKeyAction() -> KeyHandlerResult {
         self.executeNext()
         return .invoked
    }

    public func nextEnabled(_ enable:Bool) {
        self.enableNext = enable
        rightBarView.isEnabled = enable
    }
    
    public func executeNext() -> Void {
        
    }
    
    public override var enableBack: Bool {
        return true
    }
    
    public override func loadView() {
        super.loadView()
        
        setCenterTitle(titles.center)
        
        self.rightBarView.set(handler:{ [weak self] _ in
            self?.executeNext()
        }, for: .Click)
    }
    
    public let context: any AccountContextProtocol
    
    public init(titles:ComposeTitles, context: any AccountContextProtocol) {
        self.titles = titles
        self.context = context
        super.init()
    }
    
}

public class SelectPeersController: SelectPeersMainController<[PeerId], Void, SelectPeersControllerView>, Notifable {

    public override var defaultBarTitle: String {
        return strings().telegramSelectPeersController
    }

    
    
    private let behavior:SelectContactsBehavior
    private let search:Promise<String> = Promise()
    private let disposable:MetaDisposable = MetaDisposable()
    public let interactions:SelectPeerInteraction = SelectPeerInteraction()
    private var previous:Atomic<[SelectPeerEntry]?> = Atomic(value:nil)
    private let tokenDisposable: MetaDisposable = MetaDisposable()
    private let isNewGroup: Bool
    private var limitsConfiguration: LimitsConfiguration? {
        didSet {
            if oldValue == nil {
                requestUpdateCenterBar()
                return
            }
            if let limitsConfiguration = limitsConfiguration {
                self.interactions.update({$0.withUpdateLimit(limitsConfiguration.maxGroupMemberCount)})
                if limitsConfiguration != oldValue  {
                    requestUpdateCenterBar()
                }
            }
        }
    }
    
    public func notify(with value: Any, oldValue: Any, animated: Bool) {
        if let value = value as? SelectPeerPresentation, let oldValue = oldValue as? SelectPeerPresentation {
            
            let added = value.selected.subtracting(oldValue.selected)
            let removed = oldValue.selected.subtracting(value.selected)
            
            if added.count == 0 && value.isLimitReached {
                alert(for: context.window, info: strings().composeCreateGroupLimitError)
            }
            
            let tokens = value.orderedSelected.filter { added.contains($0) }.map {
                return SearchToken(name: value.peers[$0]?.compactDisplayTitle ?? strings().peerDeletedUser, uniqueId: $0.toInt64())
            }
            genericView.tokenView.addTokens(tokens: tokens, animated: animated)
            
            let idsToRemove:[Int64] = removed.map {
                $0.toInt64()
            }
            genericView.tokenView.removeTokens(uniqueIds: idsToRemove, animated: animated)
            
            self.nextEnabled(!value.selected.isEmpty || isNewGroup)
            
            
            
            if let limits = limitsConfiguration {
                let attributed = NSMutableAttributedString()
                _ = attributed.append(string: strings().telegramSelectPeersController, color: theme.colors.text, font: .medium(.title))
                _ = attributed.append(string: "   ")
                _ = attributed.append(string: "\(interactions.presentation.selected.count.formattedWithSeparator)/\(limits.maxSupergroupMemberCount.formattedWithSeparator)", color: theme.colors.grayText, font: .normal(.title))
                self.centerBarView.text = attributed
                self.centerBarView.setAccessibilityLabel(strings().voiceOverSelectPeersCounter(strings().telegramSelectPeersController, interactions.presentation.selected.count.formattedWithSeparator, limits.maxSupergroupMemberCount.formattedWithSeparator))
            } else {
                self.centerBarView.setAccessibilityLabel(nil)
                setCenterTitle(defaultBarTitle)
            }
            
        }
    }
    
    public override func requestUpdateCenterBar() {
        notify(with: interactions.presentation, oldValue: interactions.presentation, animated: false)
    }
    
    public func isEqual(to other: Notifable) -> Bool {
        if  other is SelectPeersController {
            return true
        }
        return false
    }
    
    public override func returnKeyAction() -> KeyHandlerResult {
        return super.returnKeyAction()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        self.nextEnabled(false)
        

        let context = self.context
        let account = self.context.account
        let interactions = self.interactions
        let behavior = self.behavior
        
        interactions.add(observer: self)
        
        search.set(genericView.tokenView.textUpdater)
        
        tokenDisposable.set(genericView.tokenView.tokensUpdater.start(next: { tokens in
            let ids = Set(tokens.map({PeerId($0.uniqueId)}))
            let unselected = interactions.presentation.selected.symmetricDifference(ids)
            
            interactions.update( { unselected.reduce($0, { current, value in
                return current.deselect(peerId: value)
            })})
        }))
        
        let previous = self.previous
        let initialSize = atomicSize
        
        let limitsSignal:Signal<LimitsConfiguration?, NoError> = isNewGroup ? account.postbox.preferencesView(keys: [PreferencesKeys.limitsConfiguration]) |> map { values -> LimitsConfiguration? in
            return values.values[PreferencesKeys.limitsConfiguration]?.get(LimitsConfiguration.self)
        } : .single(nil)
        
        let first: Atomic<Bool> = Atomic(value: true)
        
        let transition = combineLatest(queue: prepareQueue, hiddenChatsFiltered(behavior, context: context, search: search.get() |> distinctUntilChanged |> map {SearchState(state: .None, request: $0)}), limitsSignal) |> mapToQueue { entries, limits -> Signal<(TableUpdateTransition, LimitsConfiguration?), NoError> in
            return prepareEntries(from: previous.swap(entries.0), to: entries.0, context: context, initialSize: initialSize.modify({$0}), animated: false, interactions: interactions, contextMenuItems: behavior.contextMenuItems, scroll: entries.1 ? .up(false) : .none(nil)) |> runOn(first.swap(false) ? .mainQueue() : prepareQueue) |> map { ($0, limits) }
        } |> deliverOnMainQueue
        
        disposable.set(transition.start(next: { [weak self] transition, limits in
            self?.readyOnce()
            self?.genericView.tableView.merge(with: transition)
            self?.limitsConfiguration = limits
        }))
    }
    
    
    
    public var tokenView:TokenizedView {
        return genericView.tokenView
    }
    
    
    public init(titles: ComposeTitles, context: any AccountContextProtocol, settings:SelectPeerSettings = [.contacts], excludePeerIds:[PeerId] = [], limit: Int32 = INT32_MAX, isNewGroup: Bool = false, selectedPeers:Set<PeerId> = Set()) {
        let behavior = SelectContactsBehavior(settings: settings, excludePeerIds: excludePeerIds, limit: limit)
        self.behavior = behavior
        self.isNewGroup = isNewGroup
        super.init(titles: titles, context: context)
        
        let peers = context.account.postbox.transaction { transaction in
            return selectedPeers.map {
                transaction.getPeer($0)
            }.compactMap { $0 }
        } |> deliverOnMainQueue
        
        _ = peers.start(next: { [weak self] peers in
            self?.interactions.update { state in
                var state = state
                for peer in peers  {
                    state = state.withToggledSelected(peer.id, peer: peer)
                }
                return state
            }
        })
        
    }

    public override func firstResponder() -> NSResponder? {
        return genericView.tokenView
    }
    
    public override func becomeFirstResponder() -> Bool? {
        return true
    }

    public override func executeNext() {
        onComplete.set(.single(interactions.presentation.orderedSelected))
    }

    deinit {
        disposable.dispose()
        tokenDisposable.dispose()
        interactions.remove(observer: self)
    }
    
}

fileprivate class SelectPeersView : View {
    public let tableView:TableView = TableView()

    public var customTheme: (()->GeneralRowItem.Theme)? = nil {
        didSet {
            updateLocalizationAndTheme(theme: theme)
        }
    }

    var bottomInset: CGFloat = 60 {
        didSet {
            needsLayout = true
        }
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(tableView)

        tableView.layer?.masksToBounds = false
        tableView.contentView.layer?.masksToBounds = false
        tableView.view.layer?.masksToBounds = false

        tableView.getBackgroundColor = { [weak self] in
            return self?.customTheme?().backgroundColor ?? theme.colors.background
        }

        updateLocalizationAndTheme(theme: theme)
        layout()
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = customTheme?().backgroundColor ?? theme.colors.background
    }

    fileprivate override func layout() {
        super.layout()
        tableView.frame = NSMakeRect(0, 50, frame.width, frame.height - 50 - bottomInset)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

}


open class SelectPeersModalController : ModalViewController, Notifable {
    
    private let behavior:SelectPeersBehavior
    private let search:Promise<SearchState> = Promise()
    private let disposable:MetaDisposable = MetaDisposable()
    public let interactions:SelectPeerInteraction = SelectPeerInteraction()
    private var previous:Atomic<[SelectPeerEntry]?> = Atomic(value:nil)
    private let context: any AccountContextProtocol
    private let defaultTitle:String
    private let confirmation:([PeerId])->Signal<Bool,NoError>
    fileprivate let onComplete:Promise<[PeerId]> = Promise()
    private let completeDisposable = MetaDisposable()
    private let tokenDisposable = MetaDisposable()
    private let selectedPeerIds: Set<PeerId>
    private let okTitle: String
    private let defaultStatus: String?
    public let tokenView: TokenizedView
    public func notify(with value: Any, oldValue: Any, animated: Bool) {
        if let value = value as? SelectPeerPresentation, let oldValue = oldValue as? SelectPeerPresentation {
            if behavior.limit > 1 {

                let added = value.selected.subtracting(oldValue.selected)
                let removed = oldValue.selected.subtracting(value.selected)

                if value.selected.count > behavior.limit, let first = added.first {
                    behavior.limitReached()
                    DispatchQueue.main.async {
                        if let peer = value.peers[first] {
                            self.interactions.toggleSelection(peer)
                        }
                    }
                } else {

                    let tokens = value.orderedSelected.filter { added.contains($0) }.map {
                        return SearchToken(name: value.peers[$0]?.compactDisplayTitle ?? strings().peerDeletedUser, uniqueId: $0.toInt64())
                    }

                    tokenView.addTokens(tokens: tokens, animated: animated)

                    let idsToRemove:[Int64] = removed.map {
                        $0.toInt64()
                    }
                    tokenView.removeTokens(uniqueIds: idsToRemove, animated: animated)

                    modal?.interactions?.updateEnables(!isConfirming && (!preventsConcurrentConfirmation || !value.selected.isEmpty))
                }

            }
        }
    }
    
    public override func firstResponder() -> NSResponder? {
        return tokenView
    }
    
    public override var dynamicSize: Bool {
        return true
    }
    
    override open func measure(size: NSSize) {
        self.modal?.resize(with:NSMakeSize(genericView.frame.width, min(size.height - 120, max(genericView.tableView.listHeight, 400))), animated: false)
    }

    public func updateSize(_ animated: Bool) {
        if let contentSize = self.modal?.window.contentView?.frame.size {
            self.modal?.resize(with:NSMakeSize(genericView.frame.width, min(contentSize.height - 120, max(genericView.tableView.listHeight, 400))), animated: animated)
        }
    }
    
    public override func escapeKeyAction() -> KeyHandlerResult {
        return .rejected
    }
    
    public func isEqual(to other: Notifable) -> Bool {
        if let other = other as? ModalViewController {
            return other == self
        }
        return false
    }
    
    fileprivate var genericView:SelectPeersView {
        return self.view as! SelectPeersView
    }
    
    public override func viewClass() -> AnyClass {
        return SelectPeersView.self
    }
    
    public override var modal: Modal? {
        didSet {
            if behavior.limit > 1 {
                modal?.interactions?.updateEnables(false)
            }
        }
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        
        let context = self.context
        let interactions = self.interactions
        let initialSize = atomicSize
        let account = context.account
        let behavior = self.behavior
        genericView.customTheme = behavior.customTheme
        genericView.bottomInset = behavior.limit == 1 ? 0 : 60
        
        
        let selectedPeerIds = self.selectedPeerIds
        
        let peers: Signal<[Peer], NoError> = context.account.postbox.transaction { transaction in
            var peers:[Peer] = []
            for peerId in selectedPeerIds.sorted() {
                if let peer = transaction.getPeer(peerId) {
                    peers.append(peer)
                } else if peerId.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace {
                    peers.append(TelegramFilterCategory(category: .init(rawValue: Int32(peerId.id._internalGetInt64Value()))))
                }
            }
            return peers
        } |> deliverOnMainQueue
        
        _ = peers.start(next: { peers in
            interactions.update { current in
                var current = current
                for peer in peers {
                    current = current.withToggledSelected(peer.id, peer: peer)
                }
                return current
            }
        })
         
        interactions.close = { [weak self] in
            self?.close()
        }
        
        interactions.add(observer: self)
        
        search.set(tokenView.textUpdater |> map {SearchState(state: .None, request: $0)})

        tokenDisposable.set(tokenView.tokensUpdater.start(next: { tokens in
            let ids = Set(tokens.map({PeerId($0.uniqueId)}))
            let unselected = interactions.presentation.selected.symmetricDifference(ids)
            
            interactions.update( { unselected.reduce($0, { current, value in
                return current.deselect(peerId: value)
            })})
        }))
        
        let previous = self.previous
        
        var singleAction:((Peer)->Void)? = nil
        if behavior.limit == 1 {
            singleAction = { [weak self] peer in
                
                _ = (account.postbox.transaction { transaction -> Void in
                    updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated -> Peer? in
                        return updated
                    })
                }).start()
            self?.confirmSelected([peer.id], [peer])
            }
        }
        
        let first: Atomic<Bool> = Atomic(value: true)
        let tokenView = self.tokenView
        let customTheme = behavior.customTheme

        let transition = hiddenChatsFiltered(behavior, context: context, search: search.get() |> distinctUntilChanged, linkInvation: linkInvation) |> mapToQueue { entries, updateSearch -> Signal<TableUpdateTransition, NoError> in
            var allEntries = entries
            allEntries.append(.search(.init()))
            allEntries.sort()
            return prepareEntries(from: previous.swap(allEntries), to: allEntries, context: context, initialSize: initialSize.modify({$0}), animated: false, interactions:interactions, singleAction: singleAction, contextMenuItems: behavior.contextMenuItems, scroll: updateSearch ? .up(false) : .none(nil), tokenView: tokenView, customTheme: customTheme()) |> runOn(first.swap(false) ? .mainQueue() : prepareQueue)
        } |> deliverOnMainQueue

        disposable.set(transition.start(next: { [weak self] transition in
            self?.genericView.tableView.merge(with: transition)
            self?.readyOnce()
        }))
    }
    
    private let linkInvation: ((Int)->Void)?
    private let preventsConcurrentConfirmation: Bool
    private var isConfirming = false

    public init(context: any AccountContextProtocol, title:String, status: String? = nil, settings:SelectPeerSettings = [.contacts, .remote], excludePeerIds:[PeerId] = [], limit: Int32 = INT32_MAX, confirmation:@escaping([PeerId])->Signal<Bool,NoError>, behavior: SelectPeersBehavior? = nil, linkInvation:((Int)->Void)? = nil, selectedPeerIds: Set<PeerId> = Set(), okTitle: String = strings().modalOK, preventsConcurrentConfirmation: Bool = false) {
        self.context = context
        self.defaultTitle = title
        self.defaultStatus = status
        self.preventsConcurrentConfirmation = preventsConcurrentConfirmation
        self.confirmation = confirmation
        self.linkInvation = linkInvation
        let behavior = behavior ?? SelectContactsBehavior(settings: settings, excludePeerIds: excludePeerIds, limit: limit)
        self.behavior = behavior
        self.selectedPeerIds = selectedPeerIds
        self.okTitle = okTitle
        let customTheme = behavior.customTheme
        self.tokenView = TokenizedView(frame: NSMakeRect(0, 0, 340, 30), localizationFunc: { key in
            return translate(key: key, [])
        }, placeholderKey: "SearchField.Search", customTheme: {
            let custom = customTheme()
            return TokenizedView.Theme(background: custom.backgroundColor,
                                       grayBackground: custom.grayBackground,
                                       textColor: custom.textColor,
                                       grayTextColor: custom.grayTextColor,
                                       underSelectColor: custom.underSelectedColor,
                                       accentColor: custom.accentColor,
                                       accentSelectColor: custom.accentSelectColor,
                                       redColor: custom.redColor)
        })
        super.init(frame: NSMakeRect(0, 0, 360, 380))
        self.tokenView.appearance = customTheme().appearance
        bar = .init(height: 0)
        completeDisposable.set((onComplete.get() |> take(1) |> deliverOnMainQueue).start(completed: { [weak self] in
            self?.close()
        }))
    }
    
    public func confirmSelected(_ peerIds:[PeerId], _ peers:[Peer]) {
        if preventsConcurrentConfirmation {
            guard !isConfirming, !peerIds.isEmpty else {
                return
            }
            isConfirming = true
            modal?.interactions?.updateEnables(false)
            modal?.interactions?.updateDone { $0.set(text: strings().selectPeersControllerInviting, for: .Normal) }
        }
        let signal = context.account.postbox.transaction { transaction -> Void in
            updatePeersCustom(transaction: transaction, peers: peers.filter { $0.id.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace }, update: { (_, updated) -> Peer? in
                return updated
            })
        } |> deliverOnMainQueue |> mapToSignal { [weak self] () -> Signal<[PeerId], NoError> in
            if let strongSelf = self {
                let confirmation = strongSelf.confirmation(peerIds)
                let result: Signal<Bool, NoError>
                if strongSelf.preventsConcurrentConfirmation {
                    result = confirmation |> deliverOnMainQueue |> beforeNext { [weak self] accepted in
                        if !accepted, let self {
                            self.isConfirming = false
                            self.modal?.interactions?.updateDone { $0.set(text: self.behavior.okTitle ?? self.okTitle, for: .Normal) }
                            self.modal?.interactions?.updateEnables(!self.interactions.presentation.selected.isEmpty)
                        }
                    }
                } else {
                    result = confirmation
                }
                return result |> filter { $0 } |> map {  _ -> [PeerId] in
                    return peerIds
                }
            }
            return .complete()
        }
        onComplete.set(signal)
    }
    
    public override func returnKeyAction() -> KeyHandlerResult {
        if !interactions.presentation.peers.values.isEmpty {
            self.confirmSelected(interactions.presentation.orderedSelected, Array(interactions.presentation.peers.values))
        }
        
        return .invoked
    }
    
    public override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        return (left: ModalHeaderData(image: TelegramThemeHooks.shared.image(.iconChatSearchCancel).precomposed(behavior.customTheme().accentColor), handler: {  [weak self] in
            self?.close()
        }), center: ModalHeaderData(title: self.defaultTitle, subtitle: self.defaultStatus), right: nil)
    }
    
    public override var modalTheme: ModalViewController.Theme {
        let customTheme = behavior.customTheme()
        return .init(text: customTheme.textColor, grayText: customTheme.grayTextColor, background: customTheme.backgroundColor, border: .clear, accent: customTheme.accentColor, grayForeground: customTheme.grayBackground, listBackground: customTheme.backgroundColor)
    }
    
    public override var containerBackground: NSColor {
        return behavior.customTheme().backgroundColor
    }
    
    public override var modalInteractions: ModalInteractions? {
        if behavior.limit == 1 {
            return nil
        } else {
            return ModalInteractions(acceptTitle: behavior.okTitle ?? self.okTitle, accept: { [weak self] in
                if let interactions = self?.interactions {
                   self?.confirmSelected(interactions.presentation.orderedSelected, Array(interactions.presentation.peers.values))
                }
            }, drawBorder: false, height: 50, singleButton: true, customTheme: { [weak self] in
                return self?.modalTheme ?? .init()
            })
            
            
        }
    }
    

    deinit {
        disposable.dispose()
        interactions.remove(observer: self)
        completeDisposable.dispose()
        tokenDisposable.dispose()
    }
    
}


public func selectModalPeers(window: Window, context: any AccountContextProtocol, title:String, status: String? = nil, settings:SelectPeerSettings = [.contacts, .remote], excludePeerIds:[PeerId] = [], limit: Int32 = INT_MAX, behavior: SelectPeersBehavior? = nil, confirmation:@escaping ([PeerId]) -> Signal<Bool,NoError> = {_ in return .single(true) }, linkInvation:((Int)->Void)? = nil, selectedPeerIds: Set<PeerId> = Set(), okTitle: String = strings().modalOK, morphSource: (() -> NSView?)? = nil, preventsConcurrentConfirmation: Bool = false) -> Signal<[PeerId], NoError> {

    let modal = SelectPeersModalController(context: context, title: title, status: status, settings: settings, excludePeerIds: excludePeerIds, limit: limit, confirmation: confirmation, behavior: behavior, linkInvation: linkInvation, selectedPeerIds: selectedPeerIds, okTitle: okTitle, preventsConcurrentConfirmation: preventsConcurrentConfirmation)

    showModal(with: modal, for: window, morphSource: morphSource)

    let result = modal.onComplete.get() |> take(1)
    let dismissed = DisposableSet()
    modal.onDeinit = {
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

private func hiddenChatsFiltered(_ behavior: SelectPeersBehavior, context: any AccountContextProtocol, search: Signal<SearchState, NoError>, linkInvation: ((Int)->Void)? = nil) -> Signal<([SelectPeerEntry], Bool), NoError> {
    let showsStrangers = behavior.showsHiddenStrangers
    let currentQuery = Atomic<String>(value: "")
    let signal = behavior.start(context: context, search: search |> map { state -> SearchState in
        _ = currentQuery.swap(state.request)
        return state
    }, linkInvation: linkInvation)
    return combineLatest(signal, HiddenChatsContext.context(for: context.account).visibility) |> map { value, visibility in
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
