#if os(Linux)
@testable import ContentDigest
import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxPasskeysTests: XCTestCase {
    private final class Window: PlatformWindow, PortalParentWindow {
        let portalIdentifier = "x11:2a00"
        var onClose: (() -> Void)?
        let isKeyWindow = true
        let canBecomeKey = true
        let windowNumber = 7
        let backingScaleFactor: CGFloat = 1
        let visibleScreenFrame: CGRect? = nil
        let contentHost: PlatformHost? = nil
        let pointerLocation: CGPoint = .zero
        let frame: CGRect = .zero
        let isExposed = true
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { true }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }

        func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation {
            onClose = handler
            return PlatformBlockObservation { [weak self] in self?.onClose = nil }
        }
    }

    private let lock = NSLock()
    private let dialog = ScriptedDialog()
    private let window = Window()
    private var keys: [String: SimulatedSecurityKey] = [:]
    private var denied: Set<String> = []
    private var connections = 0
    private var notices: [LinuxPasskeyText?] = []
    private var requests: [PlatformPasskeyClientData] = []
    private var relyingParties: Set<String> = ["telegram.org"]
    private var onNotice: ((LinuxPasskeyText?) -> Void)?
    private var limits = SecurityKeyCeremony.Limits(step: 10, total: 20, silence: 3, rescan: 0.05)

    private lazy var passkeys = LinuxPasskeys(relyingParties: relyingParties, devices: SecurityKeyDevices(names: { [unowned self] in
        lock.withLock { keys.filter(\.value.isAttached).keys.sorted() }
    }, connect: { [unowned self] name in
        try lock.withLock {
            connections += 1
            guard !denied.contains(name) else { throw SecurityKeyFailure.noAccess }
            guard let key = keys[name] else { throw SecurityKeyFailure.removed }
            return key.connectBySocket()
        }
    }), dialog: dialog, limits: limits, text: { $0.english(for: $1) }, show: { [unowned self] notice, request in
        lock.withLock {
            notices.append(notice)
            requests.append(request)
        }
        onNotice?(notice)
    }, parentWindow: { ($0 as? PortalParentWindow)?.portalIdentifier }, deliver: { $0() })

    private func signIn(_ relyingParty: String = "telegram.org") -> PlatformPasskeyAssertion? {
        let done = expectation(description: "assertion")
        var result: PlatformPasskeyAssertion?
        passkeys.assert(relyingParty: relyingParty, challenge: Data([1, 2, 250, 255]), anchor: nil) {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return result
    }

    private func register(_ name: String = "Ann", userID: String = "2:777", relyingParty: String = "telegram.org", then action: ((PlatformObservation) -> Void)? = nil) -> Result<PlatformPasskeyRegistration, PlatformPasskeyError>? {
        let done = expectation(description: "registration")
        var result: Result<PlatformPasskeyRegistration, PlatformPasskeyError>?
        let request = PlatformPasskeyRegistrationRequest(relyingParty: relyingParty, challenge: Data([9, 8]), userName: name, userID: Data(userID.utf8))
        let observation = passkeys.register(request, anchor: window) {
            result = $0
            done.fulfill()
        }
        action?(observation)
        withExtendedLifetime(observation) { wait(for: [done], timeout: 20) }
        return result
    }

    private func passkey(_ name: String = "Ann", userID: String = "2:777", relyingParty: String = "telegram.org", needsVerification: Bool = false) -> SimulatedSecurityKey.Passkey {
        SimulatedSecurityKey.Passkey(relyingParty: relyingParty, user: ["id": .bytes([UInt8](userID.utf8)), "name": .text(name)], id: SimulatedSecurityKey.random(48),
                                     scalar: SimulatedSecurityKey.scalar(), needsVerification: needsVerification)
    }

    private func key(pin: String? = nil, _ passkeys: [SimulatedSecurityKey.Passkey]? = nil) -> SimulatedSecurityKey {
        let key = SimulatedSecurityKey()
        key.pin = pin
        key.passkeys = passkeys ?? [passkey()]
        return key
    }

    private func head(_ byte: UInt8) -> [UInt8] { [UInt8](repeating: byte, count: 32) }

    private func checkCancels(_ key: SimulatedSecurityKey, _ count: Int, line: UInt = #line) {
        let end = PlatformClock.now + 5
        while key.cancels < count, PlatformClock.now < end { Thread.sleep(forTimeInterval: 0.002) }
        XCTAssertEqual(key.cancels, count, line: line)
    }

    private func check(_ assertion: PlatformPasskeyAssertion?, _ passkey: SimulatedSecurityKey.Passkey, isVerified: Bool, line: UInt = #line) throws {
        let assertion = try XCTUnwrap(assertion, line: line)
        XCTAssertEqual([UInt8](assertion.credentialID), passkey.id, line: line)
        XCTAssertEqual([UInt8](assertion.userID), passkey.user["id"]?.data, line: line)
        XCTAssertEqual(String(decoding: assertion.clientDataJSON, as: UTF8.self), #"{"type":"webauthn.get","challenge":"AQL6_w","origin":"https://telegram.org","crossOrigin":false}"#, line: line)
        XCTAssertEqual([UInt8](assertion.authenticatorData.prefix(33)), SHA256Digest.hash([UInt8]("telegram.org".utf8)) + [isVerified ? 5 : 1], line: line)
        let signed = [UInt8](assertion.authenticatorData) + SHA256Digest.hash([UInt8](assertion.clientDataJSON))
        XCTAssertEqual([UInt8](assertion.signature), SimulatedSecurityKey.sign(signed, passkey.scalar), line: line)
        XCTAssertEqual(requests.last?.json, assertion.clientDataJSON, line: line)
    }

    func testRegistersAndSignsInWithEveryPINProtocol() throws {
        for (protocols, givesPermissions) in [([1], true), ([1], false), ([2, 1], true), ([2], false)] as [([UInt64], Bool)] {
            let key = self.key(pin: "1234", [])
            key.pinProtocols = protocols
            key.options["pinUvAuthToken"] = givesPermissions ? true : nil
            keys = ["hidraw3": key]
            notices = []
            dialog.steps = [.type("1234"), .type("1234")]
            let registration = try XCTUnwrap(register()).get()
            let created = try XCTUnwrap(key.passkeys.first)
            XCTAssertEqual([UInt8](registration.credentialID), created.id)
            XCTAssertEqual(String(decoding: registration.clientDataJSON, as: UTF8.self), #"{"type":"webauthn.create","challenge":"CQg","origin":"https://telegram.org","crossOrigin":false}"#)
            XCTAssertEqual(created.user, ["id": .bytes([UInt8]("2:777".utf8)), "name": "Ann", "displayName": "Ann"])
            XCTAssertTrue(created.needsVerification)
            try check(signIn(), created, isVerified: true)
            XCTAssertEqual(notices, [.touchKey, nil, .touchKey, nil])
            let tokens = key.requests.filter { $0.command == 6 && $0.parameters[2] == (givesPermissions ? 9 : 5) }
            XCTAssertEqual(tokens.map { $0.parameters[9] }, givesPermissions ? [1, 2] : [nil, nil])
            XCTAssertEqual(tokens.map { $0.parameters[10] }, givesPermissions ? ["telegram.org", "telegram.org"] : [nil, nil])
        }
        XCTAssertEqual(dialog.questions[0].command, "GETPIN")
        XCTAssertEqual(dialog.questions[0].settings, [
            "OPTION": "parent-wid=10752", "SETTITLE": "Passkey", "SETDESC": "Enter the PIN of your security key to create a passkey for telegram.org.", "SETPROMPT": "PIN:",
        ])
        XCTAssertEqual(dialog.questions[1].settings["SETDESC"], "Enter the PIN of your security key to log in to telegram.org.")
    }

    func testAsksOnlyForTheDomainsOfTheApp() throws {
        let names = [
            "", ".", "org", "telegram", "elegram.org", "telegram.or", "telegram.orgg", "telegram.org.", ".telegram.org", "web.telegram.org", "eviltelegram.org", "telegram.org.example", "example.org",
            "Telegram.org", "TELEGRAM.ORG", " telegram.org", "telegram.org ", "telegram.org\n", "telegram.org\0", "telegram.org\0.example", "\0telegram.org", "https://telegram.org", "telegram.org:443", "telegram.org/",
            "telegram%2eorg", "telegr\u{430}m.org", "xn--telegrm-7fg.org", "\u{ff54}elegram.org", "telegram\u{3002}org", "telegram\u{ff0e}org", "telegram\u{200b}.org", "tele\u{ad}gram.org", "telegram.org\u{301}", "\u{202e}gro.margelet",
        ]
        let key = self.key(names.map { passkey(relyingParty: $0) } + [passkey()])
        key.capacity = 100
        keys = ["hidraw0": key]
        for name in names {
            XCTAssertNil(signIn(name), name)
            XCTAssertEqual(register(relyingParty: name), .failure(.failed), name)
        }
        XCTAssertEqual(connections, 0)
        XCTAssertEqual(notices, [])
        try check(signIn(), key.passkeys[names.count], isVerified: false)
        XCTAssertTrue(dialog.questions.isEmpty)
    }

    func testShowsTheDomainThatIsSigned() throws {
        relyingParties = ["telegram.org", "example.org"]
        for hasSensor in [false, true] {
            let key = self.key(pin: "1234", [passkey(relyingParty: "example.org"), passkey()])
            key.fingers = hasSensor ? [true, true] : nil
            keys = ["hidraw0": key]
            requests = []
            dialog.steps = hasSensor ? [] : [.type("1234"), .type("1234")]
            let assertion = try XCTUnwrap(signIn("example.org"))
            XCTAssertEqual([UInt8](assertion.credentialID), key.passkeys[0].id)
            XCTAssertEqual(String(decoding: assertion.clientDataJSON, as: UTF8.self), #"{"type":"webauthn.get","challenge":"AQL6_w","origin":"https://example.org","crossOrigin":false}"#)
            XCTAssertEqual(Set(requests.map(\.relyingParty)), ["example.org"])
            XCTAssertEqual(key.requests.last?.parameters[1], "example.org")
            XCTAssertEqual(key.requests.last?.parameters[2], .bytes(SHA256Digest.hash([UInt8](requests[0].json))))
            XCTAssertEqual(key.requests.compactMap { $0.parameters[10] }, ["example.org"])
            try check(signIn(), key.passkeys[1], isVerified: true)
        }
        XCTAssertEqual(dialog.questions.map { $0.settings["SETDESC"] }, ["example.org", "telegram.org"].map { "Enter the PIN of your security key to log in to \($0)." })
    }

    func testEveryQuestionNamesTheDomain() throws {
        for (ceremony, purpose) in [(.signIn, "log in to telegram.org"), (.registration, "create a passkey for telegram.org")] as [(PlatformPasskeyClientData.Ceremony, String)] {
            let request = try XCTUnwrap(PlatformPasskeyClientData(ceremony, relyingParty: "telegram.org", challenge: Data([1])))
            for text in [.insertKey, .touchKey, .touchChosenKey, .scanFinger, .wrongFinger, .enterPIN] as [LinuxPasskeyText] {
                XCTAssertTrue(text.english(for: request).hasSuffix(" to \(purpose)."), text.english(for: request))
            }
            XCTAssertEqual(LinuxPasskeyText.chooseAccount(name: "Ann").english(for: request), "Log in to telegram.org as Ann?")
            XCTAssertEqual(LinuxPasskeyText.noPasskey.english(for: request), "This security key has no passkey for telegram.org.")
        }
    }

    func testARefusedRequestLeavesTheRunningOneAlone() throws {
        let key = self.key()
        key.isTouched = false
        keys = ["hidraw0": key]
        var refused = 0
        onNotice = { [unowned self] notice in
            guard notice == .touchKey else { return }
            passkeys.assert(relyingParty: "example.org", challenge: Data([1]), anchor: nil) { refused += $0 == nil ? 1 : 0 }
            key.isTouched = true
        }
        try check(signIn(), key.passkeys[0], isVerified: false)
        XCTAssertEqual(refused, 1)
        XCTAssertEqual(notices, [.touchKey, nil])
    }

    func testPrintsNothingOfThePINAndTheToken() throws {
        let key = self.key(pin: "73915204")
        keys = ["hidraw0": key]
        dialog.steps = [.type("73915205"), .type("73915204"), .missing]
        let printed = try output {
            print("printed")
            try check(signIn(), key.passkeys[0], isVerified: true)
            XCTAssertNil(signIn())
        }
        XCTAssertTrue(printed.contains("printed"))
        let text = printed + dialog.questions.map { "\($0)" }.joined() + notices.map { "\(String(describing: $0)) \($0?.english(for: requests[0]) ?? "")" }.joined()
        for secret in ["73915205", "73915204"].map({ [UInt8]($0.utf8) }) + [key.token, Array(SHA256Digest.hash([UInt8]("73915204".utf8)).prefix(16))] {
            XCTAssertFalse(text.contains(String(decoding: secret, as: UTF8.self)))
            XCTAssertFalse(text.contains(secret.map(String.init).joined(separator: ", ")))
            XCTAssertFalse(text.lowercased().contains(SHA256Digest.hexadecimal(secret)))
        }
    }

    private func output(of work: () throws -> Void) throws -> String {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), streams = [STDOUT_FILENO, STDERR_FILENO], saved = streams.map { dup($0) }
        let target = open(file.path, O_WRONLY | O_CREAT | O_CLOEXEC, 0o600)
        fflush(nil)
        streams.forEach { dup2(target, $0) }
        defer {
            fflush(nil)
            zip(saved, streams).forEach { dup2($0, $1) }
            (saved + [target]).forEach { close($0) }
            try? FileManager.default.removeItem(at: file)
        }
        try work()
        fflush(nil)
        return String(decoding: try Data(contentsOf: file), as: UTF8.self)
    }

    func testRegistrationHoldsThePublicKeyWithoutAnAttestation() throws {
        let key = self.key([])
        keys = ["hidraw0": key]
        let registration = try XCTUnwrap(register("\u{202e}" + String(repeating: "\u{e9}", count: 200))).get()
        let created = try XCTUnwrap(key.passkeys.first), publicKey = try XCTUnwrap(P256KeyAgreement(scalar: created.scalar))
        let attestation = try XCTUnwrap(CBORValue(encoded: [UInt8](registration.attestation)))
        XCTAssertEqual(attestation["fmt"], "none")
        XCTAssertEqual(attestation["attStmt"], [:])
        let data = try XCTUnwrap(attestation["authData"]?.data)
        XCTAssertEqual(data[32], 0x41)
        XCTAssertEqual(CBORValue(encoded: Array(data.dropFirst(55 + created.id.count))), [1: 2, 3: -7, -1: 1, -2: .bytes(publicKey.x), -3: .bytes(publicKey.y)])
        XCTAssertEqual(created.user["name"], .text(String(repeating: "\u{e9}", count: 32)))
        XCTAssertFalse(created.needsVerification)
        XCTAssertTrue(dialog.questions.isEmpty)
    }

    func testAsksAgainAfterAWrongPIN() throws {
        let key = self.key(pin: "123456")
        keys = ["hidraw0": key]
        dialog.steps = [.type("654321"), .type("12"), .type(String(repeating: "1", count: 64)), .type("123456")]
        try check(signIn(), key.passkeys[0], isVerified: true)
        XCTAssertEqual(dialog.questions.map { $0.settings["SETERROR"] }, [nil, "Wrong PIN. Tries left: 7.", "The PIN has 4 to 63 characters.", "The PIN has 4 to 63 characters."])
        XCTAssertEqual(key.requests.filter { $0.command == 6 && $0.parameters[2] == 9 }.count, 2)
    }

    func testNormalizesThePIN() throws {
        let key = self.key(pin: "caf\u{e9}")
        keys = ["hidraw0": key]
        dialog.steps = [.type("cafe\u{301}")]
        try check(signIn(), key.passkeys[0], isVerified: true)
    }

    func testStopsWhenThePINIsPausedOrBlocked() {
        let key = self.key(pin: "1234")
        keys = ["hidraw0": key]
        dialog.steps = Array(repeating: .type("4321"), count: 9)
        XCTAssertNil(signIn())
        XCTAssertEqual(dialog.questions.count, 3)
        XCTAssertEqual(notices.last, .pinPaused)
        XCTAssertNil(signIn())
        XCTAssertEqual(dialog.questions.count, 3)
        key.pinTries = 0
        key.isAttached = false
        key.isAttached = true
        XCTAssertNil(signIn())
        XCTAssertEqual(dialog.questions.count, 3)
        XCTAssertEqual(notices.last, .pinBlocked)
    }

    func testEndsQuietlyWhenThePersonClosesTheDialog() {
        keys = ["hidraw0": key(pin: "1234")]
        XCTAssertEqual(register(), .failure(.cancelled))
        XCTAssertNil(signIn())
        XCTAssertEqual(notices, [nil, nil])
    }

    func testNamesTheProblem() {
        dialog.steps = [.missing]
        keys = ["hidraw0": key(pin: "1234")]
        XCTAssertNil(signIn())
        keys = ["hidraw0": key([passkey(relyingParty: "example.org")])]
        XCTAssertNil(signIn())
        let full = key()
        full.capacity = 1
        keys = ["hidraw0": full]
        XCTAssertEqual(register(), .failure(.failed))
        let strict = key()
        strict.alterAnswer = { command, answer in command == 2 ? [0x36] : answer }
        keys = ["hidraw0": strict]
        XCTAssertNil(signIn())
        strict.alterAnswer = { command, answer in command == 2 ? [0x37] : answer }
        XCTAssertNil(signIn())
        XCTAssertEqual(notices.compactMap { $0 }.filter { $0 != .touchKey }, [.noPINProgram, .noPasskey, .keyFull, .pinMissing, .pinExpired])
    }

    func testFindsProtectedPasskeysOnlyWithVerification() throws {
        let key = self.key([passkey(needsVerification: true)])
        keys = ["hidraw0": key]
        XCTAssertNil(signIn())
        key.pin = "1234"
        dialog.steps = [.type("1234")]
        try check(signIn(), key.passkeys[0], isVerified: true)
    }

    func testSignsInWithAFinger() throws {
        for givesTokens in [true, false] {
            let key = self.key(pin: "1234")
            key.options["pinUvAuthToken"] = givesTokens ? true : nil
            key.fingers = [true]
            keys = ["hidraw0": key]
            notices = []
            try check(signIn(), key.passkeys[0], isVerified: true)
            XCTAssertEqual(notices, givesTokens ? [.scanFinger, .touchKey, nil] : [.scanFinger, nil])
            XCTAssertTrue(dialog.questions.isEmpty)
        }
    }

    func testFallsBackToThePINWhenTheFingerIsUnknown() throws {
        for (fingers, givesTokens) in [([false, false, false], true), ([false], false), ([], true)] {
            let key = self.key(pin: "1234")
            key.options["pinUvAuthToken"] = givesTokens ? true : nil
            key.fingers = fingers
            keys = ["hidraw0": key]
            notices = []
            dialog.steps = [.type("1234")]
            try check(signIn(), key.passkeys[0], isVerified: true)
            XCTAssertEqual(notices.contains(.wrongFinger), fingers.count > 1)
        }
        XCTAssertEqual(dialog.questions.count, 3)
        let key = self.key()
        key.fingers = [false, false, false]
        keys = ["hidraw0": key]
        XCTAssertNil(signIn())
        XCTAssertEqual(notices.last, .failed)
    }

    func testLetsThePersonChooseTheAccount() throws {
        let key = self.key(pin: "1234", [passkey("Ann", userID: "2:1"), passkey("Bob", userID: "2:2"), passkey("Eve\n\u{7}\u{2028}\u{202e}\u{2066}\u{200b}<b>", userID: "2:3")])
        keys = ["hidraw0": key]
        dialog.steps = [.type("1234"), .decline, .accept]
        try check(signIn(), key.passkeys[1], isVerified: true)
        XCTAssertEqual(dialog.questions.dropFirst().map { $0.settings["SETDESC"] }, ["Log in to telegram.org as Eve\u{2039}b>?", "Log in to telegram.org as Bob?"])
        XCTAssertEqual(dialog.questions.last?.settings["SETNOTOK"], "Other account")
        dialog.steps = [.type("1234"), .decline, .cancel]
        XCTAssertNil(signIn())
        dialog.steps = [.type("1234"), .decline, .decline, .decline]
        XCTAssertNil(signIn())
        key.pin = nil
        try check(signIn(), key.passkeys[2], isVerified: false)
    }

    func testUsesTheTouchedKey() throws {
        let first = key([]), second = key()
        first.isTouched = false
        second.versions = ["FIDO_2_0"]
        keys = ["hidraw0": first, "hidraw1": second]
        try check(signIn(), second.passkeys[0], isVerified: false)
        checkCancels(first, 1)
        checkCancels(second, 0)
        XCTAssertEqual(first.requests.last?.command, 11)
        XCTAssertEqual(second.requests.map(\.command), [4, 1, 2])
        XCTAssertEqual(notices, [.touchChosenKey, .touchKey, nil])
    }

    func testGoesOnWithTheKeyThatIsLeft() throws {
        let first = key([]), second = key()
        first.isTouched = false
        second.isTouched = false
        keys = ["hidraw0": first, "hidraw1": second]
        onNotice = { notice in
            if notice == .touchChosenKey { DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { first.isAttached = false } }
            if notice == .touchKey { second.isTouched = true }
        }
        try check(signIn(), second.passkeys[0], isVerified: false)
        checkCancels(second, 1)
    }

    func testWaitsForAKeyAndItsRights() throws {
        let key = self.key()
        key.isAttached = false
        keys = ["hidraw5": key]
        denied = ["hidraw5"]
        onNotice = { [unowned self] notice in
            if notice == .insertKey { key.isAttached = true }
            if notice == .noAccess { lock.withLock { denied = [] } }
        }
        try check(signIn(), key.passkeys[0], isVerified: false)
        XCTAssertEqual(notices, [.insertKey, .noAccess, .touchKey, nil])
    }

    func testStartsAgainWhenTheKeyIsPulledOut() throws {
        let key = self.key(pin: "1234")
        keys = ["hidraw0": key]
        key.isTouched = false
        onNotice = { notice in
            if notice == .touchKey, !key.isTouched {
                key.isTouched = true
                key.isAttached = false
            }
            if notice == .insertKey { key.isAttached = true }
        }
        dialog.steps = [.type("1234"), .type("1234")]
        try check(signIn(), key.passkeys[0], isVerified: true)
        XCTAssertEqual(notices, [.touchKey, .insertKey, .touchKey, nil])
        dialog.steps = [.run { key.isAttached = false }, .type("1234"), .type("1234")]
        try check(signIn(), key.passkeys[0], isVerified: true)
    }

    func testGivesUpInTime() {
        limits = SecurityKeyCeremony.Limits(step: 0.4, total: 0.6, silence: 0.1, rescan: 0.05)
        XCTAssertNil(signIn())
        XCTAssertEqual(notices.last, .timedOut)
        let untouched = key()
        untouched.isTouched = false
        keys = ["hidraw0": untouched]
        XCTAssertNil(signIn())
        XCTAssertEqual(notices.last, .timedOut)
        checkCancels(untouched, 1)
        denied = ["hidraw0"]
        XCTAssertNil(signIn())
        XCTAssertEqual(notices.last, .noAccess)
        denied = []
        let mute = key()
        mute.isMute = true
        keys = ["hidraw0": mute]
        XCTAssertNil(signIn())
        XCTAssertEqual(notices.last, .timedOut)
        keys = ["hidraw0": key(pin: "1234")]
        dialog.steps = [.wait]
        XCTAssertNil(signIn())
        XCTAssertEqual(notices.last, .timedOut)
    }

    func testFailsWhenTheKeyFallsSilent() {
        limits.silence = 0.2
        let key = self.key()
        key.alterReport = { $0[4] == 0xbb ? [] : [$0] }
        key.isTouched = false
        keys = ["hidraw0": key]
        XCTAssertNil(signIn())
        XCTAssertEqual(notices.last, .failed)
    }

    func testIgnoresKeysThatCantHoldPasskeys() throws {
        let old = key(), plain = key(), small = key(), good = key()
        old.capabilities = 1
        plain.versions = ["U2F_V2"]
        small.options["rk"] = nil
        keys = ["hidraw0": old, "hidraw1": plain, "hidraw2": small, "hidraw3": good]
        try check(signIn(), good.passkeys[0], isVerified: false)
        XCTAssertEqual(notices, [.touchKey, nil])
        XCTAssertEqual(connections, 4)
    }

    func testRepeatsARequestThatABusyKeyRefused() throws {
        let key = self.key()
        key.busyAnswers = 2
        keys = ["hidraw0": key]
        try check(signIn(), key.passkeys[0], isVerified: false)
    }

    func testANewRequestEndsTheOneBefore() throws {
        let key = self.key()
        key.isTouched = false
        keys = ["hidraw0": key]
        let ended = expectation(description: "first request")
        onNotice = { [unowned self] notice in
            guard notice == .touchKey else { return }
            onNotice = nil
            DispatchQueue.global().async {
                self.passkeys.assert(relyingParty: "telegram.org", challenge: Data([1, 2, 250, 255]), anchor: nil) { [unowned self] in
                    try? check($0, key.passkeys[0], isVerified: false)
                    ended.fulfill()
                }
                key.isTouched = true
            }
        }
        key.keepalives = 50
        XCTAssertNil(signIn())
        wait(for: [ended], timeout: 5)
        checkCancels(key, 1)
    }

    func testCancelsWithTheRequestAndWithTheWindow() {
        let key = self.key()
        key.isTouched = false
        keys = ["hidraw0": key]
        XCTAssertEqual(register { request in self.onNotice = { if $0 == .touchKey { request.cancel() } } }, .failure(.cancelled))
        XCTAssertEqual(register { _ in self.onNotice = { [window = self.window] in if $0 == .touchKey { window.onClose?() } } }, .failure(.cancelled))
        checkCancels(key, 2)
        XCTAssertNil(window.onClose)
    }

    func testEndsWithTheApp() {
        let key = self.key(), waiting = expectation(description: "touch"), stuck = expectation(description: "stuck dialog"), gate = DispatchSemaphore(value: 0)
        key.isTouched = false
        var shown: [LinuxPasskeyText?] = [], deliveries = 0
        let passkeys = LinuxPasskeys(relyingParties: relyingParties, devices: SecurityKeyDevices(names: { ["hidraw0"] }, connect: { _ in key.connectBySocket() }), dialog: dialog,
                                     text: { $0.english(for: $1) }, show: { notice, _ in shown.append(notice) }, parentWindow: { _ in nil }, deliver: { _ in
            deliveries += 1
            if deliveries == 1 { waiting.fulfill() }
        })
        passkeys.cancel()
        XCTAssertEqual(shown, [])
        passkeys.assert(relyingParty: "telegram.org", challenge: Data([1]), anchor: nil) { _ in }
        wait(for: [waiting], timeout: 5)
        passkeys.cancel()
        XCTAssertEqual(deliveries, 2)
        XCTAssertEqual(shown, [nil])
        checkCancels(key, 1)

        key.pin = "1234"
        dialog.steps = [.run {
            stuck.fulfill()
            _ = gate.wait(timeout: .now() + 5)
        }]
        passkeys.assert(relyingParty: "telegram.org", challenge: Data([1]), anchor: nil) { _ in }
        wait(for: [stuck], timeout: 5)
        let start = PlatformClock.now
        passkeys.cancel()
        XCTAssertLessThan(PlatformClock.now - start, 4)
        gate.signal()
    }

    func testRefusesHostileAnswers() throws {
        let key = self.key()
        keys = ["hidraw0": key]
        func assertRefused(_ name: String, line: UInt = #line, _ alter: @escaping ([UInt8]) -> [UInt8]) {
            key.alterAnswer = { command, answer in command == 2 ? alter(answer) : answer }
            let start = PlatformClock.now
            XCTAssertNil(signIn(), name, line: line)
            XCTAssertEqual(notices.last, .failed, name, line: line)
            XCTAssertLessThan(PlatformClock.now - start, 2, name, line: line)
        }
        func assertRefused(_ field: CBORValue, _ value: CBORValue?, line: UInt = #line) {
            assertRefused("\(field): \(String(describing: value))", line: line) { answer in
                guard case .map(var entries)? = CBORValue(encoded: Array(answer.dropFirst())) else { return [] }
                entries[field] = value
                return [0] + CBORValue.map(entries).encoded
            }
        }
        assertRefused("no status") { _ in [] }
        assertRefused("only a status") { _ in [0] }
        assertRefused("unknown status") { _ in [0xf0] }
        assertRefused("a list") { _ in [0, 0x80] }
        assertRefused("cut") { $0.dropLast(10) }
        assertRefused("one byte too many") { $0 + [0] }
        assertRefused("repeated field") { [0, $0[1] + 1] + $0[2...] + [4, 0xa0] }
        assertRefused("count without entries") { _ in [0, 0xbb] + [UInt8](repeating: 0xff, count: 8) }
        assertRefused("nested") { _ in [0] + [UInt8](repeating: 0x81, count: 7608) }
        let head = SHA256Digest.hash([UInt8]("telegram.org".utf8)), other = SHA256Digest.hash([UInt8]("example.org".utf8))
        for data: CBORValue? in [nil, 7, .bytes([]), .bytes(head), .bytes(head + [1, 0, 0, 0]), .bytes(head + [4, 0, 0, 0, 0]), .bytes(other + [1, 0, 0, 0, 0])] { assertRefused(2, data) }
        for signature: CBORValue? in [nil, -1, .bytes([]), .bytes([UInt8](repeating: 7, count: 64)), .bytes([0x30, 6, 2, 1, 1, 2, 1, 0]), .bytes([0x30, 0x80])] { assertRefused(3, signature) }
        for user: CBORValue? in [nil, "2:777", [:], ["id": 777], ["id": .bytes([])], ["id": .bytes([UInt8](repeating: 1, count: 65))]] { assertRefused(4, user) }
        for credential: CBORValue? in [nil, [:], ["id": .bytes([])], ["id": .negative(.max)]] { assertRefused(1, credential) }
        assertRefused(5, .unsigned(.max))
        key.alterAnswer = nil
        try check(signIn(), key.passkeys[0], isVerified: false)
    }

    func testStopsAtSixtyFourAccounts() {
        let key = self.key(pin: "1234")
        keys = ["hidraw0": key]
        var first: [UInt8] = []
        key.alterAnswer = { command, answer in
            guard command == 2 || command == 8, case .map(var entries)? = CBORValue(encoded: Array(command == 2 ? answer.dropFirst() : first.dropFirst())) else { return answer }
            if command == 2 { first = answer }
            entries[5] = .unsigned(.max)
            return [0] + CBORValue.map(entries).encoded
        }
        dialog.steps = [.type("1234")] + Array(repeating: .decline, count: 100)
        XCTAssertNil(signIn())
        XCTAssertEqual(key.requests.filter { $0.command == 8 }.count, 63)
        XCTAssertEqual(dialog.questions.count, 65)
    }

    func testRefusesHostileAnswersBeforeThePIN() {
        let key = self.key(pin: "1234")
        keys = ["hidraw0": key]
        let outside: CBORValue = [1: 2, 3: -25, -1: 1, -2: .bytes(head(1)), -3: .bytes(head(2))]
        for (command, answer, notice) in [(4, [13: .unsigned(.max)], nil), (6, [:], .failed), (6, [3: -1], .failed), (6, [1: outside, 3: 8], .failed)] as [(UInt8, [CBORValue: CBORValue], LinuxPasskeyText?)] {
            key.alterAnswer = { asked, original in
                guard asked == command, case .map(var entries)? = CBORValue(encoded: Array(original.dropFirst())) else { return original }
                entries.merge(answer) { $1 }
                return [0] + (answer.isEmpty ? CBORValue.map([:]) : .map(entries)).encoded
            }
            dialog.steps = [.type("1234")]
            XCTAssertNil(signIn())
            XCTAssertEqual(notices.last, .some(notice))
        }
        XCTAssertEqual(dialog.questions.count, 3)
        XCTAssertEqual(dialog.questions[1].settings["SETERROR"], "The PIN has 63 to 63 characters.")
        XCTAssertFalse(key.requests.contains { $0.command == 2 })
    }

    func testRefusesReportsOfAnotherConversation() throws {
        limits.silence = 0.2
        let key = self.key()
        keys = ["hidraw0": key]
        var isAsked = false
        func answer(_ alter: @escaping ([UInt8]) -> [[UInt8]]) {
            isAsked = false
            key.alterReport = { report in
                isAsked = isAsked || report[4] == 0xbb
                return isAsked ? alter(report) : [report]
            }
        }
        answer { [[9, 9, 9, 9] + $0[4...]] }
        XCTAssertNil(signIn())
        answer { Array($0[..<4]) + [0x90, 0xff, 0xff] == Array($0[..<7]) ? [$0] : [Array($0[..<4]) + [0x90, 0xff, 0xff] + $0[7...]] }
        XCTAssertNil(signIn())
        answer { [Array($0.dropLast())] }
        XCTAssertNil(signIn())
        answer { [$0, [9, 9, 9, 9] + $0[4...], Array($0.prefix(5))] }
        try check(signIn(), key.passkeys[0], isVerified: false)
    }

    func testRefusesUnusableRequestsAtOnce() {
        keys = ["hidraw0": key()]
        XCTAssertNil(signIn("Telegram.org"))
        XCTAssertEqual(register(userID: ""), .failure(.failed))
        XCTAssertEqual(register(userID: String(repeating: "1", count: 65)), .failure(.failed))
        XCTAssertEqual(connections, 0)
    }

    func testTakesItsNotificationAwayAlsoWhenItIsShownLate() {
        let server = NotificationServer(), center = DesktopNotificationCenter(bus: server, isolate: { $0() }, deliver: { $0() })
        func show(_ notice: String?) { LinuxPasskeys.show(notice, title: "Passkey", on: center) }
        show("Insert")
        server.answer?(7)
        show("Touch")
        server.answer?(7)
        XCTAssertEqual(server.shown, ["0 Passkey Insert", "7 Passkey Touch"])
        XCTAssertEqual(server.closed, [])
        show(nil)
        XCTAssertEqual(server.closed, [7])
        show("Touch")
        show(nil)
        server.answer?(8)
        XCTAssertEqual(server.closed, [7, 8])
    }

    private final class NotificationServer: DesktopNotificationBus {
        var shown: [String] = []
        var closed: [UInt32] = []
        var answer: ((UInt32?) -> Void)?
        func observe(_ handler: @escaping (DesktopNotificationSignal) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func capabilities(_ reply: @escaping ([String]?) -> Void) { reply(["body"]) }
        func close(id: UInt32) { closed.append(id) }
        func notify(_ call: DesktopNotificationCall, replaces: UInt32, reply: @escaping (UInt32?) -> Void) {
            shown.append("\(replaces) \(call.summary) \(call.body)")
            answer = reply
        }
    }
}
#endif
