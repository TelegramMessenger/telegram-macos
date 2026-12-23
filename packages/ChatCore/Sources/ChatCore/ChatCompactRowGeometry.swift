import LoomCore; import LoomUI; import PlatformServices
import Foundation

public struct ChatCompactRowGeometry: Equatable {
    public struct Right: Equatable {
        public var date: CGSize?
        public var state: CGSize?
        public var read: CGSize?
        public var sending = false
        public var failed: CGSize?
        public var effect = false
        public var hidesDate = false

        public init(date: CGSize? = nil, state: CGSize? = nil, read: CGSize? = nil, sending: Bool = false, failed: CGSize? = nil, effect: Bool = false, hidesDate: Bool = false) {
            self.date = date
            self.state = state
            self.read = read
            self.sending = sending
            self.failed = failed
            self.effect = effect
            self.hidesDate = hidesDate
        }
    }

    public struct Reactions: Equatable {
        public var size: CGSize
        public var lastLineWidth: CGFloat
        public var oneLine: Bool

        public init(size: CGSize, lastLineWidth: CGFloat, oneLine: Bool) {
            self.size = size
            self.lastLineWidth = lastLineWidth
            self.oneLine = oneLine
        }
    }

    public static let reactionsInset: CGFloat = 7
    public static let factCheckInset: CGFloat = 7
    public static let webpageInset: CGFloat = 7
    public static let webpageBlockWidth: CGFloat = 340

    public struct Body {
        public var size: CGSize
        public var lastLine: (width: CGFloat, single: Bool)?
        public var forcesLine = false

        public init(size: CGSize, lastLine: (width: CGFloat, single: Bool)?, forcesLine: Bool) {
            self.size = size
            self.lastLine = lastLine
            self.forcesLine = forcesLine
        }

        public init(_ text: LoomHostTextLayout) {
            size = text.size
            lastLine = ChatCompactRowGeometry.lastLine(text)
            forcesLine = text.lines.last.map { !ChatCompactRowGeometry.timeFollows(lineIsRTL: $0.isRightToLeft) } ?? false
        }
    }

    public struct Chrome: Equatable {
        public var avatarInset: CGFloat = 0
        public var headerHeight: CGFloat = 0
        public var nameWidth: CGFloat = 0
        public var sideButtons: Int = 0
        public var rightLead: CGFloat = 0
        public var forwardInset: CGFloat = 0
        public var forwardTrailingInset: CGFloat = 0
        public var forwardWidth: CGFloat = 0
        public var bottomHeight: CGFloat = 0
        public var commentsWidth: CGFloat = 0
        public var commentsHeight: CGFloat = 0
        public var centeredThread = false
        public var wideAvatarInset: CGFloat = 0

        public init(avatarInset: CGFloat = 0, headerHeight: CGFloat = 0, nameWidth: CGFloat = 0, sideButtons: Int = 0, rightLead: CGFloat = 0, forwardInset: CGFloat = 0, forwardTrailingInset: CGFloat = 0, forwardWidth: CGFloat = 0, bottomHeight: CGFloat = 0, commentsWidth: CGFloat = 0, commentsHeight: CGFloat = 0, centeredThread: Bool = false, wideAvatarInset: CGFloat = 0) {
            self.avatarInset = avatarInset
            self.headerHeight = headerHeight
            self.nameWidth = nameWidth
            self.sideButtons = sideButtons
            self.rightLead = rightLead
            self.forwardInset = forwardInset
            self.forwardTrailingInset = forwardTrailingInset
            self.forwardWidth = forwardWidth
            self.bottomHeight = bottomHeight
            self.commentsWidth = commentsWidth
            self.commentsHeight = commentsHeight
            self.centeredThread = centeredThread
            self.wideAvatarInset = wideAvatarInset
        }

        public static let none = Chrome()
    }

    public struct Input {
        public var rowWidth: CGFloat
        public var isIncoming: Bool
        public var sideButtons: Int
        public var text: Body
        public var right: Right?
        public var chrome: Chrome = .none
        public var isList = false
        public var listAvatarColumn = true
        public var selecting = false
        public var listDateWidth: CGFloat? = nil
        public var reactions: Reactions? = nil
        public var reply: ChatCompactReply? = nil
        public var replySize: CGSize? = nil
        public var verticalMonoforum = false
        public var widensForMarkup = false
        public var factCheck: CGSize? = nil
        public var webpage: CGSize? = nil
        public var webpageAbove = false
        public var centeredThread = false
        public var tightTop = false
        public var heightDelta: CGFloat = 0
        public var visibilityBadge: CGSize? = nil

        public init(rowWidth: CGFloat, isIncoming: Bool, sideButtons: Int, text: Body, right: Right?, chrome: Chrome = .none, isList: Bool = false, listAvatarColumn: Bool = true, selecting: Bool = false, listDateWidth: CGFloat? = nil, reactions: Reactions? = nil, reply: ChatCompactReply? = nil, replySize: CGSize? = nil, verticalMonoforum: Bool = false, widensForMarkup: Bool = false, factCheck: CGSize? = nil, webpage: CGSize? = nil, webpageAbove: Bool = false, centeredThread: Bool = false, tightTop: Bool = false, heightDelta: CGFloat = 0, visibilityBadge: CGSize? = nil) {
            self.rowWidth = rowWidth
            self.isIncoming = isIncoming
            self.sideButtons = sideButtons
            self.text = text
            self.right = right
            self.chrome = chrome
            self.isList = isList
            self.listAvatarColumn = listAvatarColumn
            self.selecting = selecting
            self.listDateWidth = listDateWidth
            self.reactions = reactions
            self.reply = reply
            self.replySize = replySize
            self.verticalMonoforum = verticalMonoforum
            self.widensForMarkup = widensForMarkup
            self.factCheck = factCheck
            self.webpage = webpage
            self.webpageAbove = webpageAbove
            self.centeredThread = centeredThread
            self.tightTop = tightTop
            self.heightDelta = heightDelta
            self.visibilityBadge = visibilityBadge
        }
    }

    public struct RightFrames: Equatable {
        public var date: CGRect?
        public var state: CGRect?
        public var read: CGRect?
        public var sending: CGRect?
        public var failed: CGRect?
        public var effect: CGRect?
        public var width: CGFloat

        public init(date: CGRect? = nil, state: CGRect? = nil, read: CGRect? = nil, sending: CGRect? = nil, failed: CGRect? = nil, effect: CGRect? = nil, width: CGFloat) {
            self.date = date
            self.state = state
            self.read = read
            self.sending = sending
            self.failed = failed
            self.effect = effect
            self.width = width
        }

        public var size: CGSize { CGSize(width: width, height: width > 0 ? ChatCompactRowGeometry.rightHeight : 0) }

        public func offsetBy(dx: CGFloat, dy: CGFloat) -> RightFrames {
            RightFrames(
                date: date?.offsetBy(dx: dx, dy: dy),
                state: state?.offsetBy(dx: dx, dy: dy),
                read: read?.offsetBy(dx: dx, dy: dy),
                sending: sending?.offsetBy(dx: dx, dy: dy),
                failed: failed?.offsetBy(dx: dx, dy: dy),
                effect: effect?.offsetBy(dx: dx, dy: dy),
                width: width
            )
        }
    }

    public let blockWidth: CGFloat
    public let contentSize: CGSize
    public let rightFrames: RightFrames?
    public let rightSize: CGSize
    public let height: CGFloat
    public let bubbleFrame: CGRect
    public let contentFrame: CGRect
    public let stampFrame: CGRect
    public let visibilityBadgeFrame: CGRect?
    public let leading: Bool

    public static var leftInset: CGFloat { ChatHistoryMetrics.current.historyInset }
    public static var topOffset: CGFloat { ChatHistoryMetrics.current.rowTopOffset }
    public static var bubbleInset: CGFloat { ChatHistoryMetrics.current.bubblePadding }
    public static let additionInset: CGFloat = 6
    public static let rightInset: CGFloat = 12
    public static let rightHeight: CGFloat = 16
    public static let dateGap: CGFloat = 10
    public static var minBlockWidth: CGFloat { ChatHistoryMetrics.current.bubbleMaxWidth }

    public static var innerInset: CGFloat { bubbleInset * 2 + additionInset }

    public static func blockWidth(rowWidth: CGFloat, sideButtons: Int) -> CGFloat {
        let temp = rowWidth - leftInset - innerInset - (20 + 10 + additionInset) - 20 - 35 * CGFloat(sideButtons)
        return min(temp, minBlockWidth)
    }

    public static let listColumnMaxWidth: CGFloat = 800
    public static let listAvatarColumn: CGFloat = 36 + 10
    public static var listLeftInset: CGFloat { leftInset + listAvatarColumn }
    public static let listTopOffset: CGFloat = 6

    public static func listLeftInset(avatarColumn: Bool) -> CGFloat {
        avatarColumn ? listLeftInset : leftInset
    }

    public static func listBlockWidth(rowWidth: CGFloat, rightWidth: CGFloat, dateWidth: CGFloat? = nil, leadingInset: CGFloat = 0, avatarColumn: Bool = true) -> CGFloat {
        min(listColumnMaxWidth, rowWidth) - listLeftInset(avatarColumn: avatarColumn) - leadingInset - (dateWidth ?? rightWidth) - 44
    }

    public static let listAuthorInset: CGFloat = 2

    public static func rightFrames(_ right: Right, isIncoming: Bool, isList: Bool = false, leading: CGFloat = 0, rightToLeft: Bool = LoomView.interfaceRightToLeft) -> RightFrames {
        let facts: Value = [
            "date": ChatHistoryStatus.size(right.date), "state": ChatHistoryStatus.size(right.state), "read": ChatHistoryStatus.size(right.read),
            "sending": .bool(right.sending), "failed": ChatHistoryStatus.size(right.failed), "effect": .bool(right.effect),
            "hidesDate": .bool(right.hidesDate), "incoming": .bool(isIncoming), "list": .bool(isList), "leading": .double(Double(leading)),
            "rtl": .bool(rightToLeft), "height": .double(Double(rightHeight)), "m": ChatHistoryMetrics.current.status
        ]
        return ChatHistoryStatus.plan("frames", facts).flatMap(ChatHistoryStatus.frames) ?? RightFrames(width: 0)
    }

    public static func pinFrame(_ icon: CGSize) -> CGRect {
        let facts: Value = ["icon": ChatHistoryStatus.size(icon), "height": .double(Double(rightHeight)), "m": ChatHistoryMetrics.current.status]
        return ChatHistoryStatus.plan("pin", facts).flatMap { ChatHistoryStatus.rect($0["icon"]) } ?? CGRect(origin: .zero, size: icon)
    }

    public static var effectLead: CGFloat {
        rightFrames(Right(effect: true), isIncoming: true, rightToLeft: false).effect?.maxX ?? 0
    }

    public static func lastLine(_ text: LoomHostTextLayout) -> (width: CGFloat, single: Bool)? {
        guard let line = text.lines.last, timeFollows(lineIsRTL: line.isRightToLeft) else { return nil }
        return (ceil(line.trimmedWidth), text.lines.count == 1)
    }

    public static func timeFollows(lineIsRTL: Bool) -> Bool {
        lineIsRTL == LoomView.interfaceRightToLeft
    }

    public static func textColumn(width: CGFloat, incoming: Bool, list: Bool, avatarColumn: Bool, vertical: Bool, webpage: Bool,
                                  chrome: Chrome, buttons: Int, right: CGFloat, date: CGFloat?) -> LoomRecord {
        let facts: Value = ["m": ChatHistoryMetrics.current.textLayout, "width": .double(width), "incoming": .bool(incoming),
                            "list": .bool(list), "avatarColumn": .bool(avatarColumn), "vertical": .bool(vertical),
                            "webpage": .bool(webpage), "avatar": .double(chrome.avatarInset), "wideAvatar": .double(chrome.wideAvatarInset),
                            "buttons": .int(buttons), "right": .double(right), "date": date.map { .double($0) } ?? .null,
                            "forward": .double(chrome.forwardInset), "after": .double(chrome.forwardTrailingInset)]
        return ChatHistoryStatus.plan("textColumn", facts) ?? LoomRecord()
    }

    public init(_ input: Input) {
        let chrome = input.chrome
        rightFrames = input.right.map { Self.rightFrames($0, isIncoming: input.isIncoming, isList: input.isList, leading: chrome.rightLead) }
        rightSize = rightFrames?.size ?? .zero
        let column = Self.textColumn(width: input.rowWidth, incoming: input.isIncoming, list: input.isList, avatarColumn: input.listAvatarColumn,
                                     vertical: input.verticalMonoforum, webpage: input.webpage != nil, chrome: chrome, buttons: input.sideButtons,
                                     right: rightSize.width, date: input.listDateWidth)
        leading = column["lead"]?.isTruthy == true
        blockWidth = column["block"]?.asFiniteDouble ?? 0
        let reply = input.reply
        if input.isList {
            reply?.measureList(blockWidth: blockWidth, contentWidth: input.text.size.width)
        } else {
            reply?.measureBubble(blockWidth: blockWidth)
        }
        let size = ChatHistoryStatus.size
        let last = input.text.lastLine.map { Value.list([.double($0.width), .bool($0.single)]) } ?? .null
        let reactions = input.reactions.map { Value.list([.double($0.lastLineWidth), .bool($0.oneLine)]) } ?? .null
        let facts: Value = [
            "m": ChatHistoryMetrics.current.textLayout, "width": .double(input.rowWidth), "list": .bool(input.isList),
            "stamp": size(rightSize), "date": input.listDateWidth.map { .double($0) } ?? .null, "selecting": .bool(input.selecting),
            "text": size(input.text.size), "last": last, "forces": .bool(input.text.forcesLine),
            "reactions": size(input.reactions?.size), "reactionLine": reactions, "fact": size(input.factCheck),
            "webpage": size(input.webpage), "above": .bool(input.webpageAbove), "badge": size(input.visibilityBadge),
            "preview": size(input.replySize), "tight": .bool(input.tightTop), "markup": .bool(input.widensForMarkup),
            "centered": .bool(input.centeredThread), "delta": .double(input.heightDelta), "header": .double(chrome.headerHeight),
            "name": .double(chrome.nameWidth), "forward": .double(chrome.forwardInset), "forwardWidth": .double(chrome.forwardWidth),
            "commentsWidth": .double(chrome.commentsWidth), "comments": .double(chrome.commentsHeight), "bottom": .double(chrome.bottomHeight)
        ]
        let layout: Value = ["data": facts, "column": .record(column), "reply": size(reply?.model.size)]
        let body = ChatHistoryStatus.plan("textBody", layout) ?? LoomRecord()
        if let fill = body["fill"]?.asFiniteDouble { reply?.model.measureSize(fill) }
        let row: Value = ["data": facts, "column": .record(column), "body": .record(body),
                          "reply": size(reply?.model.size), "inset": .double(Double(reply?.contentInset ?? 0))]
        let plan = ChatHistoryStatus.plan("textRow", row) ?? LoomRecord()
        height = plan["height"]?.asFiniteDouble ?? 0
        bubbleFrame = ChatHistoryStatus.rect(plan["bubble"]) ?? .zero
        contentFrame = ChatHistoryStatus.rect(plan["content"]) ?? .zero
        contentSize = contentFrame.size
        stampFrame = ChatHistoryStatus.rect(plan["stamp"]) ?? .zero
        visibilityBadgeFrame = ChatHistoryStatus.rect(plan["badge"])
        reply?.place(content: contentFrame, incoming: leading, bubbled: !input.isList, headerHeight: plan["header"]?.asFiniteDouble ?? 0,
                     top: column["top"]?.asFiniteDouble ?? 0)
    }

    public static func monoforumLeadingInset(vertical: Bool, isIncoming: Bool, isList: Bool) -> CGFloat {
        vertical && (isIncoming || isList) ? 89 : 0
    }
}
