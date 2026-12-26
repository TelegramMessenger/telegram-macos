import AppWiring
import ColorPalette
import Colors
import FoundationUtils
@testable import InputDataUI
import InputTextView
import LoomCompiler
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import XCTest
@testable import TelegramStart

final class StartLibrariesTests: XCTestCase {
    private let libraries = StartLibraries.registry { _, _ in nil }

    private func text(_ name: String, _ arguments: Value...) -> String { libraries.callPure(name, arguments).text }

    func testTheFilesOfTheAppLieBesideTheProgram() throws {
        guard Bundle.main.path(forResource: "en", ofType: "lproj") != nil else { throw XCTSkip("build.py puts the files there") }
        for name in ["mime-types.txt", "PhoneCountries.txt", "builtin-wallpaper-svg", "countries"] { XCTAssertNotNil(Bundle.main.path(forResource: name, ofType: nil), name) }
    }

    func testTheTonesAndEffectsLieBesideTheProgram() throws {
        guard Bundle.main.path(forResource: "en", ofType: "lproj") != nil else { throw XCTSkip("build.py puts the files there") }
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources").standardizedFileURL
        for folder in ["audio", "notifies", "sounds"] {
            let names = try FileManager.default.contentsOfDirectory(atPath: resources.appendingPathComponent(folder).path).filter { !$0.hasPrefix(".") }
            XCTAssertFalse(names.isEmpty, folder)
            for name in names { XCTAssertNotNil(Bundle.main.path(forResource: name, ofType: nil), name) }
        }
    }

    func testDocumentsGetTheDatesOfTheApp() {
        for timestamp: Int32 in [1_700_000_000, Int32(Date().timeIntervalSince1970) - 60] {
            XCTAssertFalse(text("app.fullDate", .int(Int(timestamp))).isEmpty)
            XCTAssertEqual(text("app.fullDate", .int(Int(timestamp))), stringForFullDate(timestamp: timestamp))
            XCTAssertFalse(text("app.listDate", .int(Int(timestamp))).isEmpty)
            XCTAssertEqual(text("app.listDate", .int(Int(timestamp))), DateUtils.string(forMessageListDate: timestamp))
        }
    }

    func testTheScreensWriteDatesInTheRegionOfTheSystem() throws {
        StartTheme.install { .standart }
        let document = try LoomCompiler.compile("state date = \"\"\non written(time) { date = formatDate(time, \"dateTimeSeconds\") }\nRect()", trust: .app)
        let runtime = LoomRuntime(document: document, environment: StartLibraries.context(libraries).makeEnvironment(), trust: .app), time = 1_766_574_000
        XCTAssertTrue(runtime.handle("written", [.int(time)]))
        XCTAssertEqual(runtime.value(of: "date")?.asString, DateSelectorUtil.chatFullDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(time))))
    }

    func testADocumentWearsTheColorsThatItsScreenAsksFor() {
        StartTheme.install { .standart }
        for palette in [dayClassicPalette, nightAccentPalette] { XCTAssertEqual(StartLibraries.context(libraries, theme.withUpdatedColors(palette)).theme.colors["text"], palette.text.cgColor) }
    }

    func testAnEmojiReachesTheFieldNextToItsSmiley() throws {
        _ = PortableWindow(size: CGSize(width: 300, height: 40))
        StartTheme.install { .standart }
        let document = try LoomCompiler.compile("state title = \"ab\"\nTextField(\"Name\", text: $title).rich([\"transforms\": false]).id(\"title\")", trust: .app)
        let view = LoomView(document: document, context: StartLibraries.context(libraries), frame: CGRect(x: 0, y: 0, width: 300, height: 40), trust: .app)
        view.updateNow()
        let input = try XCTUnwrap(LoomRichInputControl.find(in: view, id: "title"))
        input.insert(.init(string: "🙂"), at: 1)
        XCTAssertEqual(view.runtime.value(of: "title"), .string("a🙂b"))
    }

    func testADateMomentHasATitleAndATime() {
        guard case let .record(moment) = libraries.callPure("app.dateMoment", [.int(1_700_000_000)]) else { return XCTFail() }
        let date = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertFalse(DateSelectorUtil.formatDay(date).isEmpty)
        XCTAssertEqual(moment["title"], .string(DateSelectorUtil.formatDay(date)))
        XCTAssertEqual(moment["time"], .string(DateSelectorUtil.shortFormatTime(date)))
    }

    func testAWindowWritesOnTheAccentAsAPageDoes() throws {
        StartTheme.install { .standart }
        defer { setDefaultTheme() }
        let yellow = PaletteAccentColor(PlatformColor(rgb: 0xffcc00))
        for palette in [dayClassicPalette, dayClassicPalette.withAccentColor(yellow), monochromePalette, monochromeDarkPalette] {
            telegramUpdateTheme(theme.withUpdatedColors(palette), animated: false)
            let page = LoomTheme.telegram(theme.colors, nextIcon: nil)
            let environment = LoomUIEnvironment { [libraries] in
                var context = LoomUIContext(theme: page, localize: { $0 })
                context.libraries = libraries
                return context
            }
            let form = try XCTUnwrap(LoomScreens.controller("sessions.renamedevice", environment: environment, account: self) as? LoomScreenModal)
            let window = ModalChromeState.context(controller: form, interactions: nil).theme
            for name in ["accent", "accentText"] {
                XCTAssertEqual(try PlatformColor(XCTUnwrap(window.colors[name])).rgb, try PlatformColor(XCTUnwrap(page.colors[name])).rgb, "\(palette.name) \(name)")
            }
        }
    }

    func testDistancesAndLinksAreKnown() {
        XCTAssertFalse(text("app.formatDistance", 1500).isEmpty)
        XCTAssertEqual(libraries.callPure("app.urlDetect", ["https://telegram.org/faq"]), "https://telegram.org/faq")
        XCTAssertEqual(libraries.callPure("app.urlDetect", ["see telegram.org"]), .null)
    }

    func testAWindowGetsTheThemeItAsksFor() {
        StartTheme.install { .standart }
        let app = LoomUIEnvironment { [libraries] in
            var context = LoomUIContext(theme: .light, localize: { $0 + "!" })
            context.libraries = libraries
            return context
        }
        XCTAssertFalse(theme.colors.isDark)
        XCTAssertTrue(StartTheme.environment(for: theme, app: app) === app)

        let dark = StartTheme.environment(for: darkAppearance, app: app).context

        XCTAssertTrue(dark.theme.isDark)
        XCTAssertEqual(dark.theme.colors["background"]?.components, darkAppearance.colors.listBackground.cgColor.components)
        XCTAssertFalse(app.context.theme.isDark)
        XCTAssertEqual(dark.localize("Cancel"), "Cancel!")
        XCTAssertTrue(dark.libraries === libraries)
    }

    func testTheFormForTheNameOfThisDeviceKnowsIt() throws {
        StartTheme.install { .standart }
        let environment = LoomUIEnvironment { [libraries] in
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            return context
        }
        let form = try XCTUnwrap(LoomScreens.controller("sessions.renamedevice", environment: environment, account: self) as? LoomScreenModal).screen
        _ = form.view
        XCTAssertFalse(Platform.current.application.deviceModelName.isEmpty)
        XCTAssertEqual(form.loomView?.runtime.value(of: "systemName")?.asString, Platform.current.application.deviceModelName)
    }

    func testAQuickReactionCanBeChosen() {
        AppLibrary.install(libraries, walletBalance: { _ in .single(nil) })
        XCTAssertFalse(libraries.unimplemented.contains("app.pickQuickReaction"))
    }
}
