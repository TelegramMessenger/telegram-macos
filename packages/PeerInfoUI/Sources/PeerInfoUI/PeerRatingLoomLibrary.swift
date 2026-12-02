import Cocoa
import TGUIKit
import TelegramCore
import TelegramUtils
import TelegramTheme
import SceneEffects
import LoomCore
import LoomUI


enum PeerRatingLoomLibrary {
    static let barWidth: CGFloat = 300

    static func state(peer: EnginePeer, own: Bool, rating: TelegramStarRating, pendingRating: TelegramStarPendingRating?,
                      badgeInk: NSColor, badgeText: LoomHostText, badgeArt: PeerRatingBadgeArt) -> Value {
        var pending = 0
        if rating.level != -1, let pendingRating {
            pending = Int(max(0, pendingRating.rating.stars - rating.stars))
        }
        return .record([
            "negative": .bool(rating.level == -1),
            "own": .bool(own),
            "title": .string(peer._asPeer().displayTitle),
            "compactTitle": .string(peer._asPeer().compactDisplayTitle),
            "stars": .int(Int(abs(rating.stars))),
            "pending": .int(pending),
            "level": level(rating: rating, own: own, badgeInk: badgeInk, badgeText: badgeText, badgeArt: badgeArt),
        ])
    }

    static func makeImages() -> LoomImageSource {
        let icons = LoomImagePipeline()
        for (name, icon) in [("peerRating:gift", TelegramThemeImage.iconChannelGift), ("peerRating:stars", .iconGiftStars), ("peerRating:refund", .iconStarRefund)] {
            icons.register(name) { _, _, _, update in
                update(TelegramThemeHooks.shared.image(icon).precomposed(theme.colors.accent), true)
                return nil
            }
        }
        return icons
    }

    static func level(rating: TelegramStarRating, own: Bool, badgeInk: NSColor, badgeText: LoomHostText, badgeArt: PeerRatingBadgeArt) -> Value {
        var progress: CGFloat
        if rating.stars < 0 {
            progress = 0.5
        } else if let nextLevelStars = rating.nextLevelStars {
            progress = CGFloat(rating.stars - rating.currentLevelStars) / CGFloat(nextLevelStars - rating.currentLevelStars)
        } else {
            progress = 1.0
        }
        progress = max(0, progress)

        let value = rating.stars > 0 || own ? rating.stars.prettyNumber : ""
        let next = rating.nextLevelStars.map { " / " + $0.prettyNumber } ?? ""
        let attr = NSMutableAttributedString()
        if !value.isEmpty {
            attr.append(string: value, color: badgeInk, font: .medium(16))
        }
        if !next.isEmpty {
            attr.append(string: next, color: badgeInk.withAlphaComponent(0.6), font: .normal(14))
        }
        let textLayout = TextSystem.shapeAttributedText(attr, maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: 1)
        let text: Value
        if let textLayout {
            let generation = badgeText.register("rating", textLayout.withFixedColors())
            text = .record([
                "spans": LoomHostText.spans(id: "rating", generation: generation, text: attr.string),
                "width": .double(Double(textLayout.size.width)),
                "height": .double(Double(textLayout.size.height)),
            ])
        } else {
            badgeText.unregister("rating")
            text = .null
        }
        let crown = TelegramThemeHooks.shared.image(rating.stars >= 0 ? .iconRatingCrown : .iconRatingAlert)
        let badgeWidth = crown.size.width + (textLayout?.size.width ?? 0) + 2 + 30

        let fillX = 20 + floorToScreenPixels(progress * barWidth)
        let badgeX = max(20, min(20 + barWidth - badgeWidth, floorToScreenPixels(fillX - badgeWidth / 2)))

        badgeArt.update(crown: crown, ink: badgeInk, red: rating.stars <= 0, tailOffset: fillX - badgeX)
        var a11yValue = rating.stars.prettyNumber
        if let nextLevelStars = rating.nextLevelStars {
            a11yValue = "\(rating.stars.prettyNumber) / \(nextLevelStars.prettyNumber)"
        }
        return .record([
            "progress": .double(Double(progress)),
            "level": .int(Int(rating.level)),
            "hasNext": .bool(rating.nextLevelStars != nil),
            "caption": text,
            "crownWidth": .double(Double(crown.size.width)),
            "badgeX": .double(Double(badgeX)),
            "badgeWidth": .double(Double(ceil(badgeWidth))),
            "a11yValue": .string(a11yValue),
        ])
    }

}

final class PeerRatingBadgeArt {
    private(set) var crown: CGImage?
    private(set) var crownSize: CGSize = .zero
    private(set) var crownScale: CGFloat = 1
    private(set) var red = false
    private(set) var tailOffset: CGFloat = 0

    func update(crown: NSImage, ink: NSColor, red: Bool, tailOffset: CGFloat) {
        let scale = System.backingScale
        self.crown = crown.precomposed(ink, scale: scale)
        crownSize = crown.size
        crownScale = scale
        self.red = red
        self.tailOffset = tailOffset
    }

    func makeLayer(_ element: Element) -> LoomHostedLayer? {
        guard element.style.image == "peerRating:badge" else { return nil }
        return PeerRatingBadgeLayer(art: self)
    }
}

private final class PeerRatingBadgeLayer: LoomHostedLayer {
    private static let height: CGFloat = 30
    private let container = SimpleLayer()
    private let foreground = SimpleGradientLayer()
    private let mask = SimpleLayer()
    private let body = SimpleShapeLayer()
    private let tail = SimpleShapeLayer()
    private let crown = SimpleLayer()
    private let art: PeerRatingBadgeArt

    var layer: CALayer { container }

    init(art: PeerRatingBadgeArt) {
        self.art = art
        foreground.startPoint = CGPoint(x: 0, y: 0.5)
        foreground.endPoint = CGPoint(x: 1, y: 0.2)
        foreground.mask = mask
        foreground.masksToBounds = false
        body.fillColor = NSColor.red.cgColor
        tail.fillColor = NSColor.red.cgColor
        mask.addSublayer(body)
        mask.addSublayer(tail)
        mask.transform = CATransform3DMakeScale(1, -1, 1)
        crown.contentsGravity = .center
        crown.masksToBounds = true
        container.addSublayer(foreground)
        container.addSublayer(crown)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let color = art.red ? "red" : "accent"
        let ink = theme.color(.token(color), default: color)
        foreground.frame = CGRect(origin: .zero, size: size)
        foreground.colors = [ink, ink]
        let height = Self.height
        let badgeSize = CGSize(width: size.width, height: height)
        mask.frame = CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
        body.frame = CGRect(origin: .zero, size: badgeSize)
        body.path = generateRoundedRectWithTailPath(rectSize: badgeSize, tailPosition: nil)

        let tailWidth = min(size.width, height + 28)
        if tailWidth > 0 {
            let tailX = max(0, min(size.width - tailWidth, art.tailOffset - tailWidth / 2))
            let tailPosition = max(0, min(1, (art.tailOffset - tailX) / tailWidth))
            tail.frame = CGRect(x: tailX, y: 0, width: tailWidth, height: height)
            tail.path = generateRoundedRectWithTailPath(rectSize: tail.bounds.size, tailPosition: tailPosition)
        } else {
            tail.path = nil
        }
        crown.contents = art.crown
        crown.contentsScale = art.crownScale
        crown.frame = CGRect(origin: CGPoint(x: 15, y: 3), size: art.crownSize)
    }
}
