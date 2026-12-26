#if os(Linux) || os(Windows)
import EncryptionProvider
import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class LoomRefusedSignInTests: XCTestCase {
    private final class RefusingServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
        let kind: NetworkEngineKind = .rust
        let datacenterId = 2
        let error = Atomic(value: "")
        var requestService: NetworkEngineRequestService { self }

        func makeEngine(context: MTContext) -> NetworkEngine { self }
        func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
        func setPaused(_ paused: Bool) {}
        func setOnline(_ online: Bool) {}
        func awaitLaunchLead() {}
        func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
        func stop() {}

        func add(_ request: NetworkEngineRequest) -> Disposable {
            let error = error.with { $0 }
            if !error.isEmpty {
                let failure = NetworkEngineRequestFailure(error: MTRpcError(errorCode: 400, errorDescription: error), info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0))
                DispatchQueue.main.async { request.completed(.failure(failure)) }
            }
            return EmptyDisposable
        }
    }

    private static let environment: Logger = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        return logger
    }()

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let server = RefusingServer()
    private var account: UnauthorizedAccount!
    private var backend: LoomAppDataAuthBackend!
    private var stops: [() -> Void] = []
    private var steps: [String: LoomRecord] = [:]
    private var submit: [String: (String) -> Void] = [:]
    private var prompt: LoomRecord? { if case let .record(fields)? = steps["state"]?["prompt"] { fields } else { nil } }

    override func setUpWithError() throws {
        _ = Self.environment
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root.path + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "TelegramEngineBackendTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: PortableEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: server)
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let opening = (manager.transaction {
            $0.updateSharedData(ApplicationSharedPreferencesKeys.appConfiguration) { _ in PreferencesEntry(AppConfiguration.defaultValue) }
            return $0.createAuth([.environment(AccountEnvironmentAttribute(environment: .test))])
        } |> mapToSignal { [root] record -> Signal<AccountResult, NoError> in
            guard let record else { return .complete() }
            return accountWithId(accountManager: manager, networkArguments: network, id: record.id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root.path,
                                 beginWithTestingEnvironment: true, backupData: nil, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        } |> mapToSignal { result -> Signal<UnauthorizedAccount, NoError> in
            guard case let .unauthorized(account) = result else { return .complete() }
            let media = account.postbox.mediaBox
            return combineLatest(media.storageBox.totalSize(), media.cacheStorageBox.totalSize()) |> map { _ in account }
        } |> take(1) |> deliverOnMainQueue).start(next: { [unowned self] in account = $0 })
        defer { opening.dispose() }
        try wait { self.account != nil }
        let hooks = LoomAppDataAuthHooks(apiId: 1, apiHash: "", appName: "Telegram", languageCode: .single("en"), currentLanguage: { "en" }, formatPhone: { $0 }, openProxy: { _, _ in }, pickPhoto: { _, _ in },
                                         removePhoto: {}, presentationAnchor: { nil }, bindSecret: { [unowned self] key, _, submitted, _ in
                                             submit[key] = submitted
                                             return nil
                                         }, countries: { _ in .list([]) })
        backend = LoomAppDataAuthBackend(account: account, accountManager: manager, activeAccounts: .single((nil, [])), otherAccountPhoneNumbers: (nil, []), switchToAccount: { _ in }, hooks: hooks)
        for step in ["phone", "code", "password"] { try observe(step, LoomReadRequest(.authStep, [.string(step)])) }
        try observe("state", LoomReadRequest(.authState, []))
        try perform(.authCancelQr)
    }

    override func tearDown() {
        stops.forEach { $0() }
        (stops, backend, account) = ([], nil, nil)
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    private func observe(_ name: String, _ request: LoomReadRequest?) throws {
        stops.append(backend.startScoped(try XCTUnwrap(request), LoomCall { _, _ in }) { [unowned self] in
            if case let .record(fields) = $0 { steps[name] = fields }
        })
    }

    private func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }

    private func perform(_ action: LoomAppDataAction, _ arguments: [Value] = [], _ answered: @escaping (String) -> Void = { _ in }) throws {
        backend.perform(try XCTUnwrap(LoomActionRequest(action, arguments)), LoomCall { event, _ in answered(event) })
    }

    private func open(_ step: String, _ contents: UnauthorizedAccountStateContents) throws {
        let target: UnauthorizedAccount = account
        _ = target.postbox.transaction { $0.setState(UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: target.masterDatacenterId, contents: contents)) }.start()
        try wait { self.steps[step]?["ready"] == true }
    }

    private func openCode(_ type: SentAuthorizationCodeType) throws {
        try open("code", .confirmationCodeEntry(number: "+12025550123", type: type, hash: "a", timeout: nil, nextType: nil, syncContacts: false, previousCodeEntry: nil, usePrevious: false))
    }

    private func refuse(_ error: String) { _ = server.error.swap(error) }

    func testAnExpiredCodeIsNamedOnThePhonePage() throws {
        try openCode(.sms(length: 5))
        refuse("PHONE_CODE_EXPIRED")
        submit["auth.code"]?("12345")
        try wait { self.steps["phone"]?["error"] == "codeExpired" }
        XCTAssertEqual(steps["phone"]?["locked"], false)
    }

    func testARefusedAddressIsNamedOnTheCodePage() throws {
        try openCode(.email(emailPattern: "a***@example.com", length: 5, resetAvailablePeriod: nil, resetPendingDate: nil, appleSignInAllowed: false, setup: true))
        for (error, name) in [("EMAIL_NOT_ALLOWED", "invalidEmailAddress"), ("CODE_INVALID", "invalidCode"), ("PHONE_CODE_EXPIRED", "codeExpired"), ("FLOOD_WAIT_9", "limitExceeded"), ("INTERNAL", "generic")] as [(String, Value)] {
            refuse(error)
            submit["auth.code"]?("12345")
            try wait { self.steps["code"]?["error"] == name }
        }
    }

    func testTooManyRecoveryRequestsDoNotOfferToResetTheAccount() throws {
        var events: [String] = []
        try open("password", .passwordEntry(hint: "", number: nil, code: nil, suggestReset: false, syncContacts: false))
        refuse("FLOOD_WAIT_9")
        try perform(.authForgotPassword, ["failed", false]) { events.append($0) }
        try wait { self.steps["password"]?["error"] == "limitExceeded" }
        XCTAssertEqual(prompt?["kind"], "")
        XCTAssertEqual(events, [])

        refuse("PASSWORD_RECOVERY_NA")
        try perform(.authForgotPassword, ["failed", false]) { events.append($0) }
        try wait { self.prompt?["kind"] == "recoveryMailFailed" }
        XCTAssertEqual(events, ["failed"])
    }

    func testARefusedAccountResetNamesItsReason() throws {
        for (error, name) in [("2FA_RECENT_CONFIRM", "limitExceeded"), ("INTERNAL", "generic")] as [(String, Value)] {
            refuse(error)
            try perform(.authPerformAccountReset)
            try wait { self.prompt?["kind"] == "refused" && self.prompt?["value"] == name }
        }
    }
}
#endif
