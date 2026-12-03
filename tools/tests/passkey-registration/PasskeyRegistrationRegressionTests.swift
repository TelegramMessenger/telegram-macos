struct TelegramPasskey {
    let id: String
    var name: String = "MacBook"
    var date: Int32 = 0
    var emojiId: Int64?
}

final class Window {}
final class NSView { var window: AnyObject? }
typealias ASPresentationAnchor = Window

protocol AccountContextProtocol {
    var engine: Engine { get }
    var appConfiguration: AppConfiguration { get }
    var window: Window { get }
}

private final class Context: AccountContextProtocol {
    let engine = Engine()
    let appConfiguration = AppConfiguration()
    let window = Window()
}

private func stringForFullDate(timestamp: Int32) -> String { String(timestamp) }

private func showModalProgress<T, E>(signal: Signal<T, E>, for window: Window) -> Signal<T, E> { signal }

final class PendingRequest<T> {
    private var subscriber: Subscriber<T, NoError>?
    private(set) var disposed = false
    var signal: Signal<T, NoError> {
        Signal { subscriber in
            self.subscriber = subscriber
            return ActionDisposable { self.disposed = true }
        }
    }
    func respond(_ value: T) {
        subscriber?.putNext(value)
        subscriber?.putCompletion()
    }
}

final class Auth {
    var registrations: [PendingRequest<String?>] = []
    var creations: [PendingRequest<TelegramPasskey?>] = []
    var credentials: [(String, String, Data)] = []
    func requestPasskeyRegistration() -> Signal<String?, NoError> {
        let request = PendingRequest<String?>()
        registrations.append(request)
        return request.signal
    }
    func requestCreatePasskey(id: String, clientData: String, attestationObject: Data) -> Signal<TelegramPasskey?, NoError> {
        let request = PendingRequest<TelegramPasskey?>()
        creations.append(request)
        credentials.append((id, clientData, attestationObject))
        return request.signal
    }
    func deletePasskey(id: String) -> Signal<Bool, NoError> { .single(true) }
}

final class AppConfiguration {
    var limit = 5
    func getGeneralValue(_ key: String, orElse: Int) -> Int { limit }
}
final class Engine { let auth = Auth() }

private protocol ASAuthorizationControllerDelegate: AnyObject {
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization)
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error)
}
private protocol ASAuthorizationControllerPresentationContextProviding: AnyObject {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor
}
private struct ASAuthorizationError: Error {
    enum Code { case canceled, unknown }
    let code: Code
}
private final class ASAuthorization {
    let credential: AnyObject
    init(_ credential: AnyObject) { self.credential = credential }
}
private final class ASAuthorizationPlatformPublicKeyCredentialRegistration {
    let credentialID = Data([0xfb, 0xff])
    let rawClientDataJSON = Data("{}".utf8)
    var rawAttestationObject: Data? = Data([1, 2, 3])
}
private struct ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest {
    let relyingParty: String
    let challenge: Data
    let name: String
    let userID: Data
}
private final class ASAuthorizationPlatformPublicKeyCredentialProvider {
    let relyingPartyIdentifier: String
    init(relyingPartyIdentifier: String) { self.relyingPartyIdentifier = relyingPartyIdentifier }
    func createCredentialRegistrationRequest(challenge: Data, name: String, userID: Data) -> ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest {
        ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest(relyingParty: relyingPartyIdentifier, challenge: challenge, name: name, userID: userID)
    }
}
private final class ASAuthorizationController {
    static var presented: [ASAuthorizationController] = []
    let requests: [ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest]
    weak var delegate: (any ASAuthorizationControllerDelegate)?
    weak var presentationContextProvider: (any ASAuthorizationControllerPresentationContextProviding)?
    private(set) var cancelled = false
    init(authorizationRequests: [ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest]) { requests = authorizationRequests }
    func performRequests() { Self.presented.append(self) }
    func cancel() { cancelled = true }
    func succeed(_ credential: AnyObject = ASAuthorizationPlatformPublicKeyCredentialRegistration()) {
        delegate?.authorizationController(controller: self, didCompleteWithAuthorization: ASAuthorization(credential))
    }
    func fail(_ code: ASAuthorizationError.Code) {
        delegate?.authorizationController(controller: self, didCompleteWithError: ASAuthorizationError(code: code))
    }
}

@available(macOS 12.0, *)
final class PasskeyRegistrationRegressionTests: XCTestCase {
    private let options = #"{"publicKey":{"rp":{"id":"example.test"},"challenge":"AAE-","user":{"id":"AAE_","name":"Test"}}}"#

    override func setUp() {
        super.setUp()
        ASAuthorizationController.presented = []
    }

    private final class Alerts {
        var messages: [String] = []
    }

    private final class Screen {
        let context = Context()
        let runtime: LoomRuntime
        private let alertLog: Alerts
        var alerts: [String] { alertLog.messages }

        init(passkeys: [TelegramPasskey] = []) throws {
            let libraries = LoomTelegramLibraries.registry().merged(with: PasskeysLoomLibrary.make(context: context, passkeys: passkeys))
            let alerts = Alerts()
            libraries.implementAction("ui.info") { args, _ in alerts.messages.append(args[0].text) }
            libraries.implementAction("ui.done") { _, _ in }
            let document = try LoomCompiler.compile(passkeysScreenSource, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            self.runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            self.alertLog = alerts
            runtime.activateSources()
            _ = runtime.flush()
        }

        var canCreate: Bool { runtime.value(of: "createEnabled") == .bool(true) }
        var ids: [String] {
            (runtime.value(of: "items")?.asList ?? []).compactMap { item in
                guard case let .record(fields) = item else { return nil }
                return fields["id"]?.asString
            }
        }

        func create() {
            runtime.handle("primary")
            _ = runtime.flush()
        }

        func close() {
            runtime.handle("close")
            _ = runtime.flush()
        }
    }

    private func present(_ screen: Screen) throws -> ASAuthorizationController {
        screen.create()
        screen.context.engine.auth.registrations.last?.respond(options)
        return try XCTUnwrap(ASAuthorizationController.presented.last)
    }

    func testRepeatedClicksStartOneFlowAndCancelAllowsRetry() throws {
        let screen = try Screen()
        let authorization = try present(screen)
        screen.create()
        XCTAssertEqual(screen.context.engine.auth.registrations.count, 1)
        XCTAssertFalse(screen.canCreate)
        authorization.fail(.canceled)
        XCTAssertEqual(screen.alerts.count, 0)
        XCTAssertTrue(screen.canCreate)
        screen.create()
        XCTAssertEqual(screen.context.engine.auth.registrations.count, 2)
    }

    func testMissingOptionsReportsFailureAndAllowsRetry() throws {
        let screen = try Screen()
        screen.create()
        screen.context.engine.auth.registrations[0].respond(nil)
        XCTAssertEqual(screen.alerts, ["UnknownError"])
        XCTAssertTrue(screen.canCreate)
        screen.create()
        XCTAssertEqual(screen.context.engine.auth.registrations.count, 2)
    }

    func testMalformedOptionsReportFailureWithoutPresentingAuthorization() throws {
        for data in ["not-json", "{}", options.replacingOccurrences(of: "AAE-", with: "?")] {
            let screen = try Screen()
            screen.create()
            screen.context.engine.auth.registrations[0].respond(data)
            XCTAssertEqual(screen.alerts, ["UnknownError"])
            XCTAssertTrue(ASAuthorizationController.presented.isEmpty)
            XCTAssertTrue(screen.canCreate)
        }
    }

    func testSystemFailureReportsErrorAndAllowsRetry() throws {
        let screen = try Screen()
        let authorization = try present(screen)
        authorization.fail(.unknown)
        XCTAssertEqual(screen.alerts, ["UnknownError"])
        XCTAssertTrue(screen.canCreate)
        screen.create()
        XCTAssertEqual(screen.context.engine.auth.registrations.count, 2)
    }

    func testMissingAttestationReportsErrorWithoutSaving() throws {
        let screen = try Screen()
        let authorization = try present(screen)
        let credential = ASAuthorizationPlatformPublicKeyCredentialRegistration()
        credential.rawAttestationObject = nil
        authorization.succeed(credential)
        XCTAssertEqual(screen.alerts, ["UnknownError"])
        XCTAssertTrue(screen.context.engine.auth.creations.isEmpty)
        XCTAssertTrue(screen.canCreate)
    }

    func testServerRegistrationFailureReportsErrorWithoutAddingPasskey() throws {
        let screen = try Screen()
        let authorization = try present(screen)
        authorization.succeed()
        screen.create()
        XCTAssertEqual(screen.context.engine.auth.registrations.count, 1)
        screen.context.engine.auth.creations[0].respond(nil)
        XCTAssertEqual(screen.alerts, ["UnknownError"])
        XCTAssertTrue(screen.ids.isEmpty)
        XCTAssertTrue(screen.canCreate)
    }

    func testSuccessfulRegistrationForwardsCredentialAndKeepsIdsUnique() throws {
        let screen = try Screen(passkeys: [TelegramPasskey(id: "existing")])
        let authorization = try present(screen)
        let request = try XCTUnwrap(authorization.requests.first)
        XCTAssertEqual(request.relyingParty, "example.test")
        XCTAssertEqual(request.challenge, Data([0, 1, 62]))
        XCTAssertEqual(request.userID, Data([0, 1, 63]))
        XCTAssertEqual(request.name, "Test")
        authorization.succeed()
        let credential = try XCTUnwrap(screen.context.engine.auth.credentials.first)
        XCTAssertEqual(credential.0, "-_8")
        XCTAssertEqual(credential.1, "{}")
        XCTAssertEqual(credential.2, Data([1, 2, 3]))
        screen.context.engine.auth.creations[0].respond(TelegramPasskey(id: "existing"))
        XCTAssertEqual(screen.ids, ["existing"])
        XCTAssertEqual(screen.alerts.count, 0)
        XCTAssertTrue(screen.canCreate)
    }

    func testLoweredAccountLimitPreventsAnotherRegistration() throws {
        let screen = try Screen(passkeys: [TelegramPasskey(id: "one"), TelegramPasskey(id: "two")])
        screen.context.appConfiguration.limit = 1
        screen.create()
        XCTAssertEqual(screen.alerts, ["Passkeys.MaxLimitReached"])
        XCTAssertTrue(screen.context.engine.auth.registrations.isEmpty)
    }

    func testClosingBeforeOptionsCancelsRequestAndPreventsLateSheet() throws {
        let screen = try Screen()
        screen.create()
        screen.close()
        XCTAssertTrue(screen.context.engine.auth.registrations[0].disposed)
        screen.context.engine.auth.registrations[0].respond(options)
        XCTAssertTrue(ASAuthorizationController.presented.isEmpty)
    }

    func testClosingDuringAuthorizationCancelsAndIgnoresLateCredential() throws {
        let screen = try Screen()
        let authorization = try present(screen)
        screen.close()
        if #available(macOS 13.0, *) { XCTAssertTrue(authorization.cancelled) }
        authorization.succeed()
        XCTAssertTrue(screen.context.engine.auth.creations.isEmpty)
        XCTAssertEqual(screen.alerts.count, 0)
    }

    func testClosingDuringSaveCancelsAndIgnoresLateResult() throws {
        let screen = try Screen()
        let authorization = try present(screen)
        authorization.succeed()
        screen.close()
        XCTAssertTrue(screen.context.engine.auth.creations[0].disposed)
        screen.context.engine.auth.creations[0].respond(TelegramPasskey(id: "late"))
        XCTAssertTrue(screen.ids.isEmpty)
    }
}
