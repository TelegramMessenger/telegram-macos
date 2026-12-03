import Cocoa

public protocol InstantPageImageAttribute {
}

public struct InstantPageMapAttribute: InstantPageImageAttribute {
    public let zoom: Int32
    public let dimensions: CGSize
    public init(zoom: Int32, dimensions: CGSize) {
        self.zoom = zoom
        self.dimensions = dimensions
    }
}

public final class InstantPageImageItem: InstantPageItem {
    public var frame: CGRect

    public init(frame: CGRect) {
        self.frame = frame
    }

    public func drawInTile(context: CGContext) {
    }
}
