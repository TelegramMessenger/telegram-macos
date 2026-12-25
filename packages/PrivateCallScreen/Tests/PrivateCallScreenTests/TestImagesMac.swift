import AppKit
import Colors

enum TestImages {
    private static let namedImages: [NSImage] = ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand"].map { name in
        if let image = NSImage(named: name) {
            return image
        }
        let image = stub(name)
        image.setName(name)
        return image
    }

    static func registerNamedImages() {
        _ = namedImages
    }

    static func stub(_ name: String) -> NSImage {
        let hash = name.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
        let offset = CGFloat((hash & 0x7fffffff) % 12)
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            PlatformColor.black.nsColor.setFill()
            NSRect(x: offset, y: 0, width: 4, height: rect.height).fill()
            return true
        }
    }
}
