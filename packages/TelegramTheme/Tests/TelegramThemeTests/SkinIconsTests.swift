import AppKit
import ColorPalette
import LoomCompiler
import LoomCore
import LoomUI
@testable import TelegramTheme
import TelegramIconsTheme
import LoomAppKit; import Colors; import FoundationUtils
import ThemeSettings
import XCTest

final class SkinIconsTests: XCTestCase {
    private static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()

    private let square = #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20"><path d="M0 0h20v20H0z"/></svg>"#
    private let corner = #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20"><path d="M0 0h5v5H0z"/></svg>"#
    private var bundledAssets: [TelegramThemeImage: NSImage] = [:]

    override func setUp() {
        super.setUp()
        let dot = LoomRaster.image(in: CGSize(width: 20, height: 20).bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = CGSize(width: 20, height: 20)] context in
            context.clear(size.bounds)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 9, y: 9, width: 2, height: 2))
        })!
        let placeholder = NSImage(cgImage: dot, size: NSSize(width: 20, height: 20))
        let assets = bundledAssets
        TelegramThemeHooks.install(TelegramThemeHooks(image: { assets[$0] ?? placeholder }, icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
    }

    override func tearDown() {
        ThemeIconRoles.apply([:], icons: nil)
        super.tearDown()
    }

    private func set(_ icons: [String: String]) throws -> LoomIconSet {
        let compiled = try LoomSkinIcons.compile([LoomSkinIcons.Layer(id: "test", official: true, icons: icons)])
        XCTAssertEqual(compiled.failures, [:])
        return try LoomIconSet(bytes: try XCTUnwrap(compiled.table))
    }

    private func coverage(_ image: CGImage) -> CGFloat {
        let rep = NSBitmapImageRep(cgImage: image)
        var covered = 0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { covered += 1 }
        }
        return CGFloat(covered) / CGFloat(max(1, rep.pixelsWide * rep.pixelsHigh))
    }

    private func center(_ image: CGImage) -> [CGFloat] {
        guard let color = NSBitmapImageRep(cgImage: image).colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB) else { return [] }
        return [color.redComponent, color.greenComponent, color.blueComponent]
    }

    private func assertCenter(_ image: CGImage, _ color: NSColor, file: StaticString = #filePath, line: UInt = #line) {
        let swatch = LoomRaster.image(in: CGSize(width: 2, height: 2).bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = CGSize(width: 2, height: 2)] context in
            context.clear(size.bounds)
            context.setFillColor(color.cgColor)
            context.fill(size.bounds)
        })!
        let expected = center(swatch)
        let actual = center(image)
        XCTAssertEqual(actual.count, 3, file: file, line: line)
        for (a, b) in zip(actual, expected) { XCTAssertEqual(a, b, accuracy: 3 / 255, file: file, line: line) }
    }

    func testSkinDrawingsResolveBeforeBundledOnesOutsideTheBundledScope() throws {
        let icons = try set(["Icon_SearchField": square])
        XCTAssertNil(TelegramVectorIcons.skin)
        ThemeIconRoles.apply([:], icons: icons)
        let skinned = try XCTUnwrap(icons.image(named: "Icon_SearchField"))
        XCTAssertTrue(TelegramVectorIcons.image(named: "Icon_SearchField") === skinned)
        XCTAssertTrue(TelegramVectorIcons.named("Icon_SearchField") === skinned)
        XCTAssertTrue(TelegramThemeHooks.shared.image(.iconSearchField) === skinned)
        XCTAssertFalse(TelegramVectorIcons.bundledNamed("Icon_SearchField") === skinned)
        TelegramVectorIcons.bundled {
            XCTAssertNil(TelegramVectorIcons.activeSkin)
            XCTAssertFalse(TelegramThemeHooks.shared.image(.iconSearchField) === skinned)
            XCTAssertNil(TelegramVectorIcons.skinImage(named: "Icon_SearchField"))
            TelegramVectorIcons.bundled { XCTAssertNil(TelegramVectorIcons.activeSkin) }
            XCTAssertNil(TelegramVectorIcons.activeSkin)
        }
        XCTAssertTrue(TelegramVectorIcons.activeSkin === icons)
        XCTAssertFalse(TelegramThemeHooks.shared.image(.iconSearchClear) === skinned)
        let other = DispatchQueue(label: "skin-icons-test")
        other.sync { XCTAssertTrue(TelegramVectorIcons.activeSkin === icons) }
    }

    func testThemeKeysAndAssetsTakeTheSkinDrawingWithTheirTintAndRole() throws {
        let icons = try set(["composeNewChat": square, "Icon_ChatAttach": square])
        let palette = dayClassicPalette
        let bundled = generateIcons(from: palette, bubbled: false)
        XCTAssertLessThan(coverage(bundled[.composeNewChat]), 0.5)
        XCTAssertLessThan(coverage(bundled[.chat_input_attach]), 0.5)

        ThemeIconRoles.apply([:], icons: icons)
        let skinned = generateIcons(from: palette, bubbled: false)
        XCTAssertGreaterThan(coverage(skinned[.composeNewChat]), 0.9)
        XCTAssertGreaterThan(coverage(skinned[.chat_input_attach]), 0.9)
        assertCenter(skinned[.composeNewChat], palette.accentIcon)
        XCTAssertLessThan(coverage(skinned[.contactsNewContact]), 0.1)

        ThemeIconRoles.apply(["composeNewChat": "redUI"], icons: icons)
        let roled = generateIcons(from: palette, bubbled: false)
        XCTAssertGreaterThan(coverage(roled[.composeNewChat]), 0.9)
        assertCenter(roled[.composeNewChat], palette.redUI)

        let protected = generateBundledIcons(from: palette, bubbled: false)
        XCTAssertLessThan(coverage(protected[.composeNewChat]), 0.5)
        XCTAssertLessThan(coverage(protected[.chat_input_attach]), 0.5)
        XCTAssertEqual(center(protected[.contactsNewContact]), center(roled[.contactsNewContact]))
    }

    func testAnAssetNameReplacesEveryThemeIconMadeFromItWithEachTint() throws {
        let palette = dayClassicPalette
        let keys: [TelegramIconsTheme.Key] = [.chatChannelViewsOutBubble, .chatChannelViewsInBubble_incoming, .chatChannelViewsInBubble_outgoing, .chatChannelViewsOverlayBubble]
        let bundled = generateIcons(from: palette, bubbled: false)
        for key in keys { XCTAssertLessThan(coverage(bundled[key]), 0.5, "\(key)") }
        ThemeIconRoles.apply([:], icons: try set(["Icon_ChannelViews": square]))
        let skinned = generateIcons(from: palette, bubbled: false)
        for key in keys { XCTAssertGreaterThan(coverage(skinned[key]), 0.9, "\(key)") }
        assertCenter(skinned[.chatChannelViewsOutBubble], palette.grayIcon)
        assertCenter(skinned[.chatChannelViewsInBubble_incoming], palette.grayIconBubble_incoming)
        assertCenter(skinned[.chatChannelViewsInBubble_outgoing], palette.grayIconBubble_outgoing)
    }

    func testAssetNamesAndKeysTakeTheSkinDrawingWhereverTheIconIsFirstDrawn() throws {
        let palette = dayClassicPalette
        ThemeIconRoles.apply([:], icons: try set(["Icon_ChannelViews": square, "composeNewChat": square]))
        let icons = generateIcons(from: palette, bubbled: false)
        TelegramVectorIcons.bundled {
            XCTAssertGreaterThan(coverage(icons[.chatChannelViewsInBubble_incoming]), 0.9)
            XCTAssertGreaterThan(coverage(icons[.composeNewChat]), 0.9)
            XCTAssertNil(TelegramVectorIcons.activeSkin)
        }
        let other = DispatchQueue(label: "skin-icons-first-draw")
        other.sync { XCTAssertGreaterThan(coverage(icons[.chatChannelViewsOutBubble]), 0.9) }
        let protected = generateBundledIcons(from: palette, bubbled: false)
        XCTAssertLessThan(coverage(protected[.chatChannelViewsInBubble_incoming]), 0.5)
        XCTAssertLessThan(coverage(protected[.composeNewChat]), 0.5)
    }

    func testSwitchingSkinsBumpsTheGenerationAndDropsTheOldDrawings() throws {
        let start = ThemeIconRoles.generation
        weak var released: LoomIconSet?
        try autoreleasepool {
            let first = try set(["composeNewChat": square])
            released = first
            ThemeIconRoles.apply([:], icons: first)
            XCTAssertEqual(ThemeIconRoles.generation, start + 1)
            ThemeIconRoles.apply([:], icons: first)
            XCTAssertEqual(ThemeIconRoles.generation, start + 1)
            let icons = generateIcons(from: dayClassicPalette, bubbled: false)
            XCTAssertGreaterThan(coverage(icons[.composeNewChat]), 0.9)
            XCTAssertEqual(first.cachedImages, 1)
            let second = try set(["composeNewChat": corner])
            ThemeIconRoles.apply([:], icons: second)
            XCTAssertEqual(ThemeIconRoles.generation, start + 2)
            let switched = generateIcons(from: dayClassicPalette, bubbled: false)
            XCTAssertEqual(coverage(switched[.composeNewChat]), 0.0625, accuracy: 0.02)
        }
        XCTAssertNil(released)
        ThemeIconRoles.apply([:], icons: nil)
        XCTAssertEqual(ThemeIconRoles.generation, start + 3)
        XCTAssertNil(TelegramVectorIcons.skin)
        XCTAssertLessThan(coverage(generateIcons(from: dayClassicPalette, bubbled: false)[.composeNewChat]), 0.5)
        let empty = LoomIconSet(table: try LoomVectorTable(bytes: try LoomVectorTable.encode([LoomVectorTable.Entry]())))
        ThemeIconRoles.apply([:], icons: empty)
        XCTAssertNil(TelegramVectorIcons.skin)
        XCTAssertEqual(ThemeIconRoles.generation, start + 3)
    }

    func testLookupsWithoutASkinCostWhatTheBundledLookupCosts() throws {
        let names = TelegramVectorIcons.table?.names.prefix(16).map { $0 } ?? []
        guard !names.isEmpty else { return }
        for name in names { _ = TelegramVectorIcons.bundledImage(named: name) }
        var base: [Double] = []
        var lookup: [Double] = []
        for _ in 0..<5 {
            for (side, body) in [(0, { (name: String) in _ = TelegramVectorIcons.bundledImage(named: name) }), (1, { (name: String) in _ = TelegramVectorIcons.image(named: name) })] {
                let start = DispatchTime.now().uptimeNanoseconds
                for _ in 0..<20_000 { for name in names { body(name) } }
                let ns = Double(DispatchTime.now().uptimeNanoseconds - start) / Double(20_000 * names.count)
                if side == 0 { base.append(ns) } else { lookup.append(ns) }
            }
        }
        print("skin-icons lookup ns/op without a skin: bundled min \(base.min()!) skin-aware min \(lookup.min()!)")
        XCTAssertNil(TelegramVectorIcons.skin)
    }

    func testTDesktopDemoSheetDayAndNight() throws {
        let folder = Self.root.appendingPathComponent("skins/tdesktop/icons")
        var sources: [String: String] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "svg" {
            sources[file.deletingPathExtension().lastPathComponent] = try String(contentsOf: file, encoding: .utf8)
        }
        XCTAssertEqual(Set(sources.keys), ["Icon_SearchField", "Icon_NewMessage", "Icon_ChatAttach", "Icon_TabSettings", "gearshape",
                                            "Icon_ChannelViews", "Icon_ChatList_PollBadge", "Icon_ChatListMention", "Icon_ReactionBadge",
                                            "settingsAppearance", "settingsAskQuestion", "settingsBusiness", "settingsFaq", "settingsFilters",
                                            "settingsGeneral", "settingsLanguage", "settingsNotifications", "settingsSecurity", "settingsSessions",
                                            "settingsStickers", "settingsStorage", "settingsStories", "chat_header_translate_actions"])
        let icons = try set(sources)
        for name in sources.keys { XCTAssertNotNil(icons.image(named: name), name) }
        guard let output = ProcessInfo.processInfo.environment["SKIN_ICONS_SHOTS"] else { return }
        let assets = Self.root.appendingPathComponent("Telegram-Mac/Assets.xcassets")
        func asset(_ name: String) -> NSImage? {
            let set = assets.appendingPathComponent(name + ".imageset")
            guard let files = try? FileManager.default.contentsOfDirectory(at: set, includingPropertiesForKeys: nil) else { return nil }
            let images = files.filter { $0.pathExtension == "png" }.compactMap { NSImage(contentsOf: $0) }
            guard let first = images.min(by: { $0.size.width < $1.size.width }) else { return nil }
            let image = NSImage(size: first.size)
            for candidate in images { candidate.representations.forEach { $0.size = first.size; image.addRepresentation($0) } }
            return image
        }
        bundledAssets = [.iconSearchField: asset("Icon_SearchField"), .iconNewMessage: asset("Icon_NewMessage"), .iconChatAttach: asset("Icon_ChatAttach"), .iconTabSettings: asset("Icon_TabSettings")].compactMapValues { $0 }
        setUp()
        for (look, palette) in [("day", dayClassicPalette), ("night", nightAccentPalette)] {
            func row(_ icons: TelegramIconsTheme) -> [CGImage] {
                let search = TelegramThemeHooks.shared.image(.iconSearchField).precomposed(palette.grayIcon)
                var symbol: CGImage?
                if let gear = TelegramVectorIcons.skinImage(named: "gearshape") {
                    symbol = gear.precomposed(palette.grayText)
                } else if #available(macOS 11.0, *) {
                    symbol = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 17, weight: .regular))?.precomposed(palette.grayText)
                }
                return [search, icons[.composeNewChat], icons[.chat_input_attach], icons[.tab_settings]] + (symbol.map { [$0] } ?? [])
            }
            ThemeIconRoles.apply([:], icons: nil)
            let before = row(generateIcons(from: palette, bubbled: false))
            ThemeIconRoles.apply([:], icons: icons)
            let after = row(generateIcons(from: palette, bubbled: false))
            ThemeIconRoles.apply([:], icons: nil)
            let scale: CGFloat = 2
            let cell: CGFloat = 64
            let width = Int(cell * CGFloat(max(before.count, after.count)) * scale), height = Int(cell * 2 * scale)
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
            context.setFillColor(palette.background.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for (line, images) in [after, before].enumerated() {
                for (index, image) in images.enumerated() {
                    let points = CGSize(width: CGFloat(image.width) / System.backingScale, height: CGFloat(image.height) / System.backingScale)
                    let origin = CGPoint(x: (CGFloat(index) * cell + (cell - points.width) / 2) * scale, y: (CGFloat(line) * cell + (cell - points.height) / 2) * scale)
                    context.draw(image, in: CGRect(origin: origin, size: CGSize(width: points.width * scale, height: points.height * scale)))
                }
            }
            let image = try XCTUnwrap(context.makeImage())
            let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: output).appendingPathComponent("tdesktop-icons-\(look).png"))
        }
    }
}
