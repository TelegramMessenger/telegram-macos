import Cocoa

public struct HTMLBubbleTile {
    public let rect: CGRect
    public let image: CGImage

    init(rect: CGRect, image: CGImage) {
        self.rect = rect
        self.image = image
    }

    public var contents: AnyObject {
        return image
    }

    var byteCount: Int {
        return image.bytesPerRow * image.height
    }
}

public final class HTMLBubbleRendering {
    public let key: String
    public let version: Int
    public let size: NSSize
    public let tiles: [HTMLBubbleTile]
    let layoutKey: String

    init(key: String, version: Int, size: NSSize, tiles: [HTMLBubbleTile], layoutKey: String) {
        self.key = key
        self.version = version
        self.size = size
        self.tiles = tiles
        self.layoutKey = layoutKey
    }
}

public enum HTMLBubbleRenderer {
    public static let queue = DispatchQueue(label: "org.telegram.HTMLBubbleRenderer", qos: .userInitiated, attributes: .concurrent)

    public static func render(state: HTMLBubbleState, appearance: HTMLBubbleAppearance, width: CGFloat, scale: CGFloat, colorSpace: CGColorSpace? = nil, previous: HTMLBubbleRendering? = nil) -> HTMLBubbleRendering {
        let spaceKey = colorSpace.map { ($0.name as String?) ?? "\(ObjectIdentifier($0))" } ?? "srgb"
        let layoutKey = "\(appearance.key)|\(Int(width))|\(scale)|\(spaceKey)"
        let key = state.renderKey(width: width, appearance: appearance, scale: scale)
        return HTMLBubbleRendering(key: key, version: state.contentVersion, size: state.twidgetSize(width: width), tiles: [], layoutKey: layoutKey)
    }
}
