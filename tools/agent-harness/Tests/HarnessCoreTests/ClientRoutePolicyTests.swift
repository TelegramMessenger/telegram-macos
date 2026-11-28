import XCTest
@testable import HarnessCore

final class ClientRoutePolicyTests: XCTestCase {
    func testOnlyStatusIsPublic() {
        XCTAssertTrue(ClientRoutePolicy.isPublic(method: "GET", path: "/v1/status"))
        for (method, path) in [("POST", "/v1/telegram/read_messages"), ("GET", "/v1/actions/next"), ("POST", "/v1/actions/result"), ("POST", "/v1/credentials"), ("POST", "/v1/pair"), ("POST", "/v1/lockdown"), ("POST", "/v1/message"), ("GET", "/v1/secrets"), ("POST", "/v1/status")] {
            XCTAssertFalse(ClientRoutePolicy.isPublic(method: method, path: path), "\(method) \(path)")
        }
    }

    func testSensitiveRoutesNeedATrustedPeerWhenTeleharnessIsTeamSigned() {
        XCTAssertFalse(ClientRoutePolicy.allows(method: "POST", path: "/v1/telegram/read_messages", peerTrusted: false, selfSigned: true, override: false))
        XCTAssertFalse(ClientRoutePolicy.allows(method: "POST", path: "/v1/lockdown", peerTrusted: false, selfSigned: true, override: false))
        XCTAssertTrue(ClientRoutePolicy.allows(method: "POST", path: "/v1/lockdown", peerTrusted: true, selfSigned: true, override: false))
        XCTAssertTrue(ClientRoutePolicy.allows(method: "GET", path: "/v1/status", peerTrusted: false, selfSigned: true, override: false))
    }

    func testDevelopmentBuildsAndTheOverrideTrustLocalPeers() {
        XCTAssertTrue(ClientRoutePolicy.allows(method: "POST", path: "/v1/telegram/read_messages", peerTrusted: false, selfSigned: false, override: false))
        XCTAssertTrue(ClientRoutePolicy.allows(method: "POST", path: "/v1/telegram/read_messages", peerTrusted: false, selfSigned: true, override: true))
    }

    func testRefusalsAreLoggedOncePerMinutePerProcess() {
        let pid = Int32.random(in: 900_000...999_999)
        let now = Date()
        XCTAssertTrue(ClientPeer.shouldLogRefusal(pid: pid, now: now))
        XCTAssertFalse(ClientPeer.shouldLogRefusal(pid: pid, now: now.addingTimeInterval(10)))
        XCTAssertTrue(ClientPeer.shouldLogRefusal(pid: pid, now: now.addingTimeInterval(61)))
    }

    func testRequirementPinsTelegramAndTeleharnessToTheTeam() {
        for text in [ClientPeer.requirement, ClientPeer.identity, ClientPeer.developerIDRequirement, ClientPeer.buildFloor] {
            var compiled: SecRequirement?
            XCTAssertEqual(SecRequirementCreateWithString(text as CFString, [], &compiled), errSecSuccess, text)
        }
        for text in [ClientPeer.requirement, ClientPeer.identity] {
            XCTAssertTrue(text.contains("ru.keepcoder.Telegram"))
            XCTAssertTrue(text.contains("org.telegram.agent-harness"))
            XCTAssertTrue(text.contains("6N38VWS5BX"))
        }
        XCTAssertTrue(ClientPeer.requirement.contains(ClientPeer.buildFloor))
        XCTAssertFalse(ClientPeer.identity.contains("CFBundleVersion"))
    }

    func testAPeerIsRefusedForTheFirstRuleItBreaks() {
        let hardened = ClientPeerSigning(flags: SecCodeSignatureFlags.runtime.rawValue, debuggable: false)
        let plain = ClientPeerSigning(flags: 0, debuggable: false)
        XCTAssertEqual(ClientPeer.verdict(signed: false, current: false, released: false, signing: nil), .stranger)
        XCTAssertEqual(ClientPeer.verdict(signed: false, current: true, released: true, signing: hardened), .stranger)
        XCTAssertEqual(ClientPeer.verdict(signed: true, current: false, released: true, signing: hardened), .outdated)
        XCTAssertEqual(ClientPeer.verdict(signed: true, current: true, released: true, signing: hardened), .trusted)
        XCTAssertEqual(ClientPeer.verdict(signed: true, current: true, released: true, signing: plain), .unhardened)
        XCTAssertEqual(ClientPeer.verdict(signed: true, current: true, released: true, signing: ClientPeerSigning(flags: SecCodeSignatureFlags.runtime.rawValue, debuggable: true)), .unhardened)
        XCTAssertEqual(ClientPeer.verdict(signed: true, current: true, released: true, signing: nil), .unhardened)
        XCTAssertEqual(ClientPeer.verdict(signed: true, current: true, released: false, signing: nil), .trusted)
        XCTAssertNil(ClientPeerVerdict.trusted.refusal)
        for verdict in [ClientPeerVerdict.stranger, .outdated, .unhardened] {
            XCTAssertNotNil(verdict.refusal)
        }
        XCTAssertTrue(ClientPeerVerdict.outdated.refusal?.contains(ClientPeer.minimumTelegramBuild) == true)
    }

    func testTheBuildFloorComparesBuildNumbersAsNumbers() throws {
        let expected: [(String, Bool)] = [("283390", true), ("283390.4108", true), ("283479.4120", true), ("2833900", true), ("283389", false), ("283389.9999", false), ("28339", false), ("1", false)]
        for (build, passes) in expected {
            let bundle = try signedBundle(build: build, options: [])
            var compiled: SecRequirement?
            XCTAssertEqual(SecRequirementCreateWithString(ClientPeer.buildFloor as CFString, [], &compiled), errSecSuccess)
            XCTAssertEqual(SecStaticCodeCheckValidity(bundle, [], try XCTUnwrap(compiled)) == errSecSuccess, passes, build)
        }
    }

    func testHardeningIsReadFromTheSignature() throws {
        let plain = try XCTUnwrap(ClientPeer.signing(try signedBundle(build: "1", options: [])))
        XCTAssertFalse(plain.isHardened)
        XCTAssertFalse(plain.debuggable)
        let hardened = try XCTUnwrap(ClientPeer.signing(try signedBundle(build: "1", options: ["-o", "runtime"])))
        XCTAssertTrue(hardened.isHardened)
        let debuggable = try XCTUnwrap(ClientPeer.signing(try signedBundle(build: "1", options: ["-o", "runtime"], entitlements: [ClientPeer.debuggableEntitlement: true])))
        XCTAssertTrue(debuggable.debuggable)
        XCTAssertFalse(debuggable.isHardened)
        let sandboxed = try XCTUnwrap(ClientPeer.signing(try signedBundle(build: "1", options: ["-o", "runtime"], entitlements: [ClientPeer.debuggableEntitlement: false])))
        XCTAssertTrue(sandboxed.isHardened)
    }

    private func signedBundle(build: String, options: [String], entitlements: [String: Any]? = nil) throws -> SecStaticCode {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("peer-\(UUID().uuidString)")
        let bundle = root.appendingPathComponent("Peer.app")
        let contents = bundle.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: contents.appendingPathComponent("MacOS/peer"))
        let info: [String: Any] = ["CFBundleExecutable": "peer", "CFBundleIdentifier": "org.telegram.agent-harness.tests.peer", "CFBundleVersion": build]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        var arguments = ["-f", "-s", "-"] + options
        if let entitlements {
            let file = root.appendingPathComponent("peer.entitlements")
            try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0).write(to: file)
            arguments += ["--entitlements", file.path]
        }
        let codesign = Process()
        codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesign.arguments = arguments + [bundle.path]
        codesign.standardOutput = FileHandle.nullDevice
        codesign.standardError = FileHandle.nullDevice
        try codesign.run()
        codesign.waitUntilExit()
        guard codesign.terminationStatus == 0 else {
            throw XCTSkip("codesign can't sign a scratch bundle here")
        }
        var code: SecStaticCode?
        XCTAssertEqual(SecStaticCodeCreateWithPath(bundle as CFURL, [], &code), errSecSuccess)
        return try XCTUnwrap(code)
    }
}
