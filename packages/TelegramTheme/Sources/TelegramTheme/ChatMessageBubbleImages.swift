import LoomGeometry
import LoomCore; import Foundation; import PlatformServices
import Colors; import FoundationUtils
import LoomUI
import ThemeInk

public enum MessageBubbleImageNeighbors: Hashable {
    case none
    case top(side: Bool)
    case bottom
    case both
    case side
    case extracted

    var name: String {
        switch self {
        case .none: return "none"
        case let .top(side): return side ? "topSide" : "top"
        case .bottom: return "bottom"
        case .both: return "both"
        case .side: return "side"
        case .extracted: return "extracted"
        }
    }
}

public struct MessageBubbleShape: Hashable {
    public enum Tail: String {
        case ios
        case tdesktop
        case none
    }

    public static let standard = MessageBubbleShape(radius: 16, smallRadius: 8, tail: .ios)
    public static let radiusRange: ClosedRange<CGFloat> = 0...24

    public let radius: CGFloat
    public let smallRadius: CGFloat
    public let tail: Tail

    public init(radius: CGFloat, smallRadius: CGFloat, tail: Tail) {
        let radius = min(max(radius, Self.radiusRange.lowerBound), Self.radiusRange.upperBound)
        self.radius = radius
        self.smallRadius = min(max(smallRadius, Self.radiusRange.lowerBound), radius)
        self.tail = tail
    }

    public init(tokens: [String: Int], tail: String?) {
        let radius = tokens["bubbleRadius"].map { CGFloat($0) } ?? Self.standard.radius
        let small = tokens["bubbleRadiusSmall"].map { CGFloat($0) } ?? min(Self.standard.smallRadius, radius)
        self.init(radius: radius, smallRadius: small, tail: tail.flatMap(Tail.init(rawValue:)) ?? Self.standard.tail)
    }

    public static var current: MessageBubbleShape { MessageBubbleStyle.current.shape }
}

public struct MessageBubbleStyle: Hashable {
    public static let standard = MessageBubbleStyle(shape: .standard, fontSize: nil, metaFontSize: nil)

    public let shape: MessageBubbleShape
    public let fontSize: CGFloat?
    public let metaFontSize: CGFloat?

    public init(shape: MessageBubbleShape, fontSize: CGFloat?, metaFontSize: CGFloat?) {
        self.shape = shape
        self.fontSize = fontSize
        self.metaFontSize = metaFontSize
    }

    public init(tokens: [String: Int], tail: String?) {
        self.init(shape: MessageBubbleShape(tokens: tokens, tail: tail),
                  fontSize: tokens["fontSize"].map { CGFloat($0) },
                  metaFontSize: tokens["metaFontSize"].map { CGFloat($0) })
    }

    private static let lock = NSLock()
    private static var active = MessageBubbleStyle.standard
    private static var revision = 0

    public static var current: MessageBubbleStyle {
        lock.lock()
        defer { lock.unlock() }
        return active
    }

    public static var generation: Int {
        lock.lock()
        defer { lock.unlock() }
        return revision
    }

    public static func apply(_ style: MessageBubbleStyle) {
        lock.lock()
        let previous = active
        if style != previous {
            active = style
            revision += 1
        }
        lock.unlock()
        if style.shape != previous.shape { clearMessageBubbleImageCache() }
    }
}

private struct MessageBubbleImageKey: Hashable {
    let incoming: Bool
    let neighbors: MessageBubbleImageNeighbors
    let scale: CGFloat
    let shape: MessageBubbleShape
    let generation: Int
}

private struct MessageBubbleArtwork {
    let mask: LoomPixelImage
    let caps: PlatformEdgeInsets
    let body: LoomContextInk.Geometry
    let drawTail: Bool
}

private struct TintedBubbleKey: Hashable {
    let bubble: MessageBubbleImageKey
    let color: UInt32
}

private let messageBubbleImageLock = NSLock()
private var messageBubbleImageCache: [MessageBubbleImageKey: MessageBubbleArtwork] = [:]
private var tintedBubbles: [TintedBubbleKey: LoomPixelImage] = [:]

func clearMessageBubbleImageCache() {
    messageBubbleImageLock.lock()
    messageBubbleImageCache.removeAll(keepingCapacity: true)
    tintedBubbles.removeAll(keepingCapacity: true)
    messageBubbleImageLock.unlock()
}

private func bubbleKey(_ incoming: Bool, _ neighbors: MessageBubbleImageNeighbors, shape: MessageBubbleShape = .current) -> MessageBubbleImageKey {
    MessageBubbleImageKey(incoming: incoming, neighbors: neighbors, scale: System.backingScale, shape: shape, generation: ThemeInk.generation)
}

private func bubbleArtwork(_ key: MessageBubbleImageKey) -> MessageBubbleArtwork {
    messageBubbleImageLock.lock()
    let cached = messageBubbleImageCache[key]
    messageBubbleImageLock.unlock()
    if let cached { return cached }

    let shape = key.shape
    let result: MessageBubbleArtwork = ThemeInk.bubble.render(state: [
        "radius": .double(shape.radius), "small": .double(shape.smallRadius), "tail": .string(shape.tail.rawValue),
        "incoming": .bool(key.incoming), "neighbors": .string(key.neighbors.name)
    ], theme: .light) { ink in
        guard let body = ink.geometry(of: "body"), let stretch = ink.geometry(of: "stretch")?.frame,
              stretch.width > 0, stretch.height > 0, CGRect(origin: .zero, size: ink.size).contains(stretch),
              let image = ink.renderedImage(scale: key.scale, colorSpace: currentDisplayColorSpace() ?? deviceColorSpace) else { return nil }
        let caps = PlatformEdgeInsets(top: stretch.minY, left: stretch.minX, bottom: ink.size.height - stretch.maxY, right: ink.size.width - stretch.maxX)
        return MessageBubbleArtwork(mask: image, caps: caps, body: body, drawTail: ink.geometry(of: "tail") != nil)
    }
    messageBubbleImageLock.lock()
    defer { messageBubbleImageLock.unlock() }
    if let hit = messageBubbleImageCache[key] { return hit }
    if messageBubbleImageCache.count >= 128 { messageBubbleImageCache.removeAll(keepingCapacity: true) }
    messageBubbleImageCache[key] = result
    return result
}

func messageBubbleArguments(shape: MessageBubbleShape, incoming: Bool, neighbors: MessageBubbleImageNeighbors) -> (topLeftRadius: CGFloat, topRightRadius: CGFloat, bottomLeftRadius: CGFloat, bottomRightRadius: CGFloat, drawTail: Bool) {
    let art = bubbleArtwork(bubbleKey(incoming, neighbors, shape: shape))
    return (art.body.topLeading, art.body.topTrailing, art.body.bottomLeading, art.body.bottomTrailing, art.drawTail)
}

public func messageBubbleCorners(incoming: Bool, neighbors: MessageBubbleImageNeighbors, inset: CGFloat) -> LoomImageOptions {
    let radii = messageBubbleArguments(shape: .current, incoming: incoming, neighbors: neighbors)
    return LoomImageOptions(
        topLeft: max(0, radii.topLeftRadius - inset),
        topRight: max(0, radii.topRightRadius - inset),
        bottomLeft: max(0, radii.bottomLeftRadius - inset),
        bottomRight: max(0, radii.bottomRightRadius - inset)
    )
}

public func messageBubbleMaskImage(incoming: Bool, neighbors: MessageBubbleImageNeighbors) -> (LoomPixelImage, PlatformEdgeInsets) {
    let art = bubbleArtwork(bubbleKey(incoming, neighbors))
    return (art.mask, art.caps)
}

public func messageBubbleImageModern(incoming: Bool, fillColor: PlatformColor, neighbors: MessageBubbleImageNeighbors) -> (LoomPixelImage, PlatformEdgeInsets) {
    let key = bubbleKey(incoming, neighbors)
    let art = bubbleArtwork(key)
    let tint = TintedBubbleKey(bubble: key, color: fillColor.argb)
    messageBubbleImageLock.lock()
    let cached = tintedBubbles[tint]
    messageBubbleImageLock.unlock()
    if let cached { return (cached, art.caps) }
    let image = LoomImageTransform.tinted(art.mask, color: fillColor.cgColor, space: deviceColorSpace)
    messageBubbleImageLock.lock()
    if tintedBubbles.count >= 128 { tintedBubbles.removeAll(keepingCapacity: true) }
    tintedBubbles[tint] = image
    messageBubbleImageLock.unlock()
    return (image, art.caps)
}
