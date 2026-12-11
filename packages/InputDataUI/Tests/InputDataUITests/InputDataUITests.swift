import XCTest
import Cocoa
import LoomCore
import LoomTelegram
import TGUIKit
@testable import InputDataUI

final class InputDataUITests: XCTestCase {
    private func installHooks(detect: @escaping (String) -> String? = { _ in nil },
                              submit: @escaping (NSEvent) -> Bool = { _ in false }) {
        InputDataUIHooks.install(InputDataUIHooks(
            checkSendingAbility: submit,
            mainWindow: { fatalError("Unexpected window access") },
            detectExternalURL: detect
        ))
    }

    func testSelectorValuesCompareByValue() {
        XCTAssertEqual(ValuesSelectorValue(localized: "One", value: 1), ValuesSelectorValue(localized: "Uno", value: 1))
    }

    func testSubmissionPreferenceIsEvaluatedForEachEvent() throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        var enabled = false
        var calls = 0
        installHooks(submit: { received in
            XCTAssertTrue(received === event)
            calls += 1
            return enabled
        })
        XCTAssertFalse(InputDataUIHooks.shared.checkSendingAbility(event))
        enabled = true
        XCTAssertTrue(InputDataUIHooks.shared.checkSendingAbility(event))
        XCTAssertEqual(calls, 2)
    }

    func testURLNormalizationPreservesPathAndQueryCase() {
        XCTAssertEqual(caseNormalizedURL("  HTTPS://EXAMPLE.COM/SomePath?Key=Value  "), "https://example.com/SomePath?Key=Value")
        XCTAssertEqual(caseNormalizedURL("EXAMPLE.COM/SomePath"), "example.com/SomePath")
    }

    func testURLDetectionPassesEachCandidateToTheAppHook() {
        var candidates: [String] = []
        installHooks(detect: { candidate in
            candidates.append(candidate)
            return candidate == "https://example.com/Path" ? candidate : nil
        })
        let libraries = LoomTelegramLibraries.registry()
        InputURLFormatterLoomLibrary.install(libraries)
        XCTAssertEqual(libraries.callPure("inputURL.detect", ["HTTPS://EXAMPLE.COM/Path"]), .null)
        XCTAssertEqual(candidates, ["HTTPS://EXAMPLE.COM/Path"])
        XCTAssertEqual(libraries.callPure("inputURL.detect", ["https://example.com/Path"]), .string("https://example.com/Path"))
        XCTAssertEqual(candidates, ["HTTPS://EXAMPLE.COM/Path", "https://example.com/Path"])
    }
}
