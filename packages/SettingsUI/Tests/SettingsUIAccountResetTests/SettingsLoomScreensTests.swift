import XCTest
import InputDataUI
import LoomCore
import LoomTelegram
import LoomAppKit; import FoundationUtils; import Colors
@testable import SettingsUI

final class SettingsLoomScreensTests: XCTestCase {
    private let screenIds = [
        "settings.privacy",
        "settings.blocked",
        "settings.developer",
        "settings.general",
        "settings.appearance",
        "settings.accent_color",
        "hiddenchats.phrase",
        "settings.shortcuts",
        "settings.language",
        "settings.litemode",
        "settings.lockdown",
        "settings.logout",
        "settings.notifications",
        "settings.notificationsound",
        "settings.personalchannel",
        "settings.reactionnotifications",
        "settings.username",
        "settings.archive",
        "settings.privacy.selective",
        "settings.privacy.exceptions",
        "settings.privacy.messages",
        "settings.privacy.messages.price",
        "settings.newtheme",
        "settings.language.suggestion",
        "settings.themepreview",
        "settings.cancelreset",
        "settings.languagepreview",
        "settings.twostep",
        "settings.twostep.entry",
        "settings.twostep.reset",
        "settings.notificationcategory",
        "settings.notificationexception",
        "settings.chatautodelete",
        "settings.editAccountInfo",
        "settings.autonight",
        "settings.about",
        "settings.appupdate",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testSoundPickerWaitsForTheActualToneBeforeCheckingARow() throws {
        SettingsLoomScreens.register()
        let id = "settings.notificationsound"
        let entry = try XCTUnwrap(LoomScreenRegistry.entry(id))
        guard case let .bundled(_, bundle) = entry.source else { return XCTFail() }
        let url = try XCTUnwrap(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: Data(contentsOf: url))
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        var push: ((Value) -> Void)?
        libraries.implementSource("notifications.sounds") { _, _, update in
            update(["ready": true, "tone": .null, "cloud": .null, "maxSavedCount": 0])
            push = update
            return {}
        }
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        func checkedRows() -> [String] {
            _ = runtime.flush()
            var rows: [String] = []
            runtime.root.forEachDescendant { row in
                guard !row.style.id.isEmpty else { return }
                row.forEachDescendant { image in
                    if image.style.image == "check" && !image.style.hidden { rows.append(row.style.id) }
                }
            }
            return rows
        }
        XCTAssertEqual(checkedRows(), [])
        let count = runtime.root.subtreeCount
        push?(["ready": true, "tone": "modern.3", "cloud": .null, "maxSavedCount": 10])
        XCTAssertEqual(checkedRows(), ["modern.3"])
        XCTAssertEqual(runtime.root.subtreeCount, count)
        push?(["ready": true, "tone": "default", "cloud": [], "maxSavedCount": 10])
        XCTAssertEqual(checkedRows(), ["default"])
    }

    func testRegisterPopulatesAllSettingsScreensWithBundledDocuments() throws {
        SettingsLoomScreens.register()
        for id in screenIds { _ = try bundledSettingsEntry(id) }
    }

    func testTwoStepResetsOnlyBeforePushingANewRoot() {
        UITestBootstrap.install()
        let navigation = LoomNavigationHost(LoomScreenHost(), nil)
        var events: [String] = []
        navigation.pushInterceptor = { _ in events.append("push"); return true }
        let present = settingsTwoStepPresenter(resetRoot: { _ in events.append("reset") }) { navigation }
        present(LoomScreenHost(), false, true)
        present(LoomScreenHost(), true, true)
        XCTAssertEqual(events, ["push", "reset", "push"])
    }
}

func bundledSettingsEntry(_ id: String) throws -> LoomScreenEntry {
    let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
    XCTAssertEqual(entry.id, id)
    XCTAssertEqual(entry.access, .app)
    XCTAssertNotNil(entry.source.bundledSource, id)
    guard case let .bundled(bundledId, bundle) = entry.source else {
        XCTFail("\(id) must be bundled")
        return entry
    }
    XCTAssertEqual(bundledId, id)
    XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
    return entry
}
