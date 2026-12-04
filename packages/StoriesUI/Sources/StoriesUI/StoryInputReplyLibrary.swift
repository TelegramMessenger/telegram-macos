import Cocoa
import CoreGraphics
import TGUIKit
import Postbox
import TelegramCore
import LoomCore
import TelegramTheme
import TelegramUtils

extension NSColor {
    var storyInputHex: String {
        guard let color = usingColorSpace(.sRGB) else {
            return "#00000000"
        }
        func component(_ value: CGFloat) -> Int {
            return max(0, min(255, Int((value * 255).rounded())))
        }
        let value = String(format: "#%02x%02x%02x%02x", component(color.redComponent), component(color.greenComponent), component(color.blueComponent), component(color.alphaComponent))
        return value
    }
}

enum StoryInputActionState: Equatable {
    case empty(isVoice: Bool)
    case text
    case paid(Int64)
    case share
    case emoji
    case setPrice
    case starPrice(Int64)
    case starReactions(Int64, Bool, Int64?)

    var key: String {
        switch self {
        case let .empty(isVoice):
            return isVoice ? "empty.voice" : "empty.video"
        case .text:
            return "text"
        case let .paid(price):
            return "paid.\(price)"
        case .share:
            return "share"
        case .emoji:
            return "emoji"
        case .setPrice:
            return "setPrice"
        case let .starPrice(value):
            return "starPrice.\(value)"
        case let .starReactions(value, pending, _):
            return "starReactions.\(value).\(pending)"
        }
    }

    var icon: (normal: StoryInputIcon, pressed: StoryInputIcon)? {
        switch self {
        case let .empty(isVoice):
            return isVoice ? (.voice, .voicePressed) : (.videoMessage, .videoMessagePressed)
        case .text:
            return (.send, .sendPressed)
        case .share:
            return (.share, .sharePressed)
        case .emoji:
            return (.emoji, .emojiPressed)
        case .setPrice:
            return (.setPrice, .setPricePressed)
        case .paid, .starPrice, .starReactions:
            return nil
        }
    }
}

struct StoryInputActionSpec {
    var state: StoryInputActionState
    var width: CGFloat
    var height: CGFloat
    var dynamic: CGImage?
    var paidPrice: String
    var paidStar: CGImage?
    var paidTextWidth: CGFloat
}

enum StoryInputBadges {
    static func starsText(text: String, bgColor: NSColor, textColor: NSColor, fontSize: CGFloat = .small, round: Bool = false, small: Bool = false) -> CGImage {
        let textNode = TextNode.layoutText(.initialize(string: text, color: textColor, font: .avatar(fontSize)), nil, 2, .end, NSMakeSize(.greatestFiniteMagnitude, 20), nil, false, .center)
        var size = textNode.0.size
        let icon = TelegramThemeHooks.shared.image(.starSmall).precomposed(textColor, flipVertical: true)
        if !small {
            size.width = max(40, (size.width + 19 + icon.backingSize.width))
            size.height = 40
        } else {
            size.width = (size.width + 14 + icon.backingSize.width)
            size.height = 20
        }
        return generateImage(size, rotatedContext: { size, ctx in
            let rect = NSMakeRect(0, 0, size.width, size.height)
            ctx.clear(rect)
            ctx.round(size, round ? size.height / 2 : .cornerRadius)
            ctx.setFillColor(bgColor.cgColor)
            ctx.fill(rect)
            let iconRect = rect.focusY(icon.backingSize, x: small ? 5 : 7)
            ctx.draw(icon, in: iconRect)
            var textRect = rect.focusY(textNode.0.size, x: iconRect.maxX + 2)
            textRect.origin.y -= 1
            textNode.1.draw(textRect, in: ctx, backingScaleFactor: System.backingScale, backgroundColor: .clear)
        })!
    }

    static func starPrice(_ value: Int64) -> CGImage {
        return starsText(text: "\(value.prettyNumber)", bgColor: getStarAmountColorMapping(value: value), textColor: .white, fontSize: .text, round: true)
    }

    static func starReactions(value: Int64, hasPending: Bool) -> CGImage {
        let bgColor = darkAppearance.colors.grayBackground.withAlphaComponent(0.8)
        var badge: CGImage
        if value > 0 {
            badge = generateImage(NSMakeSize(40, 40), contextGenerator: { size, ctx in
                ctx.clear(size.bounds)
                ctx.round(size, size.height / 2)
                ctx.setFillColor((hasPending ? NSColor(0xFFAC04) : bgColor).cgColor)
                ctx.fill(size.bounds)
                let star = TelegramThemeHooks.shared.image(.iconPeerPremium).precomposed(.white)
                ctx.draw(star, in: size.bounds.focus(star.backingSize))
            })!
            let myStars = starsText(text: "\(value.prettyNumber)", bgColor: hasPending ? NSColor(0xFFAC04) : bgColor, textColor: .white, fontSize: .text, round: true, small: true)
            var size = badge.backingSize
            size.height += 10
            var myStarsRect = myStars.backingSize.bounds
            myStarsRect.size.width *= 0.8
            myStarsRect.size.height *= 0.8
            size.width = max(myStarsRect.width, size.width)
            let base = badge
            badge = generateImage(size, contextGenerator: { size, ctx in
                ctx.clear(size.bounds)
                ctx.draw(base, in: size.bounds.focus(base.backingSize))
                myStarsRect.origin.x = (size.width - myStarsRect.width) / 2
                myStarsRect.origin.y = base.backingSize.height - myStarsRect.height / 2
                ctx.saveGState()
                let ellipseRect = myStarsRect.insetBy(dx: -1, dy: -1)
                let path = CGMutablePath()
                path.addRoundedRect(in: ellipseRect, cornerWidth: ellipseRect.height / 2, cornerHeight: ellipseRect.height / 2)
                ctx.addPath(path)
                ctx.closePath()
                ctx.clip()
                ctx.clear(ellipseRect)
                ctx.restoreGState()
                ctx.draw(myStars, in: myStarsRect)
            })!
        } else {
            badge = generateImage(NSMakeSize(40, 40), contextGenerator: { size, ctx in
                ctx.clear(size.bounds)
                ctx.round(size, size.height / 2)
                ctx.setFillColor(bgColor.cgColor)
                ctx.fill(size.bounds)
                let star = TelegramThemeHooks.shared.image(.iconPeerPremium).precomposed(.white)
                ctx.draw(star, in: size.bounds.focus(star.backingSize))
            })!
        }
        return badge
    }

    static func paidTextWidth(_ price: Int64) -> CGFloat {
        let layout = TextViewLayout(.initialize(string: price.prettyNumber, color: .white, font: .medium(.text)))
        layout.measure(width: .greatestFiniteMagnitude)
        return layout.layoutSize.width
    }
}

enum StoryInputGeometry {
    static let paidHeight: CGFloat = 32
    static let paidMinimumWidth: CGFloat = 40
    static let paidInset: CGFloat = 8
    static let paidSpacing: CGFloat = 4

    static func paidWidth(starWidth: CGFloat, textWidth: CGFloat) -> CGFloat {
        return max(paidMinimumWidth, starWidth + paidSpacing + textWidth + paidInset * 2)
    }

    static func replyField(measuredHeight: CGFloat, width: CGFloat, singleLine: Bool, minHeight: CGFloat, maxHeight: CGFloat) -> (size: CGSize, textHeight: CGFloat) {
        let height = min(max(measuredHeight, minHeight), maxHeight) + 16
        return (CGSize(width: width, height: singleLine ? 50 : height), singleLine ? 26 : measuredHeight)
    }

    static func liveField(measuredHeight: CGFloat, width: CGFloat, singleLine: Bool, minHeight: CGFloat, maxHeight: CGFloat) -> (size: CGSize, textHeight: CGFloat) {
        let height = min(max(measuredHeight, minHeight), maxHeight) + 6
        return (CGSize(width: width, height: singleLine ? 40 : height), singleLine ? 26 : measuredHeight)
    }

    static let hostHeight: CGFloat = 480

    static func hostFrame(bottom: CGFloat, width: CGFloat) -> CGRect {
        return CGRect(x: 0, y: bottom - hostHeight, width: width, height: hostHeight)
    }

    static func top(barHeight: CGFloat) -> CGFloat {
        return hostHeight - barHeight
    }

    struct Reply: Equatable {
        var attach: CGRect
        var like: CGRect
        var action: CGRect
        var field: CGRect

        func shifted(by dy: CGFloat) -> Reply {
            return Reply(attach: attach.offsetBy(dx: 0, dy: dy), like: like.offsetBy(dx: 0, dy: dy), action: action.offsetBy(dx: 0, dy: dy), field: field.offsetBy(dx: 0, dy: dy))
        }
    }

    static func reply(bar: CGSize, actionWidth: CGFloat, fieldHeight: CGFloat) -> Reply {
        let action = CGRect(x: bar.width - actionWidth, y: bar.height - 50, width: actionWidth, height: 50)
        return Reply(
            attach: CGRect(x: 0, y: bar.height - 50, width: 50, height: 50),
            like: CGRect(x: action.minX - 50, y: bar.height - 50, width: 50, height: 50),
            action: action,
            field: CGRect(x: 50, y: bar.height - fieldHeight, width: bar.width - 150, height: fieldHeight)
        )
    }

    static func liveFieldWidth(bar: CGFloat, toggleVisible: Bool, likeWidth: CGFloat?, actionWidth: CGFloat, sendAsWidth: CGFloat?) -> CGFloat {
        var width = bar
        if toggleVisible {
            width -= 50
        }
        if let likeWidth {
            width -= likeWidth
        }
        width -= actionWidth
        width -= 10
        if let sendAsWidth {
            width -= sendAsWidth
        }
        return width
    }

    struct Live: Equatable {
        var toggle: CGRect
        var container: CGRect
        var sendAs: CGRect?
        var field: CGRect
        var like: CGRect?
        var action: CGRect

        func shifted(by dy: CGFloat) -> Live {
            return Live(toggle: toggle.offsetBy(dx: 0, dy: dy), container: container.offsetBy(dx: 0, dy: dy), sendAs: sendAs?.offsetBy(dx: 0, dy: dy), field: field.offsetBy(dx: 0, dy: dy), like: like?.offsetBy(dx: 0, dy: dy), action: action.offsetBy(dx: 0, dy: dy))
        }
    }

    static func live(bar: CGSize, fieldSize: CGSize, toggleVisible: Bool, likeWidth: CGFloat?, actionWidth: CGFloat, sendAs: CGSize?) -> Live {
        let textX: CGFloat = toggleVisible ? 50 : 0
        var container = CGRect(x: textX, y: bar.height - fieldSize.height, width: fieldSize.width, height: fieldSize.height)
        var offset: CGFloat = 0
        if let sendAs {
            container.size.width += sendAs.width
            offset += sendAs.width
        } else {
            offset = 10
        }
        if let likeWidth {
            container.size.width += likeWidth
        }
        let like = likeWidth.map { CGRect(x: container.minX + container.width - $0, y: container.minY + bar.height - 40, width: $0, height: 40) }
        return Live(
            toggle: CGRect(x: 0, y: bar.height - 40, width: 40, height: 40),
            container: container,
            sendAs: sendAs.map { CGRect(x: container.minX, y: container.minY + bar.height - $0.height, width: $0.width, height: $0.height) },
            field: CGRect(x: container.minX + offset, y: container.minY, width: fieldSize.width, height: fieldSize.height),
            like: like,
            action: CGRect(x: bar.width - actionWidth, y: bar.height - 40, width: actionWidth, height: 40)
        )
    }
}

enum StoryInputValues {
    static func rectFields(_ rect: CGRect) -> [String: Value] {
        return [
            "x": .double(Double(rect.minX)),
            "y": .double(Double(rect.minY)),
            "w": .double(Double(rect.width)),
            "h": .double(Double(rect.height)),
        ]
    }

    static func rect(_ rect: CGRect) -> Value {
        return .record(rectFields(rect))
    }

    static func icon(_ icon: StoryInputIcon, size: CGSize) -> Value {
        return .record([
            "name": .string(icon.name),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ])
    }

    static func image(name: String, size: CGSize) -> Value {
        return .record([
            "name": .string(name),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ])
    }

    static let emptyImage: Value = image(name: "", size: .zero)
}
