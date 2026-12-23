import Foundation
import ChatCore
import ChatDrawnRows
import InputTextView
import TelegramTheme
import TelegramUtils
import ChatModeTypes

extension ChatCompactStickerLocationRow {
    public var stampMarks: [ChatLoomTextBubble.Check] {
        let stamp = self.stamp
        return stampParts.marks.map { .init(image: $0.image, frame: $0.frame.offsetBy(dx: stamp.minX, dy: stamp.minY)) }
    }

    public var dateFrame: CGRect? { stampParts.date?.offsetBy(dx: stamp.minX, dy: stamp.minY) }
    public var effectFrame: CGRect? { stampParts.effect?.offsetBy(dx: stamp.minX, dy: stamp.minY) }
    public var stakeFrame: CGRect? { stampParts.stake?.offsetBy(dx: stamp.minX, dy: stamp.minY) }
    public var authorFrame: CGRect? {
        author.map { CGRect(origin: CGPoint(x: contentLeft - forwardInset, y: contentTop), size: $0.layoutSize) }
    }
    public var avatarFrame: CGRect {
        ChatRowGeometry.avatarFrame(leftInset: ChatCompactRowGeometry.leftInset, rowHeight: height, isBubbled: false)
    }

    public func drawnChrome() -> ChatLoomDrawnRowChrome {
        var chrome = drawnMediaChrome
        if !isBubbled {
            if let forward = forwardHeader {
                forward.append(message: parent, authorHeight: author?.layoutSize.height, bubble: geometry.bubble, rowHeight: height,
                               incoming: isIncoming, suffix: "cf", to: &chrome)
            }
            delivery?.append(to: &chrome)
            chrome.families.insert(.listMode)
            if let dateFrame {
                chrome.parts.append(.init(suffix: "ld", text: .init(date, drawingSize: dateFrame.size, origin: dateFrame.origin)))
            }
            if let stake, let frame = stakeFrame {
                chrome.parts.append(.init(suffix: "ls", text: .init(stake, drawingSize: frame.size, origin: frame.origin)))
            }
            chrome.marks += stampMarks
            marks.append(to: &chrome, at: stamp)
            if let comments {
                _ = chrome.addComments(comments.drawn(bubbleMode: false), content: chromeContent, rowHeight: height)
            }
            if let author, let frame = authorFrame {
                chrome.parts.append(.init(suffix: "ln", text: .init(author, drawingSize: frame.size, origin: frame.origin), region: .senderName))
                chrome.families.insert(.links)
            }
            if showsAvatar, let peer {
                let frame = avatarFrame
                ChatCompactChrome.addAvatar(peer, message: parent, frame: frame,
                                            hosted: ChatCompactChrome.hostsListAvatar(peer, hasStories: false), to: &chrome)
            }
        }
        if let effect = historyMessageEffect, let effectFrame {
            if !chrome.addEffectBadge(effect, row: self, frame: effectFrame),
               let layout = ChatHostSelectableText(ChatTextSpans(effect.emoticon, color: .black, font: .normal(10)), width: 10_000, mode: .textView, mayItems: true) {
                let box = effectFrame.offsetBy(dx: -1, dy: 0)
                let inner = CGRect(origin: .zero, size: box.size).focus(layout.layoutSize)
                let origin = CGPoint(x: box.minX + inner.minX, y: box.minY + inner.minY)
                chrome.parts.append(.init(suffix: "ce", text: .init(layout, drawingSize: layout.layoutSize, origin: origin), region: .effect))
            }
            chrome.families.insert(.effects)
        }
        return chrome
    }
}

extension ChatCompactStickerItem {
    public func drawnSticker(textOffset: CGFloat) -> ChatLoomDrawnSticker {
        let content = geometry.content
        var result = ChatLoomDrawnSticker(kind: kind, content: content)
        result.families = ChatLoomDrawnSticker.family(kind)
        result.background = isBubbled ? nil : presentation.chatBackground
        result.regions.append((.media, content))
        if let placeholder = lockdownPlaceholder {
            result.hostsMedia = false
            let index = result.boxes.count
            result.boxes.append(.init(frame: content, color: presentation.colors.grayBackground, radius: 12))
            let origin = ChatLoomDrawnSticker.centered(placeholder.layoutSize, in: content.size)
            result.parts.append(.init(suffix: "lk", text: .init(placeholder, drawingSize: placeholder.layoutSize, origin: origin), slot: .box(index)))
        }
        if isBubbled {
            result.pill = .init(frame: stamp.offsetBy(dx: -content.minX, dy: -content.minY), blur: blurStamp)
            if let dateFrame {
                result.parts.append(.init(suffix: "d", text: .init(date, drawingSize: dateFrame.size, origin: dateFrame.origin), slot: .pill))
            }
            if let stake, let frame = stakeFrame {
                result.parts.append(.init(suffix: "s", text: .init(stake, drawingSize: frame.size, origin: frame.origin), slot: .pill))
            }
            result.marks = stampMarks
            result.regions.append((.status, stamp))
        }
        if let emoji {
            let origin = content.origin.offsetBy(dx: textOffset, dy: 0)
            let size = emoji.layoutSize
            result.parts.append(.init(suffix: "t", text: .init(emoji, drawingSize: size, origin: origin), slot: .body))
            result.texts.append(.init(frame: CGRect(origin: origin, size: size), layout: emoji, role: .body))
        }
        if let author, let frame = authorFrame {
            result.texts.append(.init(frame: frame, layout: author, role: .name, selectable: false))
        }
        let sideForward = bubbleForward.map { ($0, $0.side(of: content, leading: leading, y: contentTop - 1)) }
        if let (forward, side) = sideForward {
            let index = result.boxes.count
            result.boxes.append(.init(frame: side.frame, color: presentation.colors.bubbleBackground_incoming, radius: .cornerRadius))
            result.parts.append(.init(suffix: "f", text: .init(forward.text, drawingSize: side.name.size, origin: side.name.origin.offsetBy(dx: -side.frame.minX, dy: -side.frame.minY)),
                                      slot: .box(index)))
            result.texts.append(.init(frame: side.name, layout: forward.text, role: .forward, selectable: false))
            result.regions.append((.forwardName, side.frame))
            result.families.formUnion(forward.source.hasLink ? [.headers, .links] : .headers)
        }
        if let dateFrame {
            result.texts.append(.init(frame: isBubbled ? dateFrame : stamp, layout: date, role: .time, selectable: false))
        }
        if let rect = reactionsFrame {
            result.families.insert(.reactions)
            result.regions.append((.reactions, rect))
        }
        var chrome = drawnChrome()
        if let (forward, side) = sideForward { forward.appendPhoto(side.photo, message: parent, to: &chrome) }
        if let forward = listForward {
            forward.append(message: parent, authorHeight: author?.layoutSize.height, bubble: geometry.bubble, rowHeight: height,
                           incoming: isIncoming, suffix: "cf", to: &chrome)
        }
        if let badge = visibilityBadge {
            let x = !isBubbled ? contentLeft - forwardInset : leading ? content.minX : content.maxX - badge.size.width
            let frame = CGRect(origin: CGPoint(x: x, y: contentTop + authorHeaderHeight + forwardHeight), size: badge.size)
            badge.add(frame: frame, to: &chrome)
        }
        result.chrome = chrome.isEmpty ? nil : chrome
        result.regions += chrome.regions
        result.families.formUnion(chrome.families)
        result.insertAnchor = (leading ? geometry.bubble.minX : oldWidth - 20) / oldWidth
        result.animatesInsert = isBubbled && !TelegramUtilsHooks.shared.isLite(.animations)
        return result
    }
}
