#if os(Linux)
@testable import ClientApp
import ClientSession
import ClientTestSupport
import ContentDigest
import Foundation
import LoomCore
import LoomTelegramAPI
@testable import PlatformLinux
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class ClientPasskeyTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let options = #"{"publicKey":{"challenge":"-_8B","rpId":"telegram.org","allowCredentials":[]}}"#
    private let key = SimulatedSecurityKey()
    private let dialog = ScriptedDialog()
    private var session: ClientSession!
    private var backend: LoomAppDataAuthBackend!
    private var stops: [() -> Void] = []
    private var steps: [String: [String: Value]] = [:]
    private var ended = 0

    override class func setUp() {
        super.setUp()
        _ = clientTestLogs
    }

    override func setUpWithError() throws {
        session = try ClientSession(root: root.path, testing: true, version: "12.0", device: "Test", online: false)
        session.start()
        var account: UnauthorizedAccount?
        let state = (session.state.get() |> deliverOnMainQueue).start(next: { if case let .signIn(value) = $0 { account = value } })
        defer { state.dispose() }
        try wait { account != nil }
        let hooks = LoomAppDataAuthHooks(apiId: 1, apiHash: "", appName: "Telegram", languageCode: .single("en"), currentLanguage: { "en" }, formatPhone: { $0 }, openProxy: { _, _ in }, pickPhoto: { _, _ in }, removePhoto: {},
                                         presentationAnchor: { nil }, bindSecret: { _, _, _, _ in nil }, countries: { _ in .list([]) })
        backend = LoomAppDataAuthBackend(account: try XCTUnwrap(account), accountManager: session.manager, activeAccounts: session.activeAccounts, otherAccountPhoneNumbers: session.otherAccountPhoneNumbers,
                                         switchToAccount: { _ in }, hooks: hooks)
        for step in ["qr", "phone"] {
            stops.append(backend.startScoped(try XCTUnwrap(LoomReadRequest(.authStep, [.string(step)])), LoomCall { _, _ in }) { [unowned self] in steps[step] = $0.fields })
        }
        stops.append(backend.startScoped(try XCTUnwrap(LoomReadRequest(.authState, [])), LoomCall { _, _ in }) { _ in })
        try wait { self.steps["qr"]?["ready"] == true }
        key.pin = "1234"
        key.passkeys = [SimulatedSecurityKey.Passkey(relyingParty: "telegram.org", user: ["id": .bytes([UInt8]("2:777".utf8)), "name": "Ann"], id: [7, 8, 9], scalar: SimulatedSecurityKey.scalar(), needsVerification: true)]
    }

    override func tearDown() {
        stops.forEach { $0() }
        (stops, backend, session) = ([], nil, nil)
        Platform.install(Platform.headless())
    }

    private func wait(_ condition: @escaping () -> Bool, line: UInt = #line) throws {
        let end = Date().addingTimeInterval(15)
        while !condition() {
            guard Date() < end else { return XCTFail("nothing happened", line: line) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func install(isReachable: Bool = true) {
        let devices = SecurityKeyDevices(names: { ["hidraw0"] }, connect: { [key] _ in key }, isReachable: { isReachable })
        Platform.install(Platform.headless(passkeys: LinuxPasskeys(relyingParties: PlatformPasskeyDomains.telegram, devices: devices, dialog: dialog, text: { $0.english(for: $1) }, show: { _, _ in }, parentWindow: { _ in nil }, deliver: { [weak self] body in
            DispatchQueue.main.async {
                body()
                self?.ended += 1
            }
        })))
    }

    private func perform(_ action: LoomAppDataAction) throws {
        backend.perform(try XCTUnwrap(LoomActionRequest(action, [])), LoomCall { _, _ in })
    }

    func testTheSignInButtonAsksTheSecurityKey() throws {
        install()
        XCTAssertEqual(steps["qr"]?["passkeyAvailable"], false)
        backend.receivePasskeyData(options)
        try wait { self.steps["qr"]?["passkeyAvailable"] == true }
        try perform(.authCancelQr)
        try wait { self.steps["phone"]?["passkeyAvailable"] == true }
        XCTAssertTrue(key.requests.isEmpty)

        dialog.steps = [.cancel]
        try perform(.authPasskey)
        try wait { self.ended == 1 }
        XCTAssertEqual(dialog.questions.count, 1)
        XCTAssertEqual(steps["phone"]?["passkeyAvailable"], true)
        XCTAssertEqual(steps["phone"]?["locked"], false)
        XCTAssertEqual(steps["phone"]?["error"], "")

        dialog.steps = [.type("1234")]
        try perform(.authPasskey)
        try wait { self.steps["phone"]?["locked"] == true }
        let clientData = #"{"type":"webauthn.get","challenge":"-_8B","origin":"https://telegram.org","crossOrigin":false}"#
        XCTAssertEqual(key.requests.last?.command, 2)
        XCTAssertEqual(key.requests.last?.parameters[1], "telegram.org")
        XCTAssertEqual(key.requests.last?.parameters[2], .bytes(SHA256Digest.hash([UInt8](clientData.utf8))))
    }

    func testTheDialogClosesWithTheClient() throws {
        install()
        backend.receivePasskeyData(options)
        let asked = expectation(description: "dialog")
        dialog.steps = [.run { asked.fulfill() }, .wait]
        try perform(.authPasskey)
        wait(for: [asked], timeout: 15)
        ClientServices.prepareToQuit()
        try wait { self.ended == 1 }
    }

    func testAnAnswerForAnotherDomainIsNotUsed() throws {
        install()
        for domain in ["example.org", "web.telegram.org", "telegram.org.example", "Telegram.org", "telegram.org.", "telegram.org\\u0000", "telegr\u{430}m.org", ""] {
            backend.receivePasskeyData(options.replacingOccurrences(of: "telegram.org", with: domain))
            try perform(.authPasskey)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(steps["qr"]?["passkeyAvailable"], false, domain)
        }
        XCTAssertEqual(ended, 0)
        XCTAssertTrue(key.requests.isEmpty)
        backend.receivePasskeyData(options)
        try wait { self.steps["qr"]?["passkeyAvailable"] == true }
    }

    func testThereIsNoButtonWithoutAccessToSecurityKeys() throws {
        for isInstalled in [false, true] {
            if isInstalled { install(isReachable: false) } else { Platform.install(Platform.headless()) }
            backend.receivePasskeyData(options)
            try perform(isInstalled ? .authUseQr : .authCancelQr)
            try wait { self.steps[isInstalled ? "qr" : "phone"]?["ready"] == true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(steps["qr"]?["passkeyAvailable"], false)
            XCTAssertEqual(steps["phone"]?["passkeyAvailable"], false)
        }
        XCTAssertTrue(key.requests.isEmpty)
    }
}
#endif
