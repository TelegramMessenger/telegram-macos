import Colors
import Foundation
#if canImport(AppKit)
import AppKit
#endif
import LoomCore
import LoomUI
import TelegramTheme

enum TestImages {
    static let catalog = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Telegram-Mac/Assets.xcassets")

    static func key(_ value: String) -> String {
        return value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static let index: [String: URL] = {
        var map: [String: URL] = [:]
        let enumerator = FileManager.default.enumerator(at: catalog, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            if url.pathExtension == "imageset" {
                map[key(url.deletingPathExtension().lastPathComponent)] = url
            }
        }
        return map
    }()

    static func icon(_ value: TelegramThemeImage) -> LoomImage {
        #if canImport(AppKit)
        return LoomImage(theme(value))
        #else
        return TelegramVectorIcons.named(value.rawValue) ?? LoomImage(size: CGSize(width: 16, height: 16))
        #endif
    }

    #if canImport(AppKit)
    private static var retained: [NSImage] = []

    static func install(_ name: String) {
        let image = named(name)
        _ = image.setName(name)
        retained.append(image)
    }

    static func load(_ directory: URL) -> NSImage? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("Contents.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["images"] as? [[String: Any]] else {
            return nil
        }
        let image = NSImage()
        for entry in entries {
            guard let file = entry["filename"] as? String, let rep = NSImageRep(contentsOf: directory.appendingPathComponent(file)) else {
                continue
            }
            let scale = CGFloat(Double((entry["scale"] as? String ?? "1x").dropLast()) ?? 1)
            if !(rep is NSPDFImageRep) {
                rep.size = NSSize(width: CGFloat(rep.pixelsWide) / scale, height: CGFloat(rep.pixelsHigh) / scale)
            }
            image.addRepresentation(rep)
            image.size = rep.size
        }
        return image.representations.isEmpty ? nil : image
    }

    static func named(_ name: String) -> NSImage {
        return index[key(name)].flatMap(load) ?? stub(name)
    }

    static func theme(_ value: TelegramThemeImage) -> NSImage {
        let name = key(String(describing: value))
        return (index[name] ?? index[name + "color"]).flatMap(load) ?? stub(name)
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
    #else
    static func install(_ name: String) {}
    #endif
}
