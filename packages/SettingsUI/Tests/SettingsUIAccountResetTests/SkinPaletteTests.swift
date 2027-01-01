import ColorPalette
import Colors
@testable import InputDataUI
@_spi(CompilerService) import LoomCompilerXPC
import LoomApp
import LoomTelegram
import LoomUI
import XCTest
import ThemeSettings
import TelegramCore
@testable import SettingsUI

final class SkinPaletteTests: XCTestCase {
    private func heights(_ entries: [LoomMenuEntry]) throws -> [CGFloat] {
        var shown: LoomView?
        let presented = LoomMenuDocument.presenter(entries, document: try XCTUnwrap(LoomMenuDocument.document), context: LoomUIContext(theme: .light, localize: { $0 }), style: LoomMenuDocument.style(), followsTheme: false) { document, context, state in
            let view = LoomView(document: document, context: context, initialState: state, frame: CGRect(x: 0, y: 0, width: 240, height: 400), trust: .app)
            shown = view
            return view
        }
        _ = presented.1()
        shown?.updateNow()
        return entries.indices.filter { entries[$0].title != "Peer" }.compactMap { shown?.pageRect(id: "menu.\($0)")?.height }
    }

    func testPicturesOfASkinArePremultipliedAndCheckedAgainstTheirSize() {
        let rgba = Data([200, 100, 50, 255, 200, 100, 50, 51])
        XCTAssertEqual(TelegramSkins.premultiplied(rgba), [50, 100, 200, 255, 10, 20, 40, 51])
        XCTAssertEqual(TelegramSkins.image(width: 2, height: 1, rgba: rgba)?.width, 2)
        XCTAssertNil(TelegramSkins.image(width: 1, height: 1, rgba: Data(count: 8)))
        XCTAssertNil(TelegramSkins.image(width: Int.max, height: 2, rgba: Data(count: 8)))
    }

    func testPaletteKeysMatchThePaletteModel() {
        XCTAssertEqual(LoomSkinPackage.paletteKeys, Set(PaletteColor.allCases.map(\.stringValue)).union(["bubbleBackground_outgoing"]))
    }

    func testPatchRecoloursOnlyListedKeysAndKeepsTheTheme() {
        let base = dayClassicPalette
        let patched = TelegramSkins.patched(base, colors: [
            "bubbleBackground_incoming": "#FFFFFF", "bubbleBackground_outgoing": "#EFFDDE",
            "chatBackground": "#E6EBEE", "grayTextBubble_outgoing": "#6DB566CC", "grayHighlight": "#6DB56633", "madeUp": "#123456", "text": "#FFF"
        ])
        XCTAssertFalse(patched === base)
        XCTAssertEqual(patched.name, base.name)
        XCTAssertEqual(patched.isDark, base.isDark)
        XCTAssertEqual(patched.parent, base.parent)
        XCTAssertEqual(patched.wallpaper, base.wallpaper)
        XCTAssertEqual(patched.bubbleBackground_outgoing.map(\.hexString), ["#EFFDDE"])
        XCTAssertEqual(patched.chatBackground.hexString, "#E6EBEE")
        XCTAssertEqual(patched.text.hexString, base.text.hexString)
        XCTAssertEqual(patched.accent.hexString, base.accent.hexString)
        XCTAssertEqual(patched.grayHighlight.alphaComponent, 0.2, accuracy: 0.01)
        XCTAssertEqual(patched.grayTextBubble_outgoing.alphaComponent, 1)
    }

    func testNoSkinLeavesThePaletteInstanceUntouched() {
        for base in [dayClassicPalette, nightAccentPalette] {
            XCTAssertTrue(TelegramSkins.shared.resolve(ThemePaletteSettings.defaultTheme.withUpdatedPalette(base)).settings.palette === base)
            XCTAssertTrue(TelegramSkins.patched(base, colors: ["madeUp": "#FFFFFF"]) === base)
        }
    }

    func testSkinRestoresOriginalThemeAcrossSwitchesAndRelaunch() throws {
        let original = ThemePaletteSettings.defaultTheme.selectingLocalPalette(whitePalette)
            .updateWallpaper { _ in ThemeWallpaper(wallpaper: .color(0xff123456), associated: nil) }
        let first = original.applyingSkin("first").withUpdatedToDefault(dark: true)
        XCTAssertTrue(first.palette.isDark && first.skin?.selected == true)
        let other = first.applyingSkin("second").selectingLocalPalette(whitePalette).withUpdatedFontSize(17)
        let stored = try XCTUnwrap(EnginePreferencesEntry(other)?.get(ThemePaletteSettings.self))
        XCTAssertEqual(stored.applyingSkin("second").skin?.selected, false)
        XCTAssertEqual(stored.applyingSkin("second", dark: false).skin?.selected, true)
        XCTAssertEqual(stored.applyingSkin(nil), original.withUpdatedFontSize(17))
    }

    func testAChosenAccentIsKeptForTheDayAndTheNightOfTheSkin() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../skins/tdesktop")
        let shipped = try JSONSerialization.data(withJSONObject: XCTUnwrap(LoomSkinFolder.package(LoomSkinFolder.read(folder, limit: LoomSkinFolder.maximumFolderBytes))["style"]))
        let skin = TelegramSkins.runtime(try package("desk", style: String(decoding: shipped, as: UTF8.self)), source: URL(fileURLWithPath: "/desk.tgskin")), plain = ThemePaletteSettings.defaultTheme.applyingSkin("desk")
        XCTAssertEqual(TelegramSkins.resolve(plain, for: skin).settings.palette.accentList.prefix(2).map(\.accent.hexString), ["#40A7E3", "#45BCE7"])
        let both = plain.withUpdatedAccentColor(PaletteAccentColor(PlatformColor(rgb: 0xD46C99))).withUpdatedToDefault(dark: true).withUpdatedAccentColor(PaletteAccentColor(PlatformColor(rgb: 0xFFF6E0)))
        let stored = try XCTUnwrap(EnginePreferencesEntry(both)?.get(ThemePaletteSettings.self)), light = stored.withUpdatedToDefault(dark: false)
        for (settings, colors) in [(stored, ["#FFF6E0", "#FFF5E1"]), (light, ["#D46C99", "#BF4B7D"]), (light.resettingToDefaults(), ["#40A7E3", "#168ACD"])] {
            let result = TelegramSkins.resolve(settings, for: skin), style = skin.tinted(result.settings.skin?.accents ?? [:]).package.style
            XCTAssertEqual([result.settings.palette.basicAccent, result.settings.palette.accent].map(\.hexString), colors)
            XCTAssertEqual((settings.palette.isDark ? style?.night : style?.day)?["accent"], colors[1])
            XCTAssertTrue(result.skinned)
        }
        XCTAssertFalse(TelegramSkins.resolve(stored.selectingLocalPalette(whitePalette), for: skin).skinned)
        XCTAssertEqual(stored.applyingSkin("other").skin?.accents, [:])
    }

    func testModalRadiusSkipsProtectedScreens() {
        defer { LoomSkinHost.modalCornerRadius = nil }
        XCTAssertEqual(LoomSkinHost.cornerRadius(20, screen: "settings.root"), 20)
        LoomSkinHost.modalCornerRadius = 8
        XCTAssertEqual(LoomSkinHost.cornerRadius(20, screen: "settings.root"), 8)
        XCTAssertEqual(LoomSkinHost.cornerRadius(20, screen: "auth.code"), 20)
        XCTAssertEqual(LoomSkinHost.cornerRadius(20, screen: nil), 20)
    }

    func testComposerPanelsReachTheChatInputChromeOnly() throws {
        defer { TelegramSkins.applyChrome(nil) }
        TelegramSkins.applyChrome(try JSONDecoder().decode(LoomSkinStyle.self, from: Data(##"{"composer": {"layout": "bar", "panels": "bar"}}"##.utf8)))
        XCTAssertEqual(LoomSkinHost.chatMetrics(for: "chat.screen"), ["composer": "bar", "composerPanelInset": 0])
        XCTAssertEqual(LoomSkinHost.chatMetrics(for: "auth.code"), .record(LoomRecord()))
        TelegramSkins.applyChrome(try JSONDecoder().decode(LoomSkinStyle.self, from: Data(##"{"composer": {"layout": "bar"}}"##.utf8)))
        XCTAssertEqual(LoomSkinHost.chatMetrics(for: "chat.screen"), ["composer": "bar"])
        TelegramSkins.applyChrome(try JSONDecoder().decode(LoomSkinStyle.self, from: Data(##"{"tokens": {"composerHeight": 46, "composerEdge": 4}, "composer": {"layout": "bar"}}"##.utf8)))
        XCTAssertEqual(LoomSkinHost.chatMetrics(for: "chat.screen"), ["composer": "bar", "tokens": ["composerHeight": 46, "composerEdge": 4]])
        TelegramSkins.applyChrome(nil)
        XCTAssertNil(LoomSkinHost.chat)
    }

    func testSkinChromeReachesProtectedScreensOnlyFromAnOfficialChain() {
        defer {
            LoomSkinHost.stylesProtected = false
            LoomSkinHost.implemented = []
            LoomSkinHost.modalCornerRadius = nil
        }
        XCTAssertFalse(LoomSkinHost.styles(screen: nil))
        for id in ["alerts.modal", "chat.delete_group_messages", "report.complicated", "payments.checkout", "modal.chrome"] {
            XCTAssertFalse(LoomSkinHost.styles(screen: id), id)
        }
        LoomSkinHost.modalCornerRadius = 8
        LoomSkinHost.implemented = ["ModalChromeFooter", "ModerationPage"]
        XCTAssertEqual(LoomSkinHost.cornerRadius(20, screen: "alerts.modal"), 20)
        XCTAssertEqual(LoomSkinHost.cornerRadius(20, screen: "settings.root"), 8)
        XCTAssertTrue(LoomSkinHost.styles(screen: "settings.root"))
        XCTAssertFalse(LoomSkinHost.styles(screen: "chat.delete_group_messages"))
        LoomSkinHost.stylesProtected = true
        for id in ["alerts.modal", "chat.delete_group_messages", "report.complicated", "settings.root"] {
            XCTAssertTrue(LoomSkinHost.styles(screen: id), id)
        }
        XCTAssertEqual(LoomSkinHost.cornerRadius(20, screen: "alerts.modal"), 8)
    }

    func testPanelInsetsDoNotRequireAHeaderOrComposerBand() throws {
        defer { TelegramSkins.applyChrome(nil) }
        TelegramSkins.applyChrome(try package("panel", style: ##"{"chatHeader":{"panels":"bar"},"composer":{"panels":"bar"},"chatListButtons":"title","tokens":{"pinnedPanelHeight":49,"requestsPanelHeight":33}}"##).style)
        XCTAssertEqual(LoomSkinHost.chatMetrics(for: "chat.screen"), ["panelInset": 0, "composerPanelInset": 0,
                                                                          "tokens": ["pinnedPanelHeight": 49, "requestsPanelHeight": 33]])
        XCTAssertEqual(LoomSkinHost.chat?.titleActionWidth, 38)
        TelegramSkins.applyChrome(try JSONDecoder().decode(LoomSkinStyle.self, from: Data(##"{"chatListButtons":"sidebar","tokens":{"chatListBarHeight":54}}"##.utf8)))
        XCTAssertEqual(LoomSkinHost.chat?.tokens, .record(LoomRecord(["chatListBarHeight": .int(54)])))
        XCTAssertEqual(LoomSkinHost.chat?.titleActionWidth, 0)
        TelegramSkins.applyChrome(try JSONDecoder().decode(LoomSkinStyle.self, from: Data("{}".utf8)))
        XCTAssertEqual(LoomSkinHost.chatMetrics(for: "chat.screen"), .record(LoomRecord()))
        XCTAssertEqual(LoomSkinHost.chat?.titleActionWidth, 0)
    }

    func testChromeTokensReachTheHostsAndClearWithoutASkin() throws {
        defer { TelegramSkins.applyChrome(nil) }
        let json = ##"""
        {"tokens": {"chatHeaderHeight": 54, "chatNameFontSize": 13, "chatHeaderSearchFirst": 1},
         "chatHeader": {"layout": "bar", "avatar": false}, "composer": {"layout": "bar"},
         "menu": {"radius": 8, "padding": 8, "itemHeight": 30, "day": {"background": "#FFFFFF", "separator": "#F1F1F1"}, "night": {"separator": "#232F39"}, "stage": {"background": "#292D33", "hover": "#343940"}},
         "scrollbar": {"width": 4, "inset": 3, "day": "#00000053"},
         "wallpaper": {"day": {"colors": ["#DBDDBB", "#6BA587", "#D5D88D", "#88B884"], "pattern": true, "intensity": 50}, "night": {"colors": ["#0E1621"]}}}
        """##
        let style = try JSONDecoder().decode(LoomSkinStyle.self, from: Data(json.utf8))
        TelegramSkins.applyChrome(style)
        XCTAssertEqual(LoomSkinHost.chat?.chatNameFontSize, 13)
        XCTAssertEqual(LoomSkinHost.chatMetrics(for: "chat.screen"), [
            "headerBand": 54, "avatarLimit": 0, "composer": "bar",
            "tokens": ["chatHeaderHeight": 54, "chatNameFontSize": 13, "chatHeaderSearchFirst": 1]
        ])
        XCTAssertEqual(LoomSkinHost.chatMetrics(for: "auth.code"), .record(LoomRecord()))
        XCTAssertEqual(LoomMenuDocument.skinState(dark: false), ["padding": 8, "background": "#FFFFFF", "separator": "#F1F1F1"])
        XCTAssertEqual(LoomMenuDocument.skinState(dark: true), ["padding": 8, "separator": "#232F39"])
        for dark in [false, true] {
            XCTAssertEqual(LoomMenuDocument.skinState(dark: dark, stage: true), ["padding": 8, "background": "#292D33", "hover": "#343940"])
        }
        XCTAssertEqual(LoomMenuDocument.style(stage: true).fill, LoomSkinMenuStyle.color("#292D33"))
        let entries = [LoomMenuEntry(title: "Copy", data: ["title": "Copy"]), LoomMenuEntry(title: "", separator: true, data: ["separator": true]),
                       LoomMenuEntry(title: "Peer", data: ["title": "Peer", "row": "peer"]), LoomMenuEntry(title: "Tall", data: ["title": "Tall", "height": 40]),
                       LoomMenuEntry(title: "More", submenu: [LoomMenuEntry(title: "Inner", data: ["title": "Inner"])], data: ["title": "More"])]
        XCTAssertEqual(try heights(entries), [32, 42, 32])
        XCTAssertEqual(try heights(entries[4].submenu), [32])
        XCTAssertEqual(LoomScrollIndicator.style, LoomScrollIndicator.Style(width: 4, radius: 2, inset: 3, day: LoomSkinMenuStyle.color("#00000053"), night: nil))
        XCTAssertEqual(LoomSkinMenuStyle.color("#00000053")?.alpha ?? 0, 0x53 / 255, accuracy: 0.001)
        XCTAssertNil(LoomSkinMenuStyle.color("#FFF"))
        XCTAssertEqual(LoomSkinHost.wallpaper(dark: false), LoomSkinWallpaper(colors: ["#DBDDBB", "#6BA587", "#D5D88D", "#88B884"], rotation: 0, pattern: true, intensity: 50))
        XCTAssertEqual(LoomSkinHost.wallpaper(dark: true), LoomSkinWallpaper(colors: ["#0E1621"], rotation: 0, pattern: false, intensity: 50))

        TelegramSkins.applyChrome(style, colors: false)
        XCTAssertNil(LoomSkinHost.wallpaper(dark: false))
        XCTAssertEqual(LoomSkinHost.menu?.stage, [:])
        XCTAssertEqual(LoomSkinHost.chat?.chatNameFontSize, 13)
        TelegramSkins.applyChrome(nil)
        XCTAssertNil(LoomSkinHost.chat)
        XCTAssertNil(LoomSkinHost.menu)
        XCTAssertNil(LoomScrollIndicator.style)
        XCTAssertNil(LoomSkinHost.wallpaper(dark: false))
        XCTAssertEqual(LoomSkinHost.chatMetrics(for: "chat.screen"), .record(LoomRecord()))
        XCTAssertEqual(LoomMenuDocument.skinState(dark: false), .record(LoomRecord()))
        XCTAssertEqual(try heights(entries), [28, 42, 28])
    }

    private func package(_ id: String, style json: String) throws -> LoomSkinPackage {
        let manifest = try JSONDecoder().decode(LoomSkinManifest.self, from: Data(#"{"id": "\#(id)", "name": "\#(id)", "author": "test", "version": 1, "minimumBuild": 0, "maximumBuild": 999999, "minimumLoom": 0, "maximumLoom": 999}"#.utf8))
        let style = try JSONDecoder().decode(LoomSkinStyle.self, from: Data(json.utf8))
        return LoomSkinPackage(manifest: manifest, style: style, assets: [:], slots: [:], prelude: nil, replacements: [:], screens: [:], failures: [:])
    }

    func testThemeStylesApplyTheDayOrNightPaletteAndFontTokensAndFollowASkinSwitch() throws {
        let first = try package("first", style: ##"{"day": {"text": "#112233"}, "night": {"text": "#445566"}, "tokens": {"fontSize": 15, "rowFontSize": 14}}"##)
        let second = try package("second", style: ##"{"day": {"text": "#778899"}}"##)
        let day = LoomUIContext(theme: .light, localize: { $0 })
        let night = LoomUIContext(theme: .dark, localize: { $0 })
        XCTAssertEqual(TelegramSkins.variants(second).map(\.isDark), [false])
        let external = TelegramSkins.styled(day, package: first, images: [:], themes: TelegramSkins.themeStyles(first, colors: false))
        XCTAssertEqual(external.theme.colors["text"], day.theme.colors["text"])
        XCTAssertEqual(external.theme.fontSizes["row"]?.0, 14)
        let themes = TelegramSkins.themeStyles(first)
        let styledDay = TelegramSkins.styled(day, package: first, images: [:], themes: themes)
        XCTAssertEqual(styledDay.theme.colors["text"], LoomTheme.rgb(0x112233))
        XCTAssertEqual(styledDay.theme.fontSizes["body"]?.0, 15)
        XCTAssertEqual(styledDay.theme.fontSizes["row"]?.0, 14)
        XCTAssertNil(styledDay.theme.nativeFonts["body"])
        XCTAssertEqual(TelegramSkins.styled(day, package: first, images: [:], themes: themes).theme.identity, styledDay.theme.identity)
        XCTAssertEqual(TelegramSkins.styled(day, package: first, images: [:]).theme.identity, styledDay.theme.identity)
        XCTAssertEqual(TelegramSkins.styled(night, package: first, images: [:], themes: themes).theme.colors["text"], LoomTheme.rgb(0x445566))
        let switched = TelegramSkins.styled(day, package: second, images: [:], themes: TelegramSkins.themeStyles(second))
        XCTAssertEqual(switched.theme.colors["text"], LoomTheme.rgb(0x778899))
        XCTAssertEqual(switched.theme.fontSizes["body"]?.0, day.theme.fontSizes["body"]?.0)
        XCTAssertNotEqual(switched.theme.identity, styledDay.theme.identity)
    }

    func testThemeRolesFollowTheSkinBaseKeyAndKeepTheirAlpha() throws {
        let skin = try package("roles", style: ##"{"day": {"background": "#F1F1F1", "highlight": "#E5E5E5", "chatListHover": "#F0F0F0", "shadowLine": "#00000018"}}"##)
        let colors = TelegramSkins.styled(LoomUIContext(theme: .light, localize: { $0 }), package: skin, images: [:]).theme.colors
        XCTAssertEqual(colors["divider"], LoomTheme.rgb(0xF1F1F1))
        XCTAssertEqual(colors["buttonHover"], LoomTheme.rgb(0xE5E5E5))
        XCTAssertEqual(colors["chatListHover"], LoomTheme.rgb(0xF0F0F0))
        XCTAssertEqual(colors["shadowLine"], LoomTheme.rgb(0x000000, CGFloat(0x18) / 255))
        XCTAssertNil(colors["sidebarBadge"])
    }

    func testChatTypographyFollowsTheChatFontSize() {
        defer { LoomSkinHost.chat = nil }
        let base = LoomUIContext(theme: .light, localize: { $0 })
        XCTAssertEqual(LoomSkinHost.typography(base).theme.identity, base.theme.identity)
        for size in [16, 17] {
            LoomSkinHost.chat = LoomChatStyle(tokens: ["fontSize": size], bubbles: nil)
            XCTAssertEqual(LoomSkinHost.typography(base).theme.fontSizes["body"]?.0, CGFloat(size))
        }
        LoomSkinHost.chat = nil
        XCTAssertEqual(LoomSkinHost.typography(base).theme.fontSizes["body"]?.0, base.theme.fontSizes["body"]?.0)
    }

    func testLazySubmenusTakeTheSkinItemHeight() {
        defer { LoomSkinHost.menu = nil }
        LoomSkinHost.menu = LoomSkinMenuStyle(radius: nil, padding: nil, itemHeight: 32, day: [:], night: [:])
        var loaded: [LoomMenuEntry] = []
        let entry = LoomMenuEntry(title: "More", data: ["title": "More"], loadSubmenu: { done in done([LoomMenuEntry(title: "Inner", data: ["title": "Inner"])]) })
        entry.loadSubmenu? { loaded = $0 }
        XCTAssertEqual(try heights(loaded), [34])
    }
}
