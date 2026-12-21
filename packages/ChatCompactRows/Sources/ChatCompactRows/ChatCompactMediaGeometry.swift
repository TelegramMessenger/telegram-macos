import QuartzCore
import ChatCore
import LoomCore
import LoomUI
import LoomAppKit; import FoundationUtils

public struct ChatCompactMediaGeometry: Equatable {
    public let height: CGFloat
    public let bubble: CGRect
    public let media: CGRect
    public let stamp: CGRect
    public let date: CGRect
    public let state: CGRect?
    public let read: CGRect?
    public let caption: CGRect?
    public let reactions: CGRect?
    public var sending: CGRect?
    public var failed: CGRect?
    public var visibilityBadgeFrame: CGRect?
    public var leading: Bool?

    public private(set) var hasBubble = false
    public private(set) var overlaysTime = false

    public static var cornerInset: CGFloat { ChatHistoryMetrics.current.mediaCornerInset }

    public static func headerLeading(hasBubble: Bool) -> CGFloat {
        hasBubble ? ChatCompactRowGeometry.bubbleInset : 0
    }
    public static let position: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]

    private init(height: CGFloat, bubble: CGRect, media: CGRect, stamp: CGRect, right: ChatCompactRowGeometry.RightFrames?,
                 caption: CGRect?, reactions: CGRect?, visibilityBadgeFrame: CGRect? = nil) {
        self.height = height
        self.bubble = bubble
        self.media = media
        self.stamp = stamp
        date = right?.date ?? .zero
        state = right?.state
        read = right?.read
        sending = right?.sending
        failed = right?.failed
        self.caption = caption
        self.reactions = reactions
        self.visibilityBadgeFrame = visibilityBadgeFrame
    }

    private init(plan: LoomRecord) {
        let rect = ChatHistoryStatus.rect
        let stamp = rect(plan["stamp"]) ?? .zero
        let right: ChatCompactRowGeometry.RightFrames?
        if case let .record(parts)? = plan["right"] { right = ChatHistoryStatus.frames(parts) } else { right = nil }
        self.init(height: plan["height"]?.asFiniteDouble ?? 0, bubble: rect(plan["bubble"]) ?? .zero,
                  media: rect(plan["media"]) ?? .zero, stamp: stamp,
                  right: right?.offsetBy(dx: plan["rightX"]?.asFiniteDouble ?? 0, dy: stamp.minY),
                  caption: rect(plan["caption"]), reactions: rect(plan["reactions"]), visibilityBadgeFrame: rect(plan["badge"]))
        leading = plan["leading"]?.isTruthy == true
    }

    public init(list: ChatCompactChrome.List, width: CGFloat, size: CGSize, header: ChatCompactChrome.List.Header?, captionSize: CGSize?, commentsHeight: CGFloat = 0, invert: Bool = false, visibilityBadge: CGSize? = nil, reactions: CGSize? = nil) {
        let plan = list.contentPlan(size: size, header: header, media: true, width: width, details: [
            "caption": ChatHistoryStatus.size(captionSize), "comments": .double(commentsHeight), "invert": .bool(invert),
            "badge": ChatHistoryStatus.size(visibilityBadge), "reactions": ChatHistoryStatus.size(reactions)
        ])
        let rect = ChatHistoryStatus.rect
        let stamp = rect(plan["stamp"]) ?? .zero
        self.init(height: plan["height"]?.asFiniteDouble ?? 0, bubble: .zero, media: rect(plan["media"]) ?? .zero, stamp: stamp,
                  right: list.right.offsetBy(dx: stamp.minX, dy: stamp.minY), caption: rect(plan["caption"]),
                  reactions: rect(plan["reactions"]), visibilityBadgeFrame: rect(plan["badge"]))
    }

    public init(width: CGFloat, size: CGSize, incoming: Bool, hasBubble: Bool, blockWidth: CGFloat, date: CGSize,
         state: CGSize?, read: CGSize?, sending: Bool = false, failed: CGSize? = nil, caption: ChatCompactCaption.Layout?, reply: ChatCompactReply? = nil, chrome: ChatCompactCardGeometry.Chrome, reactions: CGSize? = nil, reactionsInside: Bool = false, invert: Bool = false, comments: CGSize? = nil, visibilityBadge: CGSize? = nil, overlayOnLeft: Bool = false) {
        let dimensions = ChatHistoryStatus.size
        let metrics = ChatHistoryMetrics.current
        if hasBubble {
            reply?.measureBubble(blockWidth: blockWidth, fillWidth: size.width - metrics.bubblePadding * 2, fullBleed: true)
        }
        let facts: Value = [
            "m": metrics.mediaLayout, "width": .double(width), "size": dimensions(size), "incoming": .bool(incoming),
            "bubble": .bool(hasBubble), "header": .double(chrome.headerHeight), "bottom": .double(chrome.bottomHeight),
            "avatar": .double(chrome.avatarInset), "wideAvatar": .double(chrome.wideAvatarInset), "centered": .bool(chrome.centeredThread),
            "caption": dimensions(caption?.size), "last": .double(Double(caption?.lastLine?.width ?? blockWidth)),
            "empty": .bool(caption?.host?.lines.isEmpty == true), "invert": .bool(invert),
            "reply": reply.map { .double($0.contentInset) } ?? .null, "badge": dimensions(visibilityBadge),
            "comments": dimensions(comments), "reactions": dimensions(reactions), "inside": .bool(reactionsInside),
            "date": dimensions(date), "state": dimensions(state), "read": dimensions(read), "failed": dimensions(failed),
            "sending": .bool(sending), "leading": .double(chrome.rightLead), "left": .bool(overlayOnLeft),
            "rtl": .bool(LoomView.interfaceRightToLeft), "retina": .bool(System.backingScale > 1),
            "height": .double(ChatCompactRowGeometry.rightHeight)
        ]
        let plan = ChatHistoryStatus.plan("mediaRow", facts) ?? LoomRecord()
        self.init(plan: plan)
        reply?.place(content: media, incoming: leading == true, bubbled: true, headerHeight: plan["header"]?.asFiniteDouble ?? 0,
                     top: plan["top"]?.asFiniteDouble ?? 0, elementsInset: plan["elements"]?.asFiniteDouble ?? 0)
        self.hasBubble = hasBubble
        overlaysTime = plan["overlay"]?.isTruthy == true
    }

    public init(_ geometry: ChatCompactCardGeometry, reactions: CGSize? = nil, captionSize: CGSize? = nil) {
        let media = geometry.contentFrame
        let stamp = geometry.stampFrame
        let right = geometry.rightFrames?.offsetBy(dx: stamp.minX, dy: stamp.minY)
        let details = ChatHistoryStatus.plan("mediaDetails", [
            "m": ChatHistoryMetrics.current.mediaLayout, "caption": ChatHistoryStatus.size(captionSize),
            "reactions": ChatHistoryStatus.size(reactions), "frame": [
                "x": .double(media.minX), "y": .double(media.minY), "w": .double(media.width), "h": .double(media.height)
            ]
        ])
        self.init(height: geometry.height, bubble: geometry.bubbleFrame, media: media, stamp: stamp, right: right,
                  caption: ChatHistoryStatus.rect(details?["caption"]), reactions: ChatHistoryStatus.rect(details?["reactions"]))
        leading = geometry.leading
    }

    public init(audioWidth width: CGFloat, contentSize: CGSize, incoming: Bool, round: Bool, canTranscribe: Bool, dateBelow: Bool,
         date: CGSize, state: CGSize?, read: CGSize?, reply: ChatCompactReply? = nil, chrome: ChatCompactCardGeometry.Chrome,
         captionSize: CGSize? = nil, bubbleWidth: CGFloat? = nil, comments: CGSize? = nil, sending: Bool = false, failed: CGSize? = nil, reactions: CGSize? = nil) {
        if !round {
            reply?.measureBubble(blockWidth: ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: chrome), fillWidth: contentSize.width)
        }
        let dimensions = ChatHistoryStatus.size
        var facts: LoomRecord = [
            "m": ChatHistoryMetrics.current.mediaLayout, "width": .double(width), "size": dimensions(contentSize),
            "incoming": .bool(incoming), "roundVideo": .bool(round), "transcribe": .bool(canTranscribe), "dateBelow": .bool(dateBelow),
            "header": .double(chrome.headerHeight), "name": .double(chrome.nameWidth), "avatar": .double(chrome.avatarInset),
            "wideAvatar": .double(chrome.wideAvatarInset), "centered": .bool(chrome.centeredThread),
            "reply": reply.map { .double($0.contentInset) } ?? .null, "replyWidth": reply.map { .double($0.model.size.width) } ?? .null,
            "bubbleWidth": bubbleWidth.map { .double($0) } ?? .null, "caption": dimensions(captionSize),
            "reactions": dimensions(reactions), "comments": dimensions(comments), "date": dimensions(date),
            "state": dimensions(state), "read": dimensions(read), "failed": dimensions(failed), "sending": .bool(sending),
            "leading": .double(chrome.rightLead), "height": .double(ChatCompactRowGeometry.rightHeight),
            "rtl": .bool(LoomView.interfaceRightToLeft), "retina": .bool(System.backingScale > 1)
        ]
        var plan = ChatHistoryStatus.plan("audioRow", .record(facts)) ?? LoomRecord()
        if let reply, let media = ChatHistoryStatus.rect(plan["media"]) {
            let side = plan["leading"]?.isTruthy == true
            if round {
                if reply.model.isSideAccessory {
                    reply.measureSide(width: width, content: media.offsetBy(dx: plan["measureX"]?.asFiniteDouble ?? 0, dy: 0),
                                      incoming: side, sideAction: chrome.sideButtons > 0)
                } else {
                    reply.measureBubble(blockWidth: ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: chrome),
                                        fillWidth: plan["fillWidth"]?.asFiniteDouble ?? 0, fullBleed: true)
                }
            }
            reply.place(content: media, incoming: side, bubbled: true, headerHeight: chrome.headerHeight,
                        top: plan["top"]?.asFiniteDouble ?? 0, sideAction: round && chrome.sideButtons > 0)
            if round && reply.model.isSideAccessory {
                facts["replyBottom"] = .double(reply.frame.maxY)
                plan = ChatHistoryStatus.plan("audioRow", .record(facts)) ?? plan
            }
        }
        self.init(plan: plan)
    }
}
