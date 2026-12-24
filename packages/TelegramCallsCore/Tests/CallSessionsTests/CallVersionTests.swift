import XCTest
import CallEngine
import CallRules
import Postbox
import TelegramCore
@testable import CallSessions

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
    private func reflector(_ id: Int64, ip: String, ipv6: String = "") -> CallSessionConnection {
        .reflector(.init(id: id, ip: ip, ipv6: ipv6, isTcp: true, port: 443, peerTag: Data([0, 15, 255])))
    }

    func testReflectorsAreNumberedByIdAndKeepTheAddressOrder() {
        let servers = callServers([reflector(9, ip: "192.0.2.8", ipv6: "2001:db8::1"), reflector(-4, ip: "192.0.2.9"), reflector(9, ip: "192.0.2.8", ipv6: "2001:db8::1")])
        XCTAssertEqual(servers, [
            .turn(host: "192.0.2.8", port: 443, login: "reflector", password: "000fff", reflector: 3),
            .turn(host: "2001:db8::1", port: 443, login: "reflector", password: "000fff", reflector: 3),
            .turn(host: "192.0.2.9", port: 443, login: "reflector", password: "000fff", reflector: 1),
        ])
    }

    func testWebRTCReflectorsSkipEmptyAddressesAndOfferWhatTheyHave() {
        func servers(stun: Bool, turn: Bool) -> [CallInstance.Server] {
            callServers([.webRtcReflector(.init(id: 9, hasStun: stun, hasTurn: turn, ip: "", ipv6: "2001:db8::2", port: 3478, username: "user", password: "password"))])
        }
        let stun = CallInstance.Server.stun(host: "2001:db8::2", port: 3478)
        let turn = CallInstance.Server.turn(host: "2001:db8::2", port: 3478, login: "user", password: "password")
        XCTAssertEqual(servers(stun: true, turn: false), [stun])
        XCTAssertEqual(servers(stun: false, turn: true), [turn])
        XCTAssertEqual(servers(stun: true, turn: true), [stun, turn])
        XCTAssertEqual(servers(stun: false, turn: false), [])
    }

    func testEngineEventsChangeOnlyTheirPartOfTheState() {
        var state = OngoingCallContextState(hasVideo: true)
        let first = state
        for event in [CallInstance.Event.connecting, .signalBars(2), .audioLevel(0.5), .signaling(Data([1])), .remoteMedia(isAudioActive: true, video: .inactive)] {
            state.apply(event)
            XCTAssertEqual(state, first)
        }
        for event in [CallInstance.Event.connected, .remoteMedia(isAudioActive: false, video: .paused), .remoteBattery(isLow: true), .remoteAspect(1.5)] { state.apply(event) }
        XCTAssertEqual(state, OngoingCallContextState(state: .connected, videoState: .active, remoteVideoState: .paused, remoteAudioState: .muted, remoteBatteryLevel: .low, remoteAspectRatio: 1.5))
        state.apply(.failed)
        XCTAssertEqual(state.state, .failed)
    }
}
