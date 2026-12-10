import Cocoa
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

extension ChatCompactStickerLocationRow {
    var stampMarks: [ChatLoomTextBubble.Check] {
        let stamp = self.stamp
        return stampParts.marks.map { .init(image: $0.image, frame: $0.frame.offsetBy(dx: stamp.minX, dy: stamp.minY)) }
    }

    var dateFrame: CGRect? { stampParts.date?.offsetBy(dx: stamp.minX, dy: stamp.minY) }
    var effectFrame: CGRect? { stampParts.effect?.offsetBy(dx: stamp.minX, dy: stamp.minY) }
    var stakeFrame: CGRect? { stampParts.stake?.offsetBy(dx: stamp.minX, dy: stamp.minY) }
    var editFrame: CGRect? { stampParts.edit?.offsetBy(dx: stamp.minX, dy: stamp.minY) }
    var paidFrame: CGRect? { stampParts.paid?.offsetBy(dx: stamp.minX, dy: stamp.minY) }
    var authorFrame: CGRect? {
        author.map { CGRect(origin: CGPoint(x: contentLeft - forwardInset, y: contentTop), size: $0.layoutSize) }
    }
    var avatarFrame: CGRect {
        ChatRowGeometry.avatarFrame(leftInset: ChatCompactRowGeometry.leftInset, rowHeight: height, isBubbled: false)
    }
    var stampColor: NSColor { blurStamp ? presentation.blurServiceColor : presentation.chatServiceItemColor }

    func drawnChrome() -> ChatLoomDrawnRowChrome {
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
            if let label = edit?.label, let frame = editFrame {
                chrome.parts.append(.init(suffix: "le", text: .init(label, drawingSize: frame.size, origin: frame.origin)))
            }
            if let paid, let frame = paidFrame {
                chrome.parts.append(.init(suffix: "lpd", text: .init(paid.count, drawingSize: frame.size, origin: frame.origin)))
            }
            chrome.marks += stampMarks
            if let channel = listChannel {
                let stamp = self.stamp
                chrome.marks.append(.init(image: channel.viewsIcon, frame: channel.viewsImageFrame.offsetBy(dx: stamp.minX, dy: stamp.minY)))
                chrome.parts.append(.init(suffix: "lv", text: .init(channel.views, drawingSize: channel.viewsFrame.size,
                                                                  origin: channel.viewsFrame.origin.offsetBy(dx: stamp.minX, dy: stamp.minY))))
                if let signature = channel.signature, let frame = channel.signatureFrame {
                    chrome.parts.append(.init(suffix: "lp", text: .init(signature, drawingSize: frame.size, origin: frame.origin.offsetBy(dx: stamp.minX, dy: stamp.minY))))
                }
                chrome.families.insert(.status)
            }
            if let comments {
                let height = ChatCompactChrome.Comments.height
                let content = chromeContent
                _ = chrome.addComments(comments.drawn(bubbleMode: false),
                                       frame: CGRect(x: content.minX, y: self.height - 2 - height, width: max(content.width, comments.width + 10), height: height))
            }
            if let author, let frame = authorFrame {
                chrome.parts.append(.init(suffix: "ln", text: .init(author, drawingSize: frame.size, origin: frame.origin)))
                chrome.regions.append((.senderName, frame))
                chrome.families.insert(.links)
            }
            if showsAvatar, let peer {
                let frame = avatarFrame
                if peer.isPremium && peer.hasVideo {
                    chrome.media.append(.init(kind: "avatar", frame: frame))
                } else {
                    chrome.avatars.append(.init(peer: peer, message: parent, name: ChatLoomDrawnChromeAvatars.name(peer, message: parent),
                                               frame: frame, border: 0, borderColor: nil))
                }
                chrome.regions.append((.avatar, frame))
                chrome.families.insert(.avatars)
            }
        }
        if let effect = historyMessageEffect, let effectFrame {
            if !chrome.addEffectBadge(effect, row: self, frame: effectFrame) {
                let layout = TextViewLayout(.initialize(string: effect.emoticon, font: .normal(10)))
                layout.measure(width: .greatestFiniteMagnitude)
                let box = effectFrame.offsetBy(dx: -1, dy: 0)
                let inner = CGRect(origin: .zero, size: box.size).focus(layout.layoutSize)
                let origin = CGPoint(x: box.minX + inner.minX, y: box.minY + inner.minY)
                chrome.parts.append(.init(suffix: "ce", text: .init(layout, drawingSize: layout.layoutSize, origin: origin)))
            }
            chrome.regions.append((.effect, effectFrame))
            chrome.families.insert(.effects)
        }
        return chrome
    }
}

extension ChatCompactStickerItem {
    func drawnSticker(textOffset: CGFloat) -> ChatLoomDrawnSticker {
        let content = geometry.content
        var result = ChatLoomDrawnSticker(kind: kind, content: content)
        result.families = ChatLoomDrawnSticker.family(kind)
        result.background = isBubbled ? nil : presentation.chatBackground
        result.regions.append((.media, content))
        if isBubbled {
            result.pill = .init(frame: stamp.offsetBy(dx: -content.minX, dy: -content.minY), color: stampColor, blur: blurStamp)
            if let dateFrame {
                result.parts.append(.init(suffix: "d", text: .init(date, drawingSize: dateFrame.size, origin: dateFrame.origin), slot: .pill))
            }
            if let stake, let frame = stakeFrame {
                result.parts.append(.init(suffix: "s", text: .init(stake, drawingSize: frame.size, origin: frame.origin), slot: .pill))
            }
            if let label = edit?.label, let frame = editFrame {
                result.parts.append(.init(suffix: "e", text: .init(label, drawingSize: frame.size, origin: frame.origin), slot: .pill))
            }
            if let paid, let frame = paidFrame {
                result.parts.append(.init(suffix: "pd", text: .init(paid.count, drawingSize: frame.size, origin: frame.origin), slot: .pill))
            }
            result.marks = stampMarks.map { .init(check: $0, slot: .pill) }
            result.regions.append((.status, stamp))
        }
        if let emoji {
            let origin = content.origin.offsetBy(dx: textOffset, dy: 0)
            let size = emoji.layoutSize
            result.parts.append(.init(suffix: "t", text: .init(emoji, drawingSize: size, origin: origin), slot: .row, bigEmoji: true))
            result.texts.append(.init(frame: CGRect(origin: origin, size: size), layout: emoji, role: .body))
        }
        if let author, let frame = authorFrame {
            result.texts.append(.init(frame: frame, layout: author, role: .name, selectable: false))
        }
        if let forward = bubbleForward, let frame = bubbleForwardFrame {
            let index = result.boxes.count
            result.boxes.append(.init(frame: frame, color: presentation.colors.bubbleBackground_incoming, tint: nil, radius: .cornerRadius))
            let origin = ChatLoomDrawnSticker.centered(forward.layoutSize, in: frame.size)
            result.parts.append(.init(suffix: "f", text: .init(forward, drawingSize: forward.layoutSize, origin: origin), slot: .box(index)))
            result.texts.append(.init(frame: CGRect(origin: CGPoint(x: frame.minX + origin.x, y: frame.minY + origin.y), size: forward.layoutSize),
                                      layout: forward, role: .forward, selectable: false))
            result.regions.append((.forwardName, frame))
            result.families.insert(.headers)
            if bubbleForwardHasLink {
                result.families.insert(.links)
            }
        }
        if let dateFrame {
            result.texts.append(.init(frame: isBubbled ? dateFrame : stamp, layout: date, role: .time, selectable: false))
        }
        if let rect = reactionsFrame {
            result.families.insert(.reactions)
            result.reactions = rect
            result.regions.append((.reactions, rect))
        }
        var chrome = drawnChrome()
        if let photo = bubbleForwardPhoto, let frame = bubbleForwardFrame, let forward = bubbleForward {
            let origin = ChatLoomDrawnSticker.centered(forward.layoutSize, in: frame.size)
            let rect = CGRect(origin: CGPoint(x: frame.minX + origin.x + photo.offset.x, y: frame.minY + origin.y + photo.offset.y).toScreenPixel, size: CGSize(width: 14, height: 14))
            chrome.avatars.append(.init(peer: photo.peer, message: parent, name: ChatLoomDrawnChromeAvatars.name(photo.peer, message: parent),
                                        frame: rect, border: 0, borderColor: nil))
            chrome.regions.append((.forwardPhoto, rect))
            chrome.families.insert(.avatars)
        }
        if let forward = listForward {
            forward.append(message: parent, authorHeight: author?.layoutSize.height, bubble: geometry.bubble, rowHeight: height,
                           incoming: isIncoming, suffix: "cf", to: &chrome)
        }
        if let badge = visibilityBadge {
            let x = !isBubbled ? contentLeft - forwardInset : isIncoming ? content.minX : content.maxX - badge.size.width
            let frame = CGRect(origin: CGPoint(x: x, y: contentTop + authorHeaderHeight + forwardHeight), size: badge.size)
            badge.add(frame: frame, to: &chrome)
        }
        result.chrome = chrome.isEmpty ? nil : chrome
        result.regions += chrome.regions
        result.families.formUnion(chrome.families)
        result.insertAnchor = (isIncoming ? geometry.bubble.minX : oldWidth - 20) / oldWidth
        result.animatesInsert = isBubbled && !TelegramUtilsHooks.shared.isLite(.animations)
        return result
    }
}
