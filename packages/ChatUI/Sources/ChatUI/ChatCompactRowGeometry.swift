import Cocoa
import CoreText
import LoomUI

struct ChatCompactRowGeometry: Equatable {
    struct Right: Equatable {
        var date: CGSize?
        var state: CGSize?
        var read: CGSize?
        var sending = false
        var failed: CGSize?
        var effect = false
        var hidesDate = false
    }

    struct Reactions: Equatable {
        var size: CGSize
        var lastLineWidth: CGFloat
        var oneLine: Bool
    }

    static let reactionsInset: CGFloat = 7
    static let factCheckInset: CGFloat = 7
    static let webpageInset: CGFloat = 7
    static let webpageBlockWidth: CGFloat = 340
    static let webpageAboveInset: CGFloat = 2

    struct Body {
        var size: CGSize
        var lastLine: (width: CGFloat, single: Bool)?
        var forcesLine = false

        init(size: CGSize, lastLine: (width: CGFloat, single: Bool)?, forcesLine: Bool) {
            self.size = size
            self.lastLine = lastLine
            self.forcesLine = forcesLine
        }

        init(_ text: LoomHostTextLayout) {
            size = text.size
            lastLine = ChatCompactRowGeometry.lastLine(text)
            forcesLine = text.lines.last?.chatFirstRunIsRTL ?? false
        }
    }

    struct Input {
        var rowWidth: CGFloat
        var isIncoming: Bool
        var sideButtons: Int
        var text: Body
        var right: Right?
        var chrome: ChatCompactCardGeometry.Chrome = .none
        var isList = false
        var listAvatarColumn = true
        var selecting = false
        var listDateWidth: CGFloat? = nil
        var reactions: Reactions? = nil
        var reply: ChatCompactReply? = nil
        var replySize: CGSize? = nil
        var verticalMonoforum = false
        var widensForMarkup = false
        var factCheck: CGSize? = nil
        var webpage: CGSize? = nil
        var webpageAbove = false
        var centeredThread = false
        var tightTop = false
        var heightDelta: CGFloat = 0
        var visibilityBadge: CGSize? = nil
    }

    struct RightFrames: Equatable {
        var date: CGRect?
        var state: CGRect?
        var read: CGRect?
        var sending: CGRect?
        var failed: CGRect?
        var effect: CGRect?
        var width: CGFloat

        var size: CGSize { CGSize(width: width, height: width > 0 ? ChatCompactRowGeometry.rightHeight : 0) }

        func offsetBy(dx: CGFloat, dy: CGFloat) -> RightFrames {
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

    let blockWidth: CGFloat
    let contentSize: CGSize
    let rightFrames: RightFrames?
    let rightSize: CGSize
    let height: CGFloat
    let bubbleFrame: CGRect
    let contentFrame: CGRect
    let stampFrame: CGRect
    let visibilityBadgeFrame: CGRect?

    static let leftInset: CGFloat = 13
    static let topOffset: CGFloat = 10
    static let bubbleInset: CGFloat = 11
    static let additionInset: CGFloat = 6
    static let rightInset: CGFloat = 12
    static let rightHeight: CGFloat = 16
    static let dateGap: CGFloat = 10
    static let minBlockWidth: CGFloat = 450
    static let tightTop: CGFloat = 2

    static var innerInset: CGFloat { bubbleInset * 2 + additionInset }

    static func blockWidth(rowWidth: CGFloat, sideButtons: Int) -> CGFloat {
        let temp = rowWidth - leftInset - innerInset - (20 + 10 + additionInset) - 20 - 35 * CGFloat(sideButtons)
        return min(temp, minBlockWidth)
    }

    static let listColumnMaxWidth: CGFloat = 800
    static let listAvatarColumn: CGFloat = 36 + 10
    static let listLeftInset: CGFloat = leftInset + listAvatarColumn
    static let listTopOffset: CGFloat = 6

    static func listLeftInset(avatarColumn: Bool) -> CGFloat {
        avatarColumn ? listLeftInset : leftInset
    }

    static func listBlockWidth(rowWidth: CGFloat, rightWidth: CGFloat, dateWidth: CGFloat? = nil, leadingInset: CGFloat = 0, avatarColumn: Bool = true) -> CGFloat {
        min(listColumnMaxWidth, rowWidth) - listLeftInset(avatarColumn: avatarColumn) - leadingInset - (dateWidth ?? rightWidth) - 44
    }

    static let listAuthorInset: CGFloat = 2

    static func rightFrames(_ right: Right, isIncoming: Bool, isList: Bool = false, leading: CGFloat = 0) -> RightFrames {
        let size = NSMakeSize(.greatestFiniteMagnitude, rightHeight)
        let stateIsEnd = !isList && !isIncoming
        var x = leading
        var frames = RightFrames(width: 0)
        if right.effect {
            var rect = size.bounds.focus(NSMakeSize(14, 14))
            rect.origin.x = 2
            rect.origin.y += 1
            frames.effect = rect
            x = max(x, rect.maxX)
        }
        if let failed = right.failed {
            var rect = size.bounds.focus(failed)
            rect.origin.x = x + 2
            frames.failed = rect
            x = rect.maxX
        }
        func date() -> CGRect? {
            guard !right.hidesDate, let date = right.date else { return nil }
            var rect = size.bounds.focus(date)
            rect.origin.x = x + 2
            x = rect.maxX
            return rect
        }
        if stateIsEnd {
            frames.date = date()
        }
        if let state = right.state {
            var rect = size.bounds.focus(state)
            rect.origin.x = x + 2
            x = rect.maxX
            frames.state = rect
        }
        if right.state != nil, let read = right.read {
            var rect = size.bounds.focus(read)
            rect.origin.x = x - 8
            x = rect.maxX
            frames.read = rect
        }
        if right.sending {
            var rect = size.bounds.focus(NSMakeSize(12, 12))
            rect.origin.x = x + 2
            x = rect.maxX
            frames.sending = rect
        }
        if !stateIsEnd {
            if frames.read == nil && (frames.state != nil || frames.sending != nil) {
                x += 4
            }
            frames.date = date()
        }
        if right.hidesDate {
            frames.width = x > 0 ? x + 1 : 0
            return frames
        }
        var rightmost: CGRect?
        for rect in [frames.state, frames.read, frames.sending, frames.date] {
            guard let rect else { continue }
            if let current = rightmost {
                if current.maxX < rect.maxX { rightmost = rect }
            } else {
                rightmost = rect
            }
        }
        var max = rightmost ?? .zero
        if max == frames.state || max == frames.sending {
            max.origin.x += 4
        }
        frames.width = max.maxX + 1
        return frames
    }

    static func lastLine(_ text: LoomHostTextLayout) -> (width: CGFloat, single: Bool)? {
        guard let line = text.lines.last, !line.chatFirstRunIsRTL else { return nil }
        return (line.chatTrimmedWidth, text.lines.count == 1)
    }

    init(_ input: Input) {
        let chrome = input.chrome
        let isList = input.isList
        let leadingInset = Self.monoforumLeadingInset(vertical: input.verticalMonoforum, isIncoming: input.isIncoming, isList: isList)
        let frames = input.right.map { Self.rightFrames($0, isIncoming: input.isIncoming, isList: isList, leading: chrome.rightLead) }
        let rightSize = frames?.size ?? .zero
        let fullBlockWidth = isList ? Self.listBlockWidth(rowWidth: input.rowWidth, rightWidth: rightSize.width, dateWidth: input.listDateWidth, leadingInset: leadingInset,
                                                          avatarColumn: input.listAvatarColumn) - chrome.forwardInset - chrome.forwardTrailingInset
            : Self.textBlockWidth(rowWidth: input.rowWidth - chrome.forwardInset, avatarInset: chrome.avatarInset, verticalMonoforum: input.verticalMonoforum,
                                  isIncoming: input.isIncoming, sideButtons: input.sideButtons) - chrome.forwardTrailingInset
        let blockWidth: CGFloat
        if !isList, input.webpage != nil {
            let unforwarded = Self.textBlockWidth(rowWidth: input.rowWidth, avatarInset: chrome.avatarInset, verticalMonoforum: input.verticalMonoforum,
                                                  isIncoming: input.isIncoming, sideButtons: input.sideButtons)
            blockWidth = min(unforwarded, Self.webpageBlockWidth) - chrome.forwardInset - chrome.forwardTrailingInset
        } else {
            blockWidth = fullBlockWidth
        }
        let leftInset = (isList ? Self.listLeftInset(avatarColumn: input.listAvatarColumn) : Self.leftInset + chrome.avatarInset) + leadingInset
        let topOffset = isList ? Self.listTopOffset : Self.topOffset
        let reply = input.reply
        if isList {
            reply?.measureList(blockWidth: blockWidth, contentWidth: input.text.size.width)
        } else {
            reply?.measureBubble(blockWidth: blockWidth)
        }
        let titleWidth = max(chrome.forwardWidth, chrome.nameWidth - 8, isList ? 0 : min(200, reply?.model.size.width ?? 0))
        var contentSize = input.text.size
        if let webpage = input.webpage {
            contentSize.width = max(contentSize.width, webpage.width)
            contentSize.height += webpage.height + Self.webpageInset
        }
        let webpageBelowText = input.webpage != nil && !input.webpageAbove
        let lastLine: (width: CGFloat, single: Bool)?
        if let reactions = input.reactions {
            lastLine = (width: reactions.lastLineWidth, single: reactions.oneLine)
        } else if webpageBelowText {
            lastLine = nil
        } else if let factCheck = input.factCheck {
            lastLine = (width: factCheck.width, single: false)
        } else {
            lastLine = input.text.lastLine
        }

        var additional: CGFloat?
        if let lastLine {
            if lastLine.single {
                if leftInset + chrome.forwardInset + lastLine.width + (rightSize.width + Self.dateGap) > blockWidth {
                    additional = rightSize.height
                }
            } else if max(contentSize.width, titleWidth, input.reactions?.size.width ?? 0) < lastLine.width + (rightSize.width + Self.dateGap) {
                additional = rightSize.height
            }
        } else if input.text.forcesLine || (input.webpage != nil && !input.webpageAbove) {
            additional = rightSize.height
        }

        if !isList, additional != nil, contentSize.width < rightSize.width {
            contentSize.width = rightSize.width
        }

        var width = contentSize.width
        if additional == nil && rightSize.width > 0, let lastLine, lastLine.single {
            width = max(width, lastLine.width)
            if width + rightSize.width < blockWidth {
                if lastLine.width + rightSize.width > contentSize.width {
                    width += rightSize.width + Self.dateGap + Self.bubbleInset * 2
                } else {
                    width += Self.innerInset
                }
            } else {
                let add = lastLine.width + rightSize.width + Self.dateGap - width
                if add > 0 { width += add }
                width += Self.innerInset
            }
        } else {
            width += Self.innerInset
        }
        width = max(max(chrome.nameWidth, chrome.forwardWidth) + Self.innerInset, width)
        if !isList, let badge = input.visibilityBadge {
            width = max(width, badge.width + Self.innerInset)
        }
        if let reactions = input.reactions {
            width = max(reactions.size.width + Self.innerInset, width)
        }
        if let factCheck = input.factCheck {
            width = max(factCheck.width + Self.innerInset, width)
        }
        width = max(8 + Self.innerInset, width)
        if let reply = input.replySize, !isList { width = max(width, reply.width + Self.innerInset) }
        width = max(width, chrome.commentsWidth)
        if input.widensForMarkup, input.text.size.width < 200 {
            width = max(width, blockWidth)
        }

        if !isList, let reply {
            let fill = width - Self.innerInset
            if reply.model.size.width < fill {
                reply.model.measureSize(fill, sizeToFit: false)
            }
            width = max(width, reply.model.size.width + Self.innerInset)
        }
        let visibilityInset = input.visibilityBadge?.height ?? 0
        var contentTop = topOffset + chrome.headerHeight + visibilityInset + (reply?.contentInset ?? 0) + (input.replySize.map { max(34, $0.height) + 8 } ?? 0)
        if input.tightTop, !isList, contentTop == topOffset { contentTop = Self.tightTop }
        if input.webpageAbove, !isList { contentTop += Self.webpageAboveInset }
        var height = contentSize.height + topOffset + contentTop + (isList ? 0 : additional ?? 0) + input.heightDelta
        if isList, input.listDateWidth != nil { height += Self.listAuthorInset }
        if let reactions = input.reactions { height += Self.reactionsInset + reactions.size.height }
        if let factCheck = input.factCheck { height += factCheck.height + Self.factCheckInset }
        height = max(rightSize.height + 8, height)
        height += chrome.commentsHeight + chrome.bottomHeight

        let layout = CGRect(x: leftInset, y: 2, width: width, height: height - 4 - chrome.bottomHeight)
        let bubble = ChatRowGeometry.bubbleFrame(.init(rowWidth: input.rowWidth, layoutFrame: layout, leftInset: input.isIncoming ? 0 : Self.leftInset + leadingInset,
                                                      isIncoming: input.isIncoming, isCenteredThread: input.centeredThread))
        let content = ChatRowGeometry.contentFrame(.init(offset: CGPoint(x: leftInset + (isList ? chrome.forwardInset : 0), y: contentTop), size: contentSize, bubbleFrame: bubble,
                                                         isBubbled: !isList, isIncoming: input.isIncoming, bubbleInset: Self.bubbleInset, additionInset: Self.additionInset))
        var stamp = ChatRowGeometry.Timestamp()
        stamp.rowWidth = input.rowWidth
        stamp.size = rightSize
        stamp.rightInset = isList && input.selecting ? 44 : Self.rightInset
        stamp.topOffset = topOffset
        stamp.bubbleFrame = bubble
        stamp.contentFrame = content
        stamp.isBubbled = !isList
        stamp.hasBubble = !isList
        stamp.isIncoming = input.isIncoming
        stamp.bubbleInset = Self.bubbleInset
        stamp.additionInset = Self.additionInset
        stamp.commentsHeight = chrome.commentsHeight

        reply?.place(content: content, incoming: input.isIncoming, bubbled: !isList, headerHeight: chrome.headerHeight + visibilityInset - (isList && input.listDateWidth != nil ? Self.listAuthorInset : 0), top: topOffset)
        self.blockWidth = blockWidth
        self.contentSize = contentSize
        self.rightFrames = frames
        self.rightSize = rightSize
        self.height = height
        self.bubbleFrame = bubble
        self.contentFrame = content
        self.stampFrame = ChatRowGeometry.timestampFrame(stamp)
        self.visibilityBadgeFrame = input.visibilityBadge.map {
            CGRect(origin: CGPoint(x: isList ? leftInset : content.minX, y: topOffset + chrome.headerHeight), size: $0)
        }
    }

    static func monoforumLeadingInset(vertical: Bool, isIncoming: Bool, isList: Bool) -> CGFloat {
        vertical && (isIncoming || isList) ? 89 : 0
    }

    static func textBlockWidth(rowWidth: CGFloat, avatarInset: CGFloat, verticalMonoforum: Bool, isIncoming: Bool, sideButtons: Int) -> CGFloat {
        let leading = monoforumLeadingInset(vertical: verticalMonoforum, isIncoming: isIncoming, isList: false)
        let width = blockWidth(rowWidth: rowWidth - avatarInset - leading, sideButtons: sideButtons)
        return verticalMonoforum && !isIncoming ? width - 80 : width
    }
}
