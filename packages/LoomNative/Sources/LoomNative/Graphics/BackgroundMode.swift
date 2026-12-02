import AppKit

public enum TableBackgroundMode: Equatable {
    case plain
    case color(color: NSColor)
    case gradient(colors: [NSColor], rotation: Int32?)
    case background(image: NSImage, intensity: Int32?, colors: [NSColor]?, rotation: Int32?, metadata: SVG_SlotsMetadata?)
    case tiled(image: NSImage)
    public var hasWallpaper: Bool {
        switch self {
        case .plain:
            return false
        case .color:
            return false
        default:
            return true
        }
    }
}
