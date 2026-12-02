import Cocoa
import HostedRows
import Postbox
import TelegramCore
import ChatHistoryModel
import ChatHistoryChanges
import ChatHistoryPosition

typealias ChatHistoryChangeRow = HistoryChangeRow<AnyHashable>

enum ChatHistoryChangeEvents {
    static let followTolerance: CGFloat = 2
    static let composerRise: Double = 48

    static func row(_ item: HostedRowItem) -> ChatHistoryChangeRow {
        let height = Double(ChatLoomHistoryList.height(item))
        if let row = item as? ChatHistoryMessageRow {
            return messageRow(row, height: height)
        }
        if let separator = item as? ChatLoomHistorySeparatorItem {
            switch separator.entry {
            case .DateEntry:
                return ChatHistoryChangeRow(id: item.stableId, kind: .dateHeader, height: height)
            default:
                return ChatHistoryChangeRow(id: item.stableId, kind: .separator, height: height)
            }
        }
        if item is ChatLoomHistoryServiceItem {
            return ChatHistoryChangeRow(id: item.stableId, kind: .service, height: height)
        }
        return ChatHistoryChangeRow(id: item.stableId, kind: .accessory, height: height)
    }

    private static func messageRow(_ row: ChatHistoryMessageRow, height: Double) -> ChatHistoryChangeRow {
        guard let message = row.message else {
            return ChatHistoryChangeRow(id: row.stableId, kind: .accessory, height: height)
        }
        if message.adAttribute != nil {
            return ChatHistoryChangeRow(id: row.stableId, kind: .accessory, height: height)
        }
        let kind: HistoryRowKind
        if message.attributes.contains(where: { $0 is TypingDraftMessageAttribute }) {
            kind = .placeholder
        } else if message.media.contains(where: { $0 is TelegramMediaAction }) {
            kind = .service
        } else {
            kind = .message
        }
        let incoming = message.flags.contains(.Incoming)
        let delivery: HistoryRowDelivery
        if message.flags.contains(.Failed) {
            delivery = .failed
        } else if message.flags.contains(.Unsent) {
            delivery = .sending
        } else {
            delivery = incoming ? .none : .sent
        }
        var content = Hasher()
        content.combine(message.text)
        content.combine(message.media.count)
        for media in message.media {
            content.combine(media.id)
        }
        if let edited = message.attributes.first(where: { $0 is EditedMessageAttribute }) as? EditedMessageAttribute {
            content.combine(edited.date)
        }
        var attributes = Hasher()
        attributes.combine(message.attributes.count)
        attributes.combine(message.flags.rawValue)
        return ChatHistoryChangeRow(id: row.stableId, kind: kind, direction: incoming ? .incoming : .outgoing, delivery: delivery,
                                    groupKey: message.groupInfo.map { Int64($0.stableId) }, contentRevision: Int64(content.finalize()),
                                    attributeRevision: Int64(attributes.finalize()), height: height)
    }

    static func suppression(animatesRows: Bool, instantGeometry: Bool, navigates: Bool, decision: Decision) -> HistoryMotionSuppression {
        if !animatesRows {
            return .opening
        }
        if instantGeometry {
            return .reflow
        }
        if navigates {
            return .navigation
        }
        switch decision.instantReason {
        case .hidden?:
            return .hidden
        case .reducedMotion?:
            return .reducedMotion
        case .openingFrameZero?:
            return .opening
        case .reflow?, .scale?, .viewportHeight?:
            return .reflow
        case .instantPlacement?, nil:
            return .none
        }
    }

    static func describe(_ plan: HistoryMotionPlan<AnyHashable>) -> String {
        var parts: [String] = []
        for policy in plan.policies {
            let name = "\(policy.event)".prefix { $0 != "(" }
            parts.append("\(name)x\(HistoryMotionPlanner.ids(of: policy.event).count):\(policy.style)")
        }
        return parts.joined(separator: " ")
    }

    static func motion(_ plan: HistoryMotionPlan<AnyHashable>, ghosts: Set<AnyHashable>, maximumTravel: CGFloat) -> ChatLoomHistoryMotion {
        var motion = ChatLoomHistoryMotion()
        motion.slides = plan.slides
        motion.resizes = plan.resizes
        motion.follows = plan.follows
        for (id, enter) in plan.enter {
            switch enter {
            case .fade:
                motion.fadeIn.insert(id)
            case let .slide(distance), let .rise(distance):
                motion.enterOffset[id] = min(CGFloat(distance), maximumTravel)
            }
        }
        for id in plan.exit where ghosts.contains(id) {
            motion.fadeOut.insert(id)
        }
        return motion
    }
}

final class ChatHistoryChangeCache {
    private(set) var rows: [ChatHistoryChangeRow] = []
    private var objects: [ObjectIdentifier] = []
    var containsNewest = true

    func sync(_ list: [HostedRowItem]) -> [ChatHistoryChangeRow] {
        if rows.count != list.count {
            rows.removeAll(keepingCapacity: true)
            objects.removeAll(keepingCapacity: true)
            rows.reserveCapacity(list.count)
            objects.reserveCapacity(list.count)
            for item in list {
                rows.append(ChatHistoryChangeEvents.row(item))
                objects.append(ObjectIdentifier(item))
            }
            return rows
        }
        for index in list.indices where objects[index] != ObjectIdentifier(list[index]) {
            rows[index] = ChatHistoryChangeEvents.row(list[index])
            objects[index] = ObjectIdentifier(list[index])
        }
        return rows
    }

    func remove(at index: Int) {
        guard index < rows.count else { return }
        rows.remove(at: index)
        objects.remove(at: index)
    }

    func insert(_ item: HostedRowItem, at index: Int) {
        let at = min(index, rows.count)
        rows.insert(ChatHistoryChangeEvents.row(item), at: at)
        objects.insert(ObjectIdentifier(item), at: at)
    }

    func reset() {
        rows.removeAll()
        objects.removeAll()
    }
}
