import ChatCore
import Foundation
import LoomUI; import PlatformServices
import LoomCore

public struct ChatCompactStickerStamp {
    public struct Mark {
        public let image: CGImage
        public let frame: CGRect
    }

    public let size: CGSize
    public let date: CGRect?
    public let effect: CGRect?
    public let marks: [Mark]
    public let stake: CGRect?
    public let edit: CGRect?
    public let paid: CGRect?
    public let sending: CGRect?
    public let failed: CGRect?

    public init(date: CGSize?, state: CGImage?, read: CGImage?, stateIsEnd: Bool, overlay: Bool, hasEffect: Bool, rightLead: CGFloat,
         stake stakeParts: (icon: CGImage, text: CGSize)? = nil, edit: CGSize? = nil, paid paidParts: (icon: CGImage, text: CGSize)? = nil, sending: Bool = false, failed: CGSize? = nil) {
        let size = ChatHistoryStatus.size
        let facts: Value = [
            "date": size(date), "state": size(state?.backingSize), "read": size(read?.backingSize), "stateIsEnd": .bool(stateIsEnd),
            "overlay": .bool(overlay), "effect": .bool(hasEffect), "lead": .double(Double(rightLead)),
            "stakeIcon": size(stakeParts?.icon.backingSize), "stake": size(stakeParts?.text), "edit": size(edit),
            "paidIcon": size(paidParts?.icon.backingSize), "paid": size(paidParts?.text), "sending": .bool(sending), "failed": size(failed),
            "height": .double(Double(ChatCompactRowGeometry.rightHeight)), "m": ChatHistoryMetrics.current.status
        ]
        let plan = ChatHistoryStatus.plan("sticker", facts) ?? LoomRecord()
        func frame(_ key: String) -> CGRect? { ChatHistoryStatus.rect(plan[key]) }
        func mark(_ image: CGImage?, _ key: String) -> Mark? {
            guard let image, let frame = frame(key) else { return nil }
            return Mark(image: image, frame: frame)
        }
        self.date = frame("date")
        self.effect = frame("effect")
        self.edit = frame("edit")
        self.paid = frame("paid")
        self.failed = frame("failed")
        self.sending = frame("sending")
        self.stake = frame("stake")
        self.marks = [mark(paidParts?.icon, "paidIcon"), mark(state, "state"), mark(read, "read"), mark(stakeParts?.icon, "stakeIcon")].compactMap { $0 }
        self.size = CGSize(width: plan["width"]?.asFiniteDouble ?? 0, height: plan["height"]?.asFiniteDouble ?? 0)
    }
}

public struct ChatCompactStickerGeometry {
    static let document = ChatPresentationDocument("chat.sticker.layout", bundle: .module)
    public var height: CGFloat = 0
    public var bubble: CGRect = .zero
    public var content: CGRect = .zero
    public var stamp: CGRect = .zero
    public var leading = false
    var reactions: CGRect?
    var title: CGRect?
    var updated: CGRect?
    var timer: CGRect?

    public init() {}

    init(_ row: ChatCompactStickerLocationRow, width: CGFloat, size: CGSize, inset: CGFloat, block: CGFloat,
         author: CGFloat, reactions: ChatReactionsLayout?, details: LoomRecord) {
        let reply = row.compactReply
        let side = row.isBubbled && reply?.model.isSideAccessory == true
        let action = row.isBubbled && row.mediaChrome?.channel?.share == true
        if !row.isBubbled {
            reply?.measureList(blockWidth: block, contentWidth: size.width)
        } else if !side {
            let full = details["full"]?.isTruthy == true
            reply?.measureBubble(blockWidth: block, fillWidth: full ? size.width - 2 * inset : 0, fullBleed: full)
        }
        reactions?.measure(for: row.isBubbled ? min(320, block) : max(size.width, block - row.stampParts.size.width))
        var facts = details
        facts["m"] = ChatHistoryMetrics.current.mediaLayout
        facts["width"] = .double(width)
        facts["size"] = ChatHistoryStatus.size(size)
        facts["stamp"] = ChatHistoryStatus.size(row.stampParts.size)
        facts["inset"] = .double(inset)
        facts["bubbled"] = .bool(row.isBubbled)
        facts["incoming"] = .bool(row.isIncoming)
        facts["overlay"] = .bool(row.overlay)
        facts["avatar"] = .bool(row.showsAvatar)
        facts["top"] = .double(row.contentTop)
        facts["left"] = .double(row.contentLeft)
        facts["wide"] = .double(Double(row.mediaChrome?.insets.wideAvatarInset ?? 0))
        facts["shift"] = .double(row.forwardInset)
        facts["centered"] = .bool(row.isBubbled && row.mediaChrome?.centeredThread == true)
        facts["comments"] = .double((row.hasBubble || !row.isBubbled) && row.comments != nil ? ChatCompactChrome.Comments.height : 0)
        facts["header"] = .double(row.authorHeaderHeight + row.forwardHeight + row.visibilityBadgeInset)
        facts["author"] = .double(author)
        facts["reply"] = reply.map { .double($0.contentInset) } ?? .null
        facts["replyWidth"] = .double(Double(reply?.model.size.width ?? 0))
        facts["reactions"] = ChatHistoryStatus.size(reactions?.size)
        func measure() -> LoomRecord {
            guard case let .record(plan)? = Self.document.value("measure", [.record(facts)], slot: "plan") else { return LoomRecord() }
            return plan
        }
        var plan = measure()
        leading = plan["leading"]?.isTruthy == true
        content = ChatHistoryStatus.rect(plan["content"]) ?? .zero
        if let reply {
            if side {
                let x = plan["measure"]?.asFiniteDouble ?? 0
                reply.measureSide(width: width, content: CGRect(origin: CGPoint(x: x, y: content.minY), size: size), incoming: leading, sideAction: action)
            }
            reply.place(content: content, incoming: leading, bubbled: row.isBubbled, headerHeight: author, top: row.contentTop, sideAction: action)
            if side {
                facts["replyBottom"] = .double(reply.frame.maxY)
                plan = measure()
            }
        }
        height = CGFloat(plan["height"]?.asFiniteDouble ?? 0)
        bubble = ChatHistoryStatus.rect(plan["bubble"]) ?? .zero
        stamp = ChatHistoryStatus.rect(plan["stamp"]) ?? .zero
        self.reactions = ChatHistoryStatus.rect(plan["reactions"])
        title = ChatHistoryStatus.rect(plan["title"])
        updated = ChatHistoryStatus.rect(plan["updated"])
        timer = ChatHistoryStatus.rect(plan["timer"])
    }
}
