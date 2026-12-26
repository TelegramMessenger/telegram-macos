#if canImport(AppKit)
import AppKit
#endif
import Foundation

public enum TestImages {
    private static let catalog = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Telegram-Mac/Assets.xcassets")

    private static func key(_ value: String) -> String {
        return value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static let index: [String: URL] = {
        let files = FileManager.default.enumerator(at: catalog, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return Dictionary(files.filter { $0.pathExtension == "imageset" }.map { (key($0.deletingPathExtension().lastPathComponent), $0) }) { $1 }
    }()

    public static func installSearchAndQuote() {
        ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"].forEach(install)
    }

    #if canImport(AppKit)
    private static var retained: [NSImage] = []

    public static func install(_ name: String) {
        retained.append(named(name))
        _ = retained.last?.setName(name)
    }

    private static func load(_ directory: URL) -> NSImage? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("Contents.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["images"] as? [[String: Any]] else { return nil }
        let image = NSImage()
        for entry in entries {
            guard let file = entry["filename"] as? String, let rep = NSImageRep(contentsOf: directory.appendingPathComponent(file)) else { continue }
            let scale = CGFloat(Double((entry["scale"] as? String ?? "1x").dropLast()) ?? 1)
            if !(rep is NSPDFImageRep) {
                rep.size = NSSize(width: CGFloat(rep.pixelsWide) / scale, height: CGFloat(rep.pixelsHigh) / scale)
            }
            image.addRepresentation(rep)
            image.size = rep.size
        }
        return image.representations.isEmpty ? nil : image
    }

    public static func named(_ name: String) -> NSImage {
        return index[key(name)].flatMap(load) ?? stub(name)
    }

    private static func stub(_ name: String) -> NSImage {
        let hash = name.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
        let offset = CGFloat((hash & 0x7fffffff) % 12)
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            NSRect(x: offset, y: 0, width: 4, height: rect.height).fill()
            return true
        }
    }
    #else
    public static func install(_ name: String) {}
    #endif
}
