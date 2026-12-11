import Cocoa
import TGUIKit
import TelegramCore
import TelegramTheme
import LoomCore
import LoomUI


enum PeerRatingLoomLibrary {
    static let barWidth: CGFloat = 300

    static func state(peer: EnginePeer, own: Bool, rating: TelegramStarRating, pendingRating: TelegramStarPendingRating?,
                      badgeInk: NSColor, badgeText: LoomHostText, badgeArt: PeerRatingBadgeArt) -> Value {
        let formattedStars = rating.stars.prettyNumber
        let formattedNextLevelStars = rating.nextLevelStars.map { $0.prettyNumber }
        return .record([
            "own": .bool(own),
            "peer": peerRecord(peer),
            "level": .int(Int(rating.level)),
            "stars": .int(Int(rating.stars)),
            "nextLevelStars": rating.nextLevelStars.map { .int(Int($0)) } ?? .null,
            "pendingStars": pendingRating.map { .int(Int($0.rating.stars)) } ?? .null,
            "formattedStars": .string(formattedStars),
            "formattedNextLevelStars": formattedNextLevelStars.map { .string($0) } ?? .null,
            "badge": badge(rating: rating, own: own, formattedStars: formattedStars, formattedNextLevelStars: formattedNextLevelStars,
                           badgeInk: badgeInk, badgeText: badgeText, badgeArt: badgeArt),
        ])
    }

    private static func peerRecord(_ peer: EnginePeer) -> Value {
        let title: String?
        switch peer {
        case let .user(user):
            return .record([
                "user": .bool(true),
                "anonymous": .bool(user.id.isAnonymousSavedMessages),
                "firstName": user.firstName.map { .string($0) } ?? .null,
                "lastName": user.lastName.map { .string($0) } ?? .null,
                "phone": user.phone.map { .string($0) } ?? .null,
            ])
        case let .legacyGroup(group):
            title = group.title
        case let .channel(channel):
            title = channel.title
        case let .community(community):
            title = community.title
        case .secretChat:
            title = nil
        }
        return .record(["title": title.map { .string($0) } ?? .null])
    }

    private static func badge(rating: TelegramStarRating, own: Bool, formattedStars: String, formattedNextLevelStars: String?,
                              badgeInk: NSColor, badgeText: LoomHostText, badgeArt: PeerRatingBadgeArt) -> Value {
        var progress: CGFloat
        if rating.stars < 0 {
            progress = 0.5
        } else if let nextLevelStars = rating.nextLevelStars {
            progress = CGFloat(rating.stars - rating.currentLevelStars) / CGFloat(nextLevelStars - rating.currentLevelStars)
        } else {
            progress = 1.0
        }
        progress = max(0, progress)

        let attr = NSMutableAttributedString()
        if rating.stars > 0 || own {
            attr.append(string: formattedStars, color: badgeInk, font: .medium(16))
        }
        if let formattedNextLevelStars {
            attr.append(string: " / " + formattedNextLevelStars, color: badgeInk.withAlphaComponent(0.6), font: .normal(14))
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
        return .record([
            "progress": .double(Double(progress)),
            "caption": text,
            "crownWidth": .double(Double(crown.size.width)),
            "x": .double(Double(badgeX)),
            "width": .double(Double(badgeWidth)),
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
