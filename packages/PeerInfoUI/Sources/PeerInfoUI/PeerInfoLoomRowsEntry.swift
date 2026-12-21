import Foundation
import HostedRows
import TelegramCore
import TelegramContext
import InputDataUI

struct PeerInfoLoomRowsEntry: PeerInfoEntry {
    let id: Int
    let rows: [PeerInfoEntry]
    private let preservesLegacyActions: Bool

    init(id: Int, rows: [PeerInfoEntry], preservesLegacyActions: Bool) {
        self.id = id
        self.rows = rows
        self.preservesLegacyActions = preservesLegacyActions
    }

    var stableId: AnyHashable {
        if preservesLegacyActions, let first = rows.first {
            return first.stableId
        }
        return AnyHashable(50_000 + id)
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

    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>) -> HostedRowItem {
        var rows: [PeerInfoRowItem] = []
        var legacyActionIds: [Int] = []
        var identicons: [Int: SecretChatKeyFingerprint] = [:]
        for entry in self.rows {
            guard let row = entry.item(initialSize: initialSize, arguments: arguments) as? PeerInfoRowItem else { continue }
            row.profileRole = (entry as? any PeerInfoPlannedRow)?.placement.role ?? [:]
            if preservesLegacyActions { legacyActionIds.append((entry.stableId.base as? Int) ?? entry.stableId.hashValue) }
            if case let .encryptionKey(fingerprint?)? = (entry as? UserInfoEntry<C>)?.content {
                identicons[rows.count] = fingerprint
            }
            rows.append(row)
        }
        rows.forEach(PeerInfoCardAppearance.applyCardLayout(to:))
        for case let row as TextAndLabelItem in rows where arguments.isTextRowExpanded(row.stableId) {
            row.expanded = true
        }
        guard (arguments.context as? LoomUIContextProviding)?.loomUI != nil else {
            NSLog("PeerInfoLoomRowsEntry: missing Loom environment for peer.info.rows")
            return PeerInfoRowItem(initialSize, height: 0, stableId: stableId.hashValue)
        }
        return PeerInfoLoomRowsItem(initialSize, stableId: stableId.hashValue, context: arguments.context, rows: rows,
                                   legacyActionIds: legacyActionIds, identicons: identicons,
                                   onExpand: { [weak arguments] id in arguments?.expandTextRow(id) })
    }
}
