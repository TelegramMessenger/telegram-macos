import AppKit
import ImageIO
import LoomTelegram
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class IconScaleSizingTests: XCTestCase {
    private static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private final class FixedIconSource: LoomImageSource {
        let prefix: String
        let sizes: [String: CGSize]

        init(prefix: String, sizes: [String: CGSize]) {
            self.prefix = prefix
            self.sizes = sizes
        }

        func handles(_ name: String) -> Bool {
            name.hasPrefix(prefix)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            let key = String(name.split(separator: ":").last ?? "")
            let pointSize = sizes[name] ?? sizes[key] ?? CGSize(width: 24, height: 24)
            let factor = max(1, scale)
            let w = max(1, Int((pointSize.width * factor).rounded()))
            let h = max(1, Int((pointSize.height * factor).rounded()))
            update(IconScaleSizingTests.solidImage(width: w, height: h), false)
            return nil
        }
    }

    private final class AssetIconSource: LoomImageSource {
        private let images: [String: CGImage]

        init(_ paths: [String: String]) throws {
            var loaded: [String: CGImage] = [:]
            for (name, rel) in paths {
                let url = IconScaleSizingTests.repository.appendingPathComponent("Telegram-Mac/Assets.xcassets/" + rel)
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil), rel)
                loaded[name] = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), rel)
            }
            self.images = loaded
        }

        func handles(_ name: String) -> Bool {
            images[name] != nil
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(images[name], false)
            return nil
        }
    }

    private static func solidImage(width: Int, height: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    private func elements(in root: Element, where predicate: (Element) -> Bool) -> [Element] {
        var out: [Element] = []
        root.forEachDescendant { if predicate($0) { out.append($0) } }
        return out
    }

    private func drawnSize(_ element: Element) -> CGSize {
        element.frame.inset(by: element.style.padding).size
    }

    private func drawnFrame(_ element: Element, in view: LoomView) -> CGRect {
        view.absoluteFrame(element).inset(by: element.style.padding)
    }

    func testSettingsRootIconsKeepLegacyPointSizeAtScale1AndScale2() throws {
        let url = Self.repository.appendingPathComponent("packages/SettingsUI/Sources/SettingsUI/Loom/settings.root.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))

        let data: Value = .record(LoomRecord([
            "ready": .bool(true), "g": .int(1), "user": .bool(false), "headerHeight": .int(90), "premium": .bool(false), "statusSet": .bool(false), "show2Fa": .bool(false),
            "support": .bool(false), "accounts": .list([]), "canAdd": .bool(false), "wallet": .bool(true), "walletTitle": .string("Money"), "walletText": .string("28.64"),
            "bots": .list([.record(["id": .string("bot:1"), "title": .string("Suggested Attach Bot"), "icon": .string("bot:1"), "isNew": .bool(true)])]),
            "hasProxy": .bool(false), "proxy": .string(""), "notificationsDenied": .bool(true), "lockdown": .bool(false), "lockdownText": .string(""),
            "sessions": .int(17), "language": .string("English"), "filters": .bool(true), "update": .bool(false), "updateText": .string(""),
            "passport": .bool(false), "premiumBlocked": .bool(true), "stars": .bool(false), "starsText": .string(""), "ton": .bool(false),
            "tonTitle": .string(""), "tonText": .string(""), "dictator": .bool(false), "dictatorTitle": .string(""), "dictatorText": .string(""),
            "version": .string("Telegram 12.0"),
        ]))

        let source2x = try AssetIconSource([
            "settingsRoot:1:settingsGeneral": "Icon_SettingsGeneral.imageset/ic_general@2x.png",
            "settingsRoot:1:settingsNotifications": "Icon_SettingsNotifications.imageset/ic_notifications@2x.png",
            "settingsRoot:1:settingsSecurity": "Icon_SettingsSecurity.imageset/ic_privacy@2x.png",
            "settingsRoot:1:settingsStorage": "Icon_SettingsStorage.imageset/ic_data@2x.png",
            "settingsRoot:1:settingsSessions": "Icon_PrivacySettings_ActiveSessions.imageset/sessions@2x.png",
            "settingsRoot:1:settingsAppearance": "Icon_AppearanceSettings.imageset/ic_theme@2x.png",
            "settingsRoot:1:settingsLanguage": "Icon_SettingsLanguage.imageset/ic_lang@2x.png",
            "settingsRoot:1:settingsStickers": "Icon_SettingsStickers.imageset/ic_stickers@2x.png",
            "settingsRoot:1:settingsFilters": "Icon_SettingsFilters.imageset/ic_filters@2x.png",
            "settingsRoot:1:settingsStories": "Icon_SettingsStories.imageset/my_profile@2x.png",
            "settingsRoot:1:money": "Icon_SettingsMoney.imageset/gramd@2x.png",
            "settingsRoot:1:bot:1": "Icon_SettingsGeneral.imageset/ic_general@2x.png",
            "settingsRoot:1:notificationsDenied": "Icon_MessageSentFailed.imageset/ChatMessageError@2x.png",
        ])

        var theme2x = LoomTheme.light
        theme2x.imageScale = 2
        var context2x = LoomUIContext(theme: theme2x, localize: { $0 })
        context2x.libraries = LoomTelegramLibraries.registry()
        let view2x = LoomView(document: document, context: context2x, initialState: ["data": data],
                              frame: NSRect(x: 0, y: 0, width: 320, height: 800), images: source2x, trust: .app, startsSources: false)
        view2x.updateNow()

        for name in [
            "settingsRoot:1:settingsStories", "settingsRoot:1:money", "settingsRoot:1:settingsGeneral", "settingsRoot:1:settingsNotifications",
            "settingsRoot:1:settingsSecurity", "settingsRoot:1:settingsStorage", "settingsRoot:1:settingsSessions",
            "settingsRoot:1:settingsAppearance", "settingsRoot:1:settingsLanguage", "settingsRoot:1:settingsStickers",
            "settingsRoot:1:settingsFilters",
        ] {
            let icon = try XCTUnwrap(elements(in: view2x.runtime.root) { $0.kind == .image && $0.style.image == name }.first, name)
            XCTAssertEqual(drawnSize(icon), CGSize(width: 24, height: 24), name)
            if let layer = icon.renderObject as? CALayer {
                XCTAssertEqual(layer.bounds.size, CGSize(width: 24, height: 24), name)
            }
        }
        let denied = try XCTUnwrap(elements(in: view2x.runtime.root) { $0.kind == .image && $0.style.image == "settingsRoot:1:notificationsDenied" }.first)
        XCTAssertEqual(drawnSize(denied), CGSize(width: 16, height: 16))
        if let layer = denied.renderObject as? CALayer {
            XCTAssertEqual(layer.bounds.size, CGSize(width: 16, height: 16))
        }

        let source1x = FixedIconSource(prefix: "settingsRoot:", sizes: [
            "notificationsDenied": CGSize(width: 16, height: 16),
        ])
        for scale in [CGFloat(1), CGFloat(2)] {
            var theme = LoomTheme.light
            theme.imageScale = scale
            var context = LoomUIContext(theme: theme, localize: { $0 })
            context.libraries = LoomTelegramLibraries.registry()
            let view = LoomView(document: document, context: context, initialState: ["data": data],
                                frame: NSRect(x: 0, y: 0, width: 320, height: 800), images: source1x, trust: .app, startsSources: false)
            view.setDeveloperRasterScale(scale)
            view.updateNow()

            let general = try XCTUnwrap(elements(in: view.runtime.root) { $0.kind == .image && $0.style.image == "settingsRoot:1:settingsGeneral" }.first)
            XCTAssertEqual(drawnSize(general), CGSize(width: 24, height: 24), "scale \(scale)")

            let walletRow = try XCTUnwrap(elements(in: view.runtime.root) { $0.style.id == "wallet" }.first)
            let walletText = try XCTUnwrap(elements(in: walletRow) { $0.kind == .text && $0.style.text == "Money" }.first)
            let newBadge = try XCTUnwrap(elements(in: walletRow) { $0.style.id == "wallet-badge" }.first)
            XCTAssertGreaterThanOrEqual(view.absoluteFrame(newBadge).minX - view.absoluteFrame(walletText).maxX, 4, "NEW badge keeps its leading spacing")
            let capsule = try XCTUnwrap(elements(in: newBadge) { $0.style.background == .token("accent") }.first)
            XCTAssertGreaterThan(drawnSize(capsule).width, 0, "scale \(scale)")
            XCTAssertGreaterThan(drawnSize(capsule).height, 0, "scale \(scale)")
        }
    }

    func testGiftActionButtonsKeep30PtIconsAtScale2AndScale1() throws {
        let url = Self.repository.appendingPathComponent("packages/StarsUI/Sources/StarsUI/Loom/stars.gift.nft.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        let actions: [Value] = [
            .record(["id": .string("transfer"), "icon": .string("starGiftNftIcon:transfer:light"), "titleSpans": .list([.record(["text": .string("Transfer"), "size": .double(13), "weight": .string("regular"), "color": .string("#ffffffcc")])]), "label": .string("Transfer"), "useGlass": .bool(false), "fill": .string("#ffffff33")]),
            .record(["id": .string("wear"), "icon": .string("starGiftNftIcon:wear:light"), "titleSpans": .list([.record(["text": .string("Wear"), "size": .double(13), "weight": .string("regular"), "color": .string("#ffffffcc")])]), "label": .string("Wear"), "useGlass": .bool(false), "fill": .string("#ffffff33")]),
            .record(["id": .string("sell"), "icon": .string("starGiftNftIcon:sell:light"), "titleSpans": .list([.record(["text": .string("Sell"), "size": .double(13), "weight": .string("regular"), "color": .string("#ffffffcc")])]), "label": .string("Sell"), "useGlass": .bool(false), "fill": .string("#ffffff33")]),
        ]
        let data: Value = .record([
            "ready": .bool(true), "mode": .string("quickLook"), "converted": .bool(true),
            "acceptsOnchainGift": .bool(false), "isConfirmingOnchainSale": .bool(false), "fromManualShow": .bool(false),
            "nameEnabled": .bool(true), "hasToggle": .bool(false), "toggleHasComment": .bool(false),
            "analytics": .string("gifts.unique"), "okText": .string("OK"), "okHidden": .bool(false), "hasUniqueGift": .bool(true),
            "header": .record([
                "height": .int(270), "titleSpans": .list([.record(["text": .string("Gift #1"), "size": .double(18), "weight": .string("medium"), "color": .string("#ffffffff")])]),
                "infoText": .string(""), "infoSpans": .null, "hasInfoLink": .bool(false), "hasAuthorMenu": .bool(false), "authorPillColor": .string(""),
                "hasVariants": .bool(false), "variantsSpans": .list([]), "hasOnSale": .bool(false), "onSaleSpans": .list([]),
                "onSalePillHeight": .int(20), "stacksOnSaleAboveInfo": .bool(false), "giftMessage": .null, "giftMessageHeight": .int(0),
                "backdropKey": .string(""), "modelKey": .string(""), "modelRev": .int(0), "avatarKey": .string(""), "wearTooltip": .string(""),
                "glassTint": .string(""), "craftGlassTint": .string(""), "darkIcon": .bool(false), "showCraftButton": .bool(false),
                "actions": .list(actions), "menuItems": .list([]),
            ]),
            "explorerLink": .string(""), "showTopBlockchainInfo": .bool(false), "showBottomBlockchainInfo": .bool(false),
            "showProfileVisibility": .bool(false), "profileSaved": .bool(false),
            "table": .record(["leftWidth": .int(80), "rows": .list([])]),
            "wearTitle": .string(""), "wearInfo": .string(""), "options": .list([]),
        ])

        let assets2x = try AssetIconSource([
            "starGiftNftIcon:transfer:light": "Icon_NFT_Transfer.imageset/ic_pf_transfer@2x.png",
            "starGiftNftIcon:wear:light": "Icon_NFT_Wear.imageset/ic_pf_wear@2x.png",
            "starGiftNftIcon:sell:light": "Icon_Nft_Sell.imageset/sell_30@2x.png",
        ])
        let assets1x = try AssetIconSource([
            "starGiftNftIcon:transfer:light": "Icon_NFT_Transfer.imageset/ic_pf_transfer.png",
            "starGiftNftIcon:wear:light": "Icon_NFT_Wear.imageset/ic_pf_wear.png",
            "starGiftNftIcon:sell:light": "Icon_Nft_Sell.imageset/sell_30.png",
        ])

        for (scale, source) in [(CGFloat(2), assets2x), (CGFloat(1), assets1x)] {
            var theme = LoomTheme.dark
            theme.imageScale = scale
            var context = LoomUIContext(theme: theme, localize: { $0 })
            context.libraries = LoomTelegramLibraries.registry()
            let view = LoomView(document: document, context: context, initialState: ["data": data],
                                frame: NSRect(x: 0, y: 0, width: 340, height: 420), images: source, trust: .app, startsSources: false)
            view.setDeveloperRasterScale(scale)
            view.updateNow()

            for iconName in ["starGiftNftIcon:transfer:light", "starGiftNftIcon:wear:light", "starGiftNftIcon:sell:light"] {
                let icon = try XCTUnwrap(elements(in: view.runtime.root) { $0.kind == .image && $0.style.image == iconName }.first, iconName)
                XCTAssertEqual(icon.frame.size, CGSize(width: 30, height: 30), "\(iconName) at scale \(scale)")
            }
        }
    }

    func testBoostScreenSourceIconsKeepPointSizeAtScale2() throws {
        let url = Self.repository.appendingPathComponent("packages/StatisticsUI/Sources/StatisticsUI/Loom/channel.booststats.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        let data: Value = .record([
            "status": .record(["level": .int(1), "boosts": .int(5), "current": .int(3), "next": .int(10), "counterWidth": .int(74), "levelLabelWidth": .int(43), "premiumCount": .int(2), "premiumFraction": .double(0.2)]),
            "boosters": .list([.record(["id": .string("a"), "title": .string("Alice"), "subtitle": .string("Soon"), "avatar": .string(""), "multiplier": .int(4), "reason": .string("")])]),
            "boosterCount": .int(1),
            "prepaid": .list([.record(["id": .string("1"), "title": .string("Giveaway"), "subtitle": .string("3 months"), "art": .string("boostStats:stars"), "countArt": .string("boostStats:prepaidCount:4")])]),
            "giftsAvailable": .bool(true),
            "link": .string(""),
            "premiumColors": .list([.string("#6B93FF"), .string("#976FFF"), .string("#E46ACE")]),
        ])
        let source = FixedIconSource(prefix: "boostStats:", sizes: [
            "boostStats:boost": CGSize(width: 30, height: 30),
            "boostStats:giveaway": CGSize(width: 30, height: 30),
            "boostStats:info": CGSize(width: 30, height: 30),
            "boostStats:lightning": CGSize(width: 30, height: 30),
            "boostStats:multiplier": CGSize(width: 8, height: 12),
            "boostStats:stars": CGSize(width: 24, height: 24),
            "boostStats:gifts": CGSize(width: 24, height: 24),
            "boostStats:prepaidCount:4": CGSize(width: 36, height: 20),
        ])
        var theme = LoomTheme.light
        theme.imageScale = 2
        var context = LoomUIContext(theme: theme, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        let view = LoomView(document: document, context: context, initialState: ["data": data, "isGroup": .bool(true), "screenWidth": .int(528)],
                            frame: NSRect(x: 0, y: 0, width: 528, height: 800), images: source, trust: .app, startsSources: false)
        view.updateNow()

        for (name, expected) in [
            ("boostStats:boost", CGSize(width: 30, height: 30)),
            ("boostStats:giveaway", CGSize(width: 30, height: 30)),
            ("boostStats:info", CGSize(width: 30, height: 30)),
            ("boostStats:lightning", CGSize(width: 30, height: 30)),
            ("boostStats:multiplier", CGSize(width: 8, height: 12)),
            ("boostStats:stars", CGSize(width: 24, height: 24)),
            ("boostStats:gifts", CGSize(width: 24, height: 24)),
            ("boostStats:prepaidCount:4", CGSize(width: 36, height: 20)),
        ] {
            let icon = try XCTUnwrap(elements(in: view.runtime.root) { $0.kind == .image && $0.style.image == name }.first, name)
            XCTAssertEqual(drawnSize(icon), expected, name)
        }
    }

    func testThemeImagePointSizeHonorsImageScaleAt1xAnd2x() throws {
        let document = try LoomCompiler.compile("VStack { Image(\"icon.sample\") }")
        for (imageScale, viewScale, pixels) in [
            (CGFloat(2), CGFloat(2), 48),
            (CGFloat(1), CGFloat(1), 24),
            (CGFloat(2), CGFloat(1), 48),
        ] {
            var theme = LoomTheme.light
            theme.imageScale = imageScale
            let img = Self.solidImage(width: pixels, height: pixels)
            theme.images = { $0 == "icon.sample" ? img : nil }
            let view = LoomView(document: document, theme: theme, frame: NSRect(x: 0, y: 0, width: 200, height: 200))
            view.setDeveloperRasterScale(viewScale)
            view.updateNow()
            let icon = try XCTUnwrap(elements(in: view.runtime.root) { $0.kind == .image }.first)
            XCTAssertEqual(icon.frame.size, CGSize(width: 24, height: 24), "imageScale=\(imageScale) viewScale=\(viewScale)")
        }
    }

    func testPipelineImageSourceDoesNotTriggerLoadDuringLayout() throws {
        let pipeline = LoomImagePipeline()
        var loaderCalls = 0
        pipeline.register("async:") { _, _, _, deliver in
            loaderCalls += 1
            deliver(Self.solidImage(width: 48, height: 48), true)
            return nil
        }
        let document = try LoomCompiler.compile("VStack { Image(\"async:item\") }")
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 200, height: 200), images: pipeline, rendersInitially: false)
        view.layoutEngine.layout(view.runtime.root, in: CGSize(width: 200, height: 200))
        XCTAssertEqual(pipeline.loads, 0)
        XCTAssertEqual(loaderCalls, 0)
    }
}
