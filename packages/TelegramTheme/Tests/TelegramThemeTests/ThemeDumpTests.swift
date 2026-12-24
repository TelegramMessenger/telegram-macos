import ColorPalette
import Colors
import Foundation
import LoomCore
import LoomUI
import TelegramIconsTheme
import TelegramTheme
import ThemeSettings
import XCTest
#if !canImport(CoreGraphics)
import LoomGeometry
#endif

final class ThemeDumpTests: XCTestCase {
    private let palettes = [("day", whitePalette), ("nightAccent", nightAccentPalette), ("dayClassic", dayClassicPalette), ("dark", darkPalette),
                            ("monochrome", monochromePalette), ("monochromeDark", monochromeDarkPalette), ("system", systemPalette)]
    private var file = Data()
    private var stored: [Data: Int] = [:]

    func testWriteEveryColorAndIcon() throws {
        guard let path = ProcessInfo.processInfo.environment["THEME_DUMP"] else { throw XCTSkip("THEME_DUMP names no file") }
        let scale = System.backingScale, spare = try XCTUnwrap(TelegramVectorIcons.image(named: "Icon_SearchField"))
        defer { System.updateScaleFactor(scale) }
        var spared = Set<String>(), colors = 0, icons = 0
        TelegramThemeHooks.install(TelegramThemeHooks(image: { name in
            spared.insert(name.rawValue)
            return spare
        }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        #if canImport(CoreGraphics)
        let drawsIcons = true
        #else
        let drawsIcons = LoomPictureBackends.current != nil
        #endif
        try write(["kind": "theme dump", "version": 1, "icons": drawsIcons])
        for (name, palette) in palettes {
            let outgoing = palette.bubbleBackground_outgoing.enumerated().map { (name: "bubbleBackground_outgoing.\($0.offset)", color: $0.element) }
            for (key, color) in palette.namedColors + outgoing {
                try write(["kind": "color", "palette": name, "name": key, "value": color.sRGB.components.map { String(format: "%.6f", Double($0)) }.joined(separator: " ")])
                colors += 1
            }
            for scale in drawsIcons ? [1, 2] : [] {
                System.updateScaleFactor(CGFloat(scale))
                for bubbled in [false, true] {
                    let theme = generateTheme(palette: palette, cloudTheme: nil, bubbled: bubbled, fontSize: 13, wallpaper: ThemeWallpaper(), scaleFactor: CGFloat(scale))
                    let store = theme.icons.atScale(CGFloat(scale))
                    for key in TelegramIconsTheme.Key.allCases {
                        let image = store[key], bytes = try bgra(image, "\(name) \(key)")
                        var record: [String: Any] = ["kind": "icon", "palette": name, "name": "\(key)", "scale": scale, "bubbled": bubbled, "width": image.width, "height": image.height]
                        if let known = stored[bytes] {
                            record["pixels"] = known
                            try write(record)
                        } else {
                            record["pixels"] = stored.count
                            record["bytes"] = bytes.count
                            stored[bytes] = stored.count
                            try write(record)
                            file.append(bytes)
                        }
                        icons += 1
                    }
                }
            }
        }
        try write(["kind": "end", "colors": colors, "icons": icons, "spare": spared.sorted()])
        try file.write(to: URL(fileURLWithPath: path))
    }

    private func write(_ record: [String: Any]) throws {
        file.append(try JSONSerialization.data(withJSONObject: record, options: .sortedKeys))
        file.append(10)
    }

    private func bgra(_ image: LoomPixelImage, _ name: String) throws -> Data {
        #if canImport(CoreGraphics)
        let source = try XCTUnwrap(LoomImage(image, size: CGSize(width: image.width, height: image.height)).pixels, name)
        XCTAssertEqual([source.width, source.height], [image.width, image.height], name)
        var bytes = [UInt8](source.premultipliedRGBA)
        for start in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(start, start + 2) }
        return Data(bytes)
        #else
        return Data((0 ..< image.height).flatMap { image.pixels[$0 * image.bytesPerRow ..< $0 * image.bytesPerRow + image.width * 4] })
        #endif
    }
}
