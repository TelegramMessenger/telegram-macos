#if os(Linux) || os(Windows)
import EncryptionProvider
import Foundation
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
#if os(Linux)
@testable import PlatformLinux
@testable import SecurityKeyFixtures
#elseif os(Windows)
import PlatformWindows
#endif
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class LoomPasskeyButtonTests: XCTestCase {
    private final class SilentServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
        let kind: NetworkEngineKind = .rust
        let datacenterId = 2
        var requestService: NetworkEngineRequestService { self }
        private let log = Atomic<[Data]>(value: [])

        func received(_ text: String) -> Bool { log.with { $0.contains { $0.range(of: Data(text.utf8)) != nil } } }
        func makeEngine(context: MTContext) -> NetworkEngine { self }
        func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
        func setPaused(_ paused: Bool) {}
        func setOnline(_ online: Bool) {}
        func awaitLaunchLead() {}
        func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
        func stop() {}

        func add(_ request: NetworkEngineRequest) -> Disposable {
            _ = log.modify { $0 + [request.payload] }
            return EmptyDisposable
        }
    }

    #if os(Windows)
    private final class AnchorWindow: PlatformWindow {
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
    }

    private final class FakeWindowsHost: WindowsPasskeyHost {
        var isSupported = true
        var signsIn = true
        var queries: [WindowsAssertionQuery] = []
        var windows: [Int] = []
        var nextAssertions: [WindowsAssertion?] = []

        func getAssertion(_ query: WindowsAssertionQuery, for window: PlatformWindow, reply: @escaping (WindowsAssertion?) -> Void) -> PlatformObservation {
            queries.append(query)
            windows.append(window.windowNumber)
            let answer = nextAssertions.isEmpty ? nil : nextAssertions.removeFirst()
            reply(answer)
            return PlatformBlockObservation {}
        }
    }
    #endif

    private static let environment: Logger = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        return logger
    }()

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let options = #"{"publicKey":{"challenge":"-_8B","rpId":"telegram.org","allowCredentials":[]}}"#
    private let signedData = #"{"type":"webauthn.get","challenge":"-_8B","origin":"https://telegram.org","crossOrigin":false}"#
    private let platform = Platform.current
    private let server = SilentServer()
    #if os(Linux)
    private let key = SimulatedSecurityKey()
    private let dialog = ScriptedDialog()
    #elseif os(Windows)
    private let anchor = AnchorWindow()
    private let windowsHost = FakeWindowsHost()
    private var accountDatacenterId: Int32 = 2
    #endif
    private var backend: LoomAppDataAuthBackend!
    private var stops: [() -> Void] = []
    private var steps: [String: LoomRecord] = [:]
    private var prompt: LoomRecord = [:]
    private var ended = 0

    override func setUpWithError() throws {
        _ = Self.environment
        let (account, manager) = try unauthorizedAccount()
        #if os(Windows)
        accountDatacenterId = account.masterDatacenterId
        let anchorWindow: () -> PlatformWindow? = { [weak self] in self?.anchor }
        #else
        let anchorWindow: () -> PlatformWindow? = { nil }
        #endif
        let hooks = LoomAppDataAuthHooks(apiId: 1, apiHash: "", appName: "Telegram", languageCode: .single("en"), currentLanguage: { "en" }, formatPhone: { $0 }, openProxy: { _, _ in }, pickPhoto: { _, _ in },
                                         removePhoto: {}, presentationAnchor: anchorWindow, bindSecret: { _, _, _, _ in nil }, countries: { _ in .list([]) })
        backend = LoomAppDataAuthBackend(account: account, accountManager: manager, activeAccounts: .single((nil, [])), otherAccounts: [], switchToAccount: { _ in }, hooks: hooks)
        for step in ["qr", "phone"] {
            stops.append(backend.startScoped(try XCTUnwrap(LoomReadRequest(.authStep, [.string(step)])), LoomCall { _, _ in }) { [unowned self] in
                if case let .record(fields) = $0 { steps[step] = fields }
            })
        }
        stops.append(backend.startScoped(try XCTUnwrap(LoomReadRequest(.authState, [])), LoomCall { _, _ in }) { [unowned self] in
            if case let .record(fields) = $0, case let .record(asked)? = fields["prompt"] { prompt = asked }
        })
        try wait { self.steps["qr"]?["ready"] == true }
        #if os(Linux)
        key.pin = "1234"
        key.passkeys = [SimulatedSecurityKey.Passkey(relyingParty: "telegram.org", user: ["id": .bytes([UInt8]("\(account.masterDatacenterId):777".utf8)), "name": "Ann"], id: [7, 8, 9], scalar: SimulatedSecurityKey.scalar(), needsVerification: true)]
        #endif
    }

    override func tearDown() {
        stops.forEach { $0() }
        (stops, backend) = ([], nil)
        Platform.install(platform)
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    private func unauthorizedAccount() throws -> (UnauthorizedAccount, AccountManager<TelegramAccountManagerTypes>) {
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root.path + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "TelegramEngineBackendTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: PortableEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: server)
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        var opened: UnauthorizedAccount?
        let disposable = (manager.transaction { $0.createAuth([.environment(AccountEnvironmentAttribute(environment: .test))]) } |> mapToSignal { [root] record -> Signal<AccountResult, NoError> in
            guard let record else { return .complete() }
            return accountWithId(accountManager: manager, networkArguments: network, id: record.id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root.path,
                                 beginWithTestingEnvironment: true, backupData: nil, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        } |> mapToSignal { result -> Signal<UnauthorizedAccount, NoError> in
            guard case let .unauthorized(account) = result else { return .complete() }
            let media = account.postbox.mediaBox
            return combineLatest(media.storageBox.totalSize(), media.cacheStorageBox.totalSize()) |> map { _ in account }
        } |> take(1) |> deliverOnMainQueue).start(next: { opened = $0 })
        defer { disposable.dispose() }
        try wait { opened != nil }
        return (try XCTUnwrap(opened), manager)
    }

    private func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }

    private func perform(_ action: LoomAppDataAction, _ arguments: [Value] = []) throws {
        backend.perform(try XCTUnwrap(LoomActionRequest(action, arguments)), LoomCall { _, _ in })
    }

    func testTheErrorOfARefusedNumberGoesWithTheNextEdit() throws {
        try perform(.authCancelQr)
        backend.receiveSendCodeError(.invalidPhoneNumber, phoneNumber: "+12025550123")
        try wait { self.steps["phone"]?["error"] == "invalidPhoneNumber" }
        try perform(.authClearError, [.string("phone")])
        try wait { self.steps["phone"]?["error"] == "" }
    }

    func testAnUnreachableServerIsAQuestionAndNotAnError() throws {
        try perform(.authCancelQr)
        backend.receiveSendCodeError(.limitExceeded, phoneNumber: "+12025550123")
        try wait { self.steps["phone"]?["error"] == "limitExceeded" }
        XCTAssertEqual(prompt["kind"], "")

        backend.receiveSendCodeError(.timeout, phoneNumber: "+12025550123")
        try wait { self.prompt["kind"] == "connectionError" }
        XCTAssertEqual(prompt["value"], "+12025550123")
        try wait { self.steps["phone"]?["error"] == "" }
        XCTAssertEqual(steps["phone"]?["locked"], false)
    }

    #if os(Linux)
    private func install(isReachable: Bool = true) {
        let devices = SecurityKeyDevices(names: { ["hidraw0"] }, connect: { [key] _ in key }, isReachable: { isReachable })
        Platform.install(Platform.headless(passkeys: LinuxPasskeys(devices: devices, dialog: dialog, text: { $0.english }, show: { _ in }, parentWindow: { _ in nil }, deliver: { [weak self] body in
            DispatchQueue.main.async {
                body()
                self?.ended += 1
            }
        })))
    }

    func testNothingIsAskedBeforeTheButtonIsPressed() throws {
        install()
        XCTAssertEqual(steps["qr"]?["passkeyAvailable"], false)
        backend.receivePasskeyData(options)
        try wait { self.steps["qr"]?["passkeyAvailable"] == true }
        try perform(.authCancelQr)
        try wait { self.steps["phone"]?["passkeyAvailable"] == true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(ended, 0)
        XCTAssertTrue(dialog.questions.isEmpty)
        XCTAssertTrue(key.requests.isEmpty)

        dialog.steps = [.cancel]
        try perform(.authPasskey)
        try wait { self.ended == 1 }
        XCTAssertEqual(dialog.questions.count, 1)
        XCTAssertEqual(steps["phone"]?["passkeyAvailable"], true)
        XCTAssertEqual(steps["phone"]?["locked"], false)
        XCTAssertEqual(steps["phone"]?["error"], "")
        XCTAssertFalse(server.received(signedData))

        dialog.steps = [.type("1234")]
        try perform(.authPasskey)
        try wait { self.steps["phone"]?["locked"] == true }
        XCTAssertEqual(key.requests.last?.command, 2)
        XCTAssertEqual(key.requests.last?.parameters[1], "telegram.org")
        try wait { self.server.received(self.signedData) }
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
    #elseif os(Windows)
    private func install(isSupported: Bool = true, signsIn: Bool = true) {
        windowsHost.isSupported = isSupported
        windowsHost.signsIn = signsIn
        Platform.install(Platform.headless(passkeys: WindowsPasskeys(host: windowsHost, onMain: { [weak self] body in
            DispatchQueue.main.async {
                body()
                self?.ended += 1
            }
        })))
    }

    func testNothingIsAskedBeforeTheButtonIsPressed() throws {
        install()
        XCTAssertEqual(steps["qr"]?["passkeyAvailable"], false)
        backend.receivePasskeyData(options)
        try wait { self.steps["qr"]?["passkeyAvailable"] == true }
        try perform(.authCancelQr)
        try wait { self.steps["phone"]?["passkeyAvailable"] == true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(ended, 0)
        XCTAssertTrue(windowsHost.queries.isEmpty)

        windowsHost.nextAssertions = [nil]
        try perform(.authPasskey)
        try wait { self.ended >= 2 }
        XCTAssertEqual(windowsHost.queries.count, 1)
        XCTAssertEqual(windowsHost.windows, [anchor.windowNumber])
        XCTAssertEqual(steps["phone"]?["passkeyAvailable"], true)
        XCTAssertEqual(steps["phone"]?["locked"], false)
        XCTAssertEqual(steps["phone"]?["error"], "")
        XCTAssertFalse(server.received(signedData))

        let assertion = WindowsAssertion(
            credentialID: Data([7, 8, 9]),
            authenticatorData: Data(repeating: 1, count: WindowsAssertion.minimumAuthenticatorData),
            signature: Data([4, 5, 6]),
            userID: Data("\(accountDatacenterId):777".utf8)
        )
        windowsHost.nextAssertions = [assertion]
        try perform(.authPasskey)
        try wait { self.steps["phone"]?["locked"] == true }
        XCTAssertEqual(windowsHost.queries.count, 2)
        XCTAssertEqual(windowsHost.queries.last?.relyingParty, "telegram.org")
        XCTAssertEqual(String(data: try XCTUnwrap(windowsHost.queries.last?.clientDataJSON), encoding: .utf8), signedData)
        try wait { self.server.received(self.signedData) }
    }

    func testThereIsNoButtonWithoutAccessToSecurityKeys() throws {
        let cases: [(installed: Bool, supported: Bool, signsIn: Bool, useQr: Bool)] = [
            (false, false, false, false),
            (true, false, true, true),
            (true, true, false, false),
        ]
        for entry in cases {
            if entry.installed {
                install(isSupported: entry.supported, signsIn: entry.signsIn)
            } else {
                Platform.install(Platform.headless())
            }
            backend.receivePasskeyData(options)
            try perform(entry.useQr ? .authUseQr : .authCancelQr)
            try wait { self.steps[entry.useQr ? "qr" : "phone"]?["ready"] == true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(steps["qr"]?["passkeyAvailable"], false)
            XCTAssertEqual(steps["phone"]?["passkeyAvailable"], false)
        }
        XCTAssertTrue(windowsHost.queries.isEmpty)
    }
    #endif
}
#endif
