import XCTest
import Postbox
import TelegramCore
@testable import TelegramCallsCore

final class CallVersionTests: XCTestCase {
    private let knownVersions: Set<String> = ["7.0.0", "8.0.0", "9.0.0", "10.0.0", "11.0.0", "12.0.0", "13.0.0", "14.0.0"]

    func testRegisteredVersionsAreKnown() {
        let versions = Set(OngoingCallContext.versions(includeExperimental: true, includeReference: true).map { $0.version })
        XCTAssertEqual(versions, knownVersions, "tgcalls changed its versions: check whether new implementations honor mediaDevicesConfig and update referenceImplementationVersions")
    }

    func testReferenceVersionsAreRegistered() {
        let versions = Set(OngoingCallContext.versions(includeExperimental: true, includeReference: true).map { $0.version })
        XCTAssertTrue(OngoingCallContext.referenceImplementationVersions.isSubset(of: versions))
    }

    func testOnlyReferenceVersionsIgnoreInitialDevices() {
        XCTAssertTrue(OngoingCallContext.ignoresInitialAudioDevices(version: "10.0.0"))
        XCTAssertTrue(OngoingCallContext.ignoresInitialAudioDevices(version: "11.0.0"))
        XCTAssertTrue(OngoingCallContext.ignoresInitialAudioDevices(version: "14.0.0"))
        for version in knownVersions.subtracting(["10.0.0", "11.0.0", "14.0.0"]) {
            XCTAssertFalse(OngoingCallContext.ignoresInitialAudioDevices(version: version), version)
        }
        XCTAssertFalse(OngoingCallContext.ignoresInitialAudioDevices(version: ""))
        XCTAssertFalse(OngoingCallContext.ignoresInitialAudioDevices(version: "unknown"))
    }

    func testEveryVersionSupportsVideo() {
        for entry in OngoingCallContext.versions(includeExperimental: true, includeReference: true) {
            XCTAssertTrue(entry.supportsVideo, entry.version)
        }
    }
}

final class CallConnectionTests: XCTestCase {
    func testReflectorRequiresAMappingAndPreservesAddressOrder() {
        let connection = CallSessionConnection.reflector(.init(id: 9, ip: "192.0.2.8", ipv6: "2001:db8::1", isTcp: true, port: 443, peerTag: Data([0, 15, 255])))
        XCTAssertTrue(callConnectionDescriptionsWebrtc(connection, idMapping: [:]).isEmpty)
        let values = callConnectionDescriptionsWebrtc(connection, idMapping: [9: 3])
        XCTAssertEqual(values.map(\.ip), ["192.0.2.8", "2001:db8::1"])
        for value in values {
            XCTAssertEqual(value.reflectorId, 3)
            XCTAssertEqual(value.port, 443)
            XCTAssertEqual(value.username, "reflector")
            XCTAssertEqual(value.password, "000fff")
            XCTAssertFalse(value.hasStun)
            XCTAssertTrue(value.hasTurn)
            XCTAssertFalse(value.hasTcp)
        }
    }

    func testWebRTCReflectorSkipsEmptyAddresses() {
        let connection = CallSessionConnection.webRtcReflector(.init(id: 9, hasStun: true, hasTurn: false, ip: "", ipv6: "2001:db8::2", port: 3478, username: "user", password: "password"))
        let values = callConnectionDescriptionsWebrtc(connection, idMapping: [9: 3])
        XCTAssertEqual(values.map(\.ip), ["2001:db8::2"])
        XCTAssertEqual(values.first?.reflectorId, 0)
        XCTAssertEqual(values.first?.port, 3478)
        XCTAssertEqual(values.first?.username, "user")
        XCTAssertEqual(values.first?.password, "password")
        XCTAssertEqual(values.first?.hasStun, true)
        XCTAssertEqual(values.first?.hasTurn, false)
        XCTAssertEqual(values.first?.hasTcp, false)
    }

    func testVoIPDerivedStateDecodesExistingDataAndEncodesTheSameKey() throws {
        let json = Data(#"{"data":"AA//"}"#.utf8)
        let state = try JSONDecoder().decode(VoipDerivedState.self, from: json)
        XCTAssertEqual(state.data, Data([0, 15, 255]))
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: String]
        XCTAssertEqual(encoded, ["data": "AA//"])
        let stored = try XCTUnwrap(Data(base64Encoded: "AV8FyhKY3g0AAAAEZGF0YQoDAAAAAA//"))
        XCTAssertEqual(PreferencesEntry(data: stored).get(VoipDerivedState.self), state)
        XCTAssertEqual(PreferencesEntry(state)?.data, stored)
        XCTAssertThrowsError(try JSONDecoder().decode(VoipDerivedState.self, from: Data("{}".utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(VoipDerivedState.self, from: Data(#"{"data":42}"#.utf8)))
    }
}

final class CallLogsCleanupTests: XCTestCase {
    private func file(_ name: String, _ age: TimeInterval) -> (URL, Date) {
        return (URL(fileURLWithPath: "/tmp/calls/\(name)"), Date(timeIntervalSince1970: 1_000_000 - age))
    }

    func testNothingRemovedAtOrBelowLimit() {
        XCTAssertEqual(callLogsToRemove([], limit: 20), [])
        let files = (0 ..< 20).map { file("\($0)", TimeInterval($0)) }
        XCTAssertEqual(callLogsToRemove(files, limit: 20), [])
    }

    func testRemovesOldestAboveLimit() {
        let files = [file("new", 1), file("oldest", 100), file("mid", 50), file("older", 70)]
        XCTAssertEqual(callLogsToRemove(files, limit: 2).map { $0.lastPathComponent }, ["oldest", "older"])
    }

    func testRemovesEverythingAboveLimitAtOnce() {
        let files = (0 ..< 45).map { file("\($0)", TimeInterval($0)) }
        let removed = callLogsToRemove(files, limit: 20)
        XCTAssertEqual(removed.count, 25)
        XCTAssertEqual(Set(removed.map { $0.lastPathComponent }), Set((20 ..< 45).map { "\($0)" }))
    }

    func testZeroLimitRemovesAll() {
        let files = [file("a", 1), file("b", 2)]
        XCTAssertEqual(Set(callLogsToRemove(files, limit: 0).map { $0.lastPathComponent }), ["a", "b"])
    }
}
