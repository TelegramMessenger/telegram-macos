import Cocoa
import HostedRows
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI
import Localization
import CommunityUI
import ShareUI
import ShortPeerRow

public struct PeerInfoLoomRowKinds: OptionSet {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let about = PeerInfoLoomRowKinds(rawValue: 1 << 0)
    public static let footers = PeerInfoLoomRowKinds(rawValue: 1 << 1)
    public static let notes = PeerInfoLoomRowKinds(rawValue: 1 << 2)
    public static let hours = PeerInfoLoomRowKinds(rawValue: 1 << 3)
    public static let location = PeerInfoLoomRowKinds(rawValue: 1 << 4)
    public static let encryptionKey = PeerInfoLoomRowKinds(rawValue: 1 << 5)
    public static let verified = PeerInfoLoomRowKinds(rawValue: 1 << 6)
    public static let peerId = PeerInfoLoomRowKinds(rawValue: 1 << 7)
    public static let botSections = PeerInfoLoomRowKinds(rawValue: 1 << 8)
    public static let botBalance = PeerInfoLoomRowKinds(rawValue: 1 << 9)
    public static let botPermissions = PeerInfoLoomRowKinds(rawValue: 1 << 10)
    public static let unofficial = PeerInfoLoomRowKinds(rawValue: 1 << 11)
    public static let personalChannel = PeerInfoLoomRowKinds(rawValue: 1 << 12)
    public static let community = PeerInfoLoomRowKinds(rawValue: 1 << 13)
    public static let balance = PeerInfoLoomRowKinds(rawValue: 1 << 14)
    public static let channelManage = PeerInfoLoomRowKinds(rawValue: 1 << 15)
    public static let topic = PeerInfoLoomRowKinds(rawValue: 1 << 16)
    public static let agent = PeerInfoLoomRowKinds(rawValue: 1 << 17)
    public static let editPeers = PeerInfoLoomRowKinds(rawValue: 1 << 18)

    public static let names: [String: PeerInfoLoomRowKinds] = [
        "about": .about, "footers": .footers, "notes": .notes, "hours": .hours, "location": .location,
        "encryptionKey": .encryptionKey, "verified": .verified, "peerId": .peerId, "botSections": .botSections,
        "botBalance": .botBalance, "botPermissions": .botPermissions, "unofficial": .unofficial,
        "personalChannel": .personalChannel, "community": .community, "balance": .balance,
        "channelManage": .channelManage, "topic": .topic, "agent": .agent, "editPeers": .editPeers,
    ]

    public static let all = PeerInfoLoomRowKinds(names.values)

}

struct PeerInfoLoomRowsEntry: PeerInfoEntry {
    let id: Int
    let rows: [PeerInfoEntry]
    private let preservesLegacyActions: Bool

    private init(id: Int, rows: [PeerInfoEntry], preservesLegacyActions: Bool) {
        self.id = id
        self.rows = rows
        self.preservesLegacyActions = preservesLegacyActions
    }

    static func supports<Context>(_ entry: UserInfoEntry<Context>, kinds: PeerInfoLoomRowKinds) -> Bool {
        if entry.viewType == .textBottomItem {
            switch entry {
            case .aboutInfo, .botInviteAttribution, .botManager, .agent(_, _, .info, _):
                return kinds.contains(.footers)
            default:
                return false
            }
        }
        switch entry {
        case .phoneNumber, .userName, .birthday, .scam:
            return true
        case .about:
            return kinds.contains(.about)
        case .businessHours:
            return kinds.contains(.hours)
        case .peerId:
            return kinds.contains(.peerId)
        case let .notes(_, _, note, _):
            return kinds.contains(.notes) || !note.entities.contains(where: {
                if case .CustomEmoji = $0.type { return true }
                return false
            })
        case let .businessLocation(_, _, location, _):
            return location.coordinates == nil || kinds.contains(.location)
        case .bio:
            return true
        default:
            return false
        }
    }

    static func supportsAction<Context>(_ entry: UserInfoEntry<Context>, kinds: PeerInfoLoomRowKinds) -> Bool {
        switch entry {
        case .addContact, .block, .reportReaction:
            return true
        case .encryptionKey:
            return kinds.contains(.encryptionKey)
        case .verifiedInfo:
            return entry.viewType == .textBottomItem && kinds.contains(.verified)
        default:
            return false
        }
    }

    static func makeActions<Context>(_ block: [UserInfoEntry<Context>], sectionId: Int, arguments: PeerInfoArguments<Context>) -> PeerInfoLoomRowsEntry? {
        guard block.allSatisfy({ supportsAction($0, kinds: .all) }) else { return nil }
        return make(orderedRows(block), id: 1_000 + sectionId, arguments: arguments)
    }

    static func supports<Context>(_ entry: GroupInfoEntry<Context>, kinds: PeerInfoLoomRowKinds) -> Bool {
        switch entry {
        case .scam, .about, .addressName, .peerId:
            return true
        case .balance:
            return kinds.contains(.balance)
        case .community, .removeFromCommunity:
            return kinds.contains(.community)
        case let .verifiedInfo(_, _, viewType):
            return viewType == .textBottomItem && kinds.contains(.verified)
        default:
            return false
        }
    }

    static func supports<Context>(_ entry: ChannelInfoEntry<Context>, kinds: PeerInfoLoomRowKinds) -> Bool {
        switch entry {
        case .scam, .about, .userName, .peerId:
            return true
        case .admins, .members, .stats, .blocked, .recent:
            return kinds.contains(.channelManage)
        case .balance:
            return kinds.contains(.balance)
        case let .verifiedInfo(_, _, viewType):
            return viewType == .textBottomItem && kinds.contains(.verified)
        default:
            return false
        }
    }

    static func supports<Context>(_ entry: TopicInfoEntry<Context>, kinds: PeerInfoLoomRowKinds) -> Bool {
        if case .addressName = entry { return kinds.contains(.topic) }
        return false
    }

    static func make<Context>(_ block: [UserInfoEntry<Context>], sectionId: Int, arguments: PeerInfoArguments<Context>) -> PeerInfoLoomRowsEntry? {
        guard block.allSatisfy({ supports($0, kinds: .all) }) else { return nil }
        return make(orderedRows(block), id: sectionId, arguments: arguments)
    }

    private static func orderedRows<Context>(_ block: [UserInfoEntry<Context>]) -> [UserInfoEntry<Context>] {
        let sorted = block.sorted { $0.isOrderedBefore($1) }
        let card = sorted.filter { $0.viewType != .textBottomItem }
        let footers = sorted.filter { $0.viewType == .textBottomItem }
        let rows = card.enumerated().map { index, entry in entry.withUpdatedViewType(bestPeerInfoViewType(card, for: index)) }
        return rows + footers
    }

    static func make<Context>(_ rows: [PeerInfoEntry], id: Int, arguments: PeerInfoArguments<Context>, preservesLegacyActions: Bool = false) -> PeerInfoLoomRowsEntry? {
        guard !rows.isEmpty else { return nil }
        return PeerInfoLoomRowsEntry(id: id, rows: rows, preservesLegacyActions: preservesLegacyActions)
    }

    static func replace<Context>(_ block: [PeerInfoEntry], in entries: [PeerInfoEntry], id: Int, supported: Bool, arguments: PeerInfoArguments<Context>) -> [PeerInfoEntry] {
        guard supported, let first = block.first, let entry = make(block, id: id, arguments: arguments) else { return entries }
        guard let start = entries.firstIndex(where: { $0.isEqual(to: first) }), start + block.count <= entries.count else { return entries }
        let range = start ..< start + block.count
        guard zip(entries[range], block).allSatisfy({ $0.isEqual(to: $1) }) else { return entries }
        var result = entries
        result.replaceSubrange(range, with: [entry])
        return result
    }

    static func replaceProfileSections<Context, Entry: PeerInfoEntry>(
        in entries: [PeerInfoEntry], infoBlock: [Entry], infoBlockId: Int, descriptionSectionId: Int,
        arguments: PeerInfoArguments<Context>, sectionId: (Entry) -> Int?, supports: (Entry) -> Bool
    ) -> [PeerInfoEntry] {
        return replaceSections(in: entries, arguments: arguments, infoBlockId: infoBlockId, sectionId: { $0.flatMap(sectionId) }) { entry, section, _ in
            guard supports(entry) else { return nil }
            return section == descriptionSectionId && !infoBlock.isEmpty ? infoBlockId : section
        }
    }

    static func replaceBotSections<Context>(in entries: [PeerInfoEntry], arguments: PeerInfoArguments<Context>) -> [PeerInfoEntry] {
        return replaceSections(in: entries, arguments: arguments, sectionId: { (entry: UserInfoEntry<Context>?) in
            if case .section? = entry { return nil }
            return 0
        }) { entry, _, count in
            switch entry {
            case let .botInvite(sectionId, _), let .botAffiliate(sectionId, _, _, _),
                 let .botAddToGroup(sectionId, _), let .botAddToGroupInfo(sectionId, _),
                 let .botAddToCommunity(sectionId, _), let .botAddToCommunityInfo(sectionId, _):
                return sectionId
            case let .botStarsBalance(sectionId, _, _), let .botTonBalance(sectionId, _, _):
                return sectionId
            case let .botPermissionsStatus(sectionId, _, _), let .botPermissionsGeo(sectionId, _, _):
                return sectionId
            case let .botPermissionsHeader(sectionId, _, viewType) where viewType == .textTopItem:
                return sectionId
            case let .unofficialWarning(sectionId, _, viewType) where count == 1 && viewType == .singleItem:
                return sectionId
            case let .agent(sectionId, _, _, _):
                return sectionId
            case let .personalChannel(sectionId, _, viewType):
                guard count == 1, viewType == .singleItem else { return nil }
                return sectionId
            default:
                return nil
            }
        }
    }

    private static func replaceSections<Context, Entry: PeerInfoEntry>(
        in entries: [PeerInfoEntry], arguments: PeerInfoArguments<Context>, infoBlockId: Int? = nil,
        sectionId: (Entry?) -> Int?, supportedBlockId: (Entry, Int, Int) -> Int?
    ) -> [PeerInfoEntry] {
        let sectionIds = entries.map { sectionId($0 as? Entry) }
        var result: [PeerInfoEntry] = []
        var start = entries.startIndex
        while start < entries.endIndex {
            guard let sectionId = sectionIds[start] else {
                result.append(entries[start])
                start += 1
                continue
            }
            let end = sectionIds[(start + 1)...].firstIndex { $0 != sectionId } ?? entries.endIndex
            let section = entries[start ..< end]
            if let first = section.first as? Entry, let id = supportedBlockId(first, sectionId, section.count),
               section.allSatisfy({ ($0 as? Entry).flatMap { supportedBlockId($0, sectionId, section.count) } == id }),
               let block = make(Array(section), id: id, arguments: arguments, preservesLegacyActions: id != infoBlockId) {
                result.append(block)
            } else {
                result.append(contentsOf: section)
            }
            start = end
        }
        return result
    }

    var stableId: PeerInfoEntryStableId {
        if preservesLegacyActions, let first = rows.first {
            return first.stableId
        }
        return IntPeerInfoEntryStableId(value: 50_000 + id)
    }

    func isEqual(to: PeerInfoEntry) -> Bool {
        guard let other = to as? PeerInfoLoomRowsEntry, other.id == id, other.preservesLegacyActions == preservesLegacyActions,
              other.rows.count == rows.count else { return false }
        return zip(rows, other.rows).allSatisfy { $0.isEqual(to: $1) }
    }

    func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool {
        if let block = entry as? PeerInfoLoomRowsEntry, let first = block.rows.first {
            return isOrderedBefore(first)
        }
        return rows.first?.isOrderedBefore(entry) ?? false
    }

    static func topicAddressLink(_ value: String, prefix: String) -> String {
        let owner = value.split(separator: "/").first.map(String.init) ?? value
        let isPrivate = !owner.isEmpty && owner.allSatisfy(\.isNumber)
        return prefix + (isPrivate ? "c/" : "") + value
    }

    private static func topicAddressItem<C: AccountContextProtocol>(_ size: NSSize, stableId: AnyHashable, value: String, viewType: PeerInfoViewType, arguments: PeerInfoArguments<C>) -> TextAndLabelItem {
        let link = topicAddressLink(value, prefix: arguments.context.meUrlPrefix)
        return TextAndLabelItem(size, stableId: stableId, label: L.peerInfo.sharelink, copyMenuText: L.text.copyLabelShareLink, text: link, context: arguments.context, viewType: viewType, isTextSelectable: false, callback: { [weak arguments] in
            guard let context = arguments?.context else { return }
            if let modal = ShareModalController(ShareLinkObject(context, link: link)) {
                showModal(with: modal, for: context.window)
            }
        }, selectFullWord: true, _copyToClipboard: { [weak arguments] in
            arguments?.copy(link)
        })
    }

    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>) -> HostedRowItem {
        var rows: [PeerInfoRowItem] = []
        var legacyActionIds: [Int] = []
        var valueImageNames: [Int: String] = [:]
        var aboutIndex: Int?
        var notesIndex: Int?
        var verificationIndex: Int?
        var verificationId: Int?
        var peerIdIndex: Int?
        var topicAddressIndex: Int?
        for entry in self.rows {
            let row: PeerInfoRowItem
            let groupEntry = entry as? GroupInfoEntry<C>
            let channelEntry = entry as? ChannelInfoEntry<C>
            let userEntry = entry as? UserInfoEntry<C>
            if case let .businessLocation(_, _, location, viewType)? = userEntry, location.coordinates == nil {
                let address = PeerInfoAddressOnlyRowItem(initialSize, stableId: entry.stableId.hashValue, address: location.address, viewType: viewType)
                if arguments.isTextRowExpanded(address.stableId) { address.expand() }
                row = address
            } else if case let .addressName(_, value, viewType)? = entry as? TopicInfoEntry<C> {
                row = Self.topicAddressItem(initialSize, stableId: entry.stableId.hashValue, value: value, viewType: viewType, arguments: arguments)
            } else {
                guard let model = entry.item(initialSize: initialSize, arguments: arguments) as? PeerInfoRowItem else { continue }
                row = model
            }
            if preservesLegacyActions {
                let id = entry.stableId
                let actionId = (id as? IntPeerInfoEntryStableId)?.value ?? id.hashValue
                legacyActionIds.append(actionId)
                switch (userEntry, groupEntry, channelEntry) {
                case let (.botStarsBalance(_, text, _)?, _, _), let (.botTonBalance(_, text, _)?, _, _),
                     let (_, .balance(_, text, _, _)?, _):
                    valueImageNames[rows.count] = PeerInfoLoomRowsImages.balanceName(actionId, text: text)
                case let (_, _, .balance(_, ton, stars, _, _, _)?):
                    valueImageNames[rows.count] = PeerInfoLoomRowsImages.balanceName(actionId, text: (ton ?? "") + ":" + (stars ?? ""))
                default:
                    break
                }
            }
            if case let .encryptionKey(_, identicon?, _)? = userEntry {
                valueImageNames[rows.count] = identicon.imageName
            }
            if case .about? = userEntry {
                aboutIndex = rows.count
            }
            if case .notes? = userEntry {
                notesIndex = rows.count
            }
            switch (userEntry, groupEntry, channelEntry) {
            case (.verifiedInfo?, _, _):
                verificationIndex = rows.count
            case (_, .verifiedInfo?, _), (_, _, .verifiedInfo?):
                verificationIndex = rows.count
                verificationId = (entry.stableId as? IntPeerInfoEntryStableId)?.value
            default:
                break
            }
            if case .peerId? = userEntry {
                peerIdIndex = rows.count
            }
            if case .addressName? = entry as? TopicInfoEntry<C> {
                topicAddressIndex = rows.count
            }
            rows.append(row)
        }
        let ownProfile = arguments.peerId == arguments.context.peerId
        let cardLayout = ownProfile ? PeerInfoCardAppearance.ownProfileCardLayout : PeerInfoCardAppearance.cardLayout
        for row in rows {
            PeerInfoCardAppearance.applyCardLayout(to: row, layout: cardLayout, force: ownProfile)
        }
        for case let row as TextAndLabelItem in rows where arguments.isTextRowExpanded(row.stableId) {
            row.hasMore = nil
        }
        guard let environment = (arguments.context as? LoomUIContextProviding)?.loomUI else {
            NSLog("PeerInfoLoomRowsEntry: missing Loom environment for peer.info.rows")
            return PeerInfoRowItem(initialSize, height: 0, stableId: stableId.hashValue)
        }
        return PeerInfoLoomRowsItem(initialSize, stableId: stableId.hashValue, context: arguments.context, environment: environment, rows: rows,
                                   aboutIndex: aboutIndex, notesIndex: notesIndex, verificationIndex: verificationIndex, verificationId: verificationId, peerIdIndex: peerIdIndex,
                                   topicAddressIndex: topicAddressIndex, legacyActionIds: legacyActionIds, valueImageNames: valueImageNames,
                                   onExpand: { [weak arguments] id in arguments?.expandTextRow(id) })
    }
}
