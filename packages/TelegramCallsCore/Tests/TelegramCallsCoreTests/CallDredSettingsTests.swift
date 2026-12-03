import XCTest
@testable import TelegramCallsCore

final class CallDredSettingsTests: XCTestCase {
    func testServerValue() {
        XCTAssertNil(CallDredSettings.serverValue(customParameters: nil))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: "{}"))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: "not json"))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: "[true]"))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: #"{"audio_dred":1}"#))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: #"{"audio_dred":0}"#))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: #"{"audio_dred":"false"}"#))
        XCTAssertEqual(CallDredSettings.serverValue(customParameters: #"{"audio_dred":true}"#), true)
        XCTAssertEqual(CallDredSettings.serverValue(customParameters: #"{"audio_dred":false,"other":1}"#), false)
    }

    func testRequestedIsOnByDefault() {
        XCTAssertTrue(CallDredSettings.requested(customParameters: nil))
        XCTAssertTrue(CallDredSettings.requested(customParameters: "{}"))
        XCTAssertTrue(CallDredSettings.requested(customParameters: "not json"))
        XCTAssertTrue(CallDredSettings.requested(customParameters: #"{"audio_dred":0}"#))
        XCTAssertTrue(CallDredSettings.requested(customParameters: #"{"audio_dred":true}"#))
        XCTAssertFalse(CallDredSettings.requested(customParameters: #"{"audio_dred":false}"#))
    }

    func testWeightsOnlyWhenTheBridgeHasDredAndTheCallAsksForIt() {
        for parameters in [nil, "{}", #"{"audio_dred":true}"#] {
            XCTAssertTrue(CallDredSettings.usesWeights(customParameters: parameters, bridgeSupportsDred: true))
            XCTAssertFalse(CallDredSettings.usesWeights(customParameters: parameters, bridgeSupportsDred: false))
        }
        XCTAssertFalse(CallDredSettings.usesWeights(customParameters: #"{"audio_dred":false}"#, bridgeSupportsDred: true))
        XCTAssertFalse(CallDredSettings.usesWeights(customParameters: #"{"audio_dred":false}"#, bridgeSupportsDred: false))
    }

    func testA11CallStartsWithWeightsInMemoryOnlyAndNeverWaits() {
        let weights = Data([1, 2, 3])
        XCTAssertEqual(CallDredSettings.callStart(customParameters: nil, bridgeSupportsDred: true, inMemoryWeights: weights), CallDredSettings.CallStart(weights: weights, prefetches: false))
        XCTAssertEqual(CallDredSettings.callStart(customParameters: nil, bridgeSupportsDred: true, inMemoryWeights: nil), CallDredSettings.CallStart(weights: nil, prefetches: true))
        XCTAssertEqual(CallDredSettings.callStart(customParameters: #"{"audio_dred":false}"#, bridgeSupportsDred: true, inMemoryWeights: weights), CallDredSettings.CallStart(weights: nil, prefetches: false))
        XCTAssertEqual(CallDredSettings.callStart(customParameters: #"{"audio_dred":false}"#, bridgeSupportsDred: true, inMemoryWeights: nil), CallDredSettings.CallStart(weights: nil, prefetches: false))
        XCTAssertEqual(CallDredSettings.callStart(customParameters: nil, bridgeSupportsDred: false, inMemoryWeights: weights), CallDredSettings.CallStart(weights: nil, prefetches: false))
        XCTAssertEqual(CallDredSettings.callStart(customParameters: nil, bridgeSupportsDred: false, inMemoryWeights: nil), CallDredSettings.CallStart(weights: nil, prefetches: false))
    }

    func testLogLine() {
        XCTAssertEqual(CallDredSettings.logLine(customParameters: nil, bridgeSupportsDred: true, weightsSize: 1998208), "Opus DRED (1:1): server audio_dred absent, weights 1998208 bytes")
        XCTAssertEqual(CallDredSettings.logLine(customParameters: #"{"audio_dred":false}"#, bridgeSupportsDred: true, weightsSize: nil), "Opus DRED (1:1): server audio_dred false, weights none")
        XCTAssertEqual(CallDredSettings.logLine(customParameters: nil, bridgeSupportsDred: false, weightsSize: nil), "Opus DRED (1:1): server audio_dred absent, weights none, not in this build")
    }
}
