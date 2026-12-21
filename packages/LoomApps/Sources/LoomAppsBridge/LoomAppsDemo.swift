import CoreGraphics
import Foundation
import ImageIO
import LoomAppsCore

public enum LoomAppsDemo {
    public static let chatsGlanceID = "chats-glance"

    public static var chatsGlanceSource: String? {
        guard let url = Bundle.module.url(forResource: chatsGlanceID, withExtension: "loom", subdirectory: "Demo") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    public static func chatsGlanceManifest() throws -> LoomAppManifest {
        try LoomAppManifest(id: chatsGlanceID, title: "Chats Glance", permissions: ["chats.read"], width: 340, height: 460)
    }

    @discardableResult
    public static func installChatsGlance(in store: LoomAppStore) throws -> LoomAppManifest {
        guard let source = chatsGlanceSource else { throw LoomAppStoreError("missing_demo", "The demo source is missing from this build.") }
        let manifest = try chatsGlanceManifest()
        try store.save(manifest, source: source, icon: icon())
        return manifest
    }

    public static func icon(side: Int = 256) -> Data? {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let inset = CGFloat(side) * 0.1
        let tile = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: inset, dy: inset)
        context.addPath(CGPath(roundedRect: tile, cornerWidth: tile.width * 0.22, cornerHeight: tile.width * 0.22, transform: nil))
        context.clip()
        let colors = [CGColor(red: 0.16, green: 0.67, blue: 0.94, alpha: 1), CGColor(red: 0.13, green: 0.47, blue: 0.86, alpha: 1)] as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: nil) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
        }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.95)
        let rowHeight = tile.height * 0.12
        for index in 0..<3 {
            let y = tile.maxY - tile.height * 0.3 - CGFloat(index) * rowHeight * 1.7
            let row = CGRect(x: tile.minX + tile.width * 0.18, y: y, width: tile.width * (index == 0 ? 0.5 : 0.42), height: rowHeight)
            context.addPath(CGPath(roundedRect: row, cornerWidth: rowHeight / 2, cornerHeight: rowHeight / 2, transform: nil))
            context.fillPath()
            context.fillEllipse(in: CGRect(x: tile.maxX - tile.width * 0.3, y: y - rowHeight * 0.1, width: rowHeight * 1.2, height: rowHeight * 1.2))
        }
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
