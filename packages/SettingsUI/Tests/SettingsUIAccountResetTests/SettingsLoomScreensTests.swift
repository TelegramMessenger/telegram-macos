import XCTest
import InputDataUI
import LoomCore
import LoomTelegram
import LoomAppKit; import FoundationUtils; import Colors
@testable import SettingsUI

final class SettingsLoomScreensTests: XCTestCase {
    func testSoundPickerWaitsForTheActualToneBeforeCheckingARow() throws {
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
