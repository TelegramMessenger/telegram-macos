import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme

public final class SignIn {
    public let account: UnauthorizedAccount
    public let screen: LoomScreenController
    public let modal: LoomNavigationHost

    private let updates: Disposable
    private let requests: SignInRequests

    public init?(_ request: OpenAccounts.SignInRequest, accounts: OpenAccounts, window: LoomPlatformWindow & PlatformWindow, frame: CGRect, switchToAccount: @escaping (AccountRecordId) -> Void) {
        let host = AuthStepsHost(window: window), manager = accounts.manager
        let opened = accounts.states |> map { (primary: $0.primary, accounts: $0.accounts.map { ($0.0, $0.1) }) }
        let requests = SignInRequests(account: request.account, accountManager: manager, activeAccounts: opened, otherAccounts: request.otherAccounts, switchToAccount: switchToAccount, steps: host)
        guard let environment = InputDataUIHooks.loomEnvironment(theme), let screen = host.makeScreen(environment: environment, backend: requests) else { return nil }
        (account, self.screen, self.requests) = (request.account, screen, requests)
        updates = managedAppConfigurationUpdates(accountManager: manager, network: account.network).start()
        modal = LoomNavigationHost(type(of: screen), screen, window)
        modal._frameRect = frame
        modal.alwaysAnimate = true
        let options = modal.modalOptions
        options.fillsWindow = screen.meta["fullScreen"]?.isTruthy == true
        options.isClosable = screen.meta["closable"]?.isTruthy != false
        options.dynamicBackground = { [weak screen] in (screen?.backdorColor).map { PlatformColor($0) } ?? .clear }
        options.onEscape = { [weak screen] in screen?.handle("escape") == true ? .invoked : .rejected }
        account.shouldBeServiceTaskMaster.set(.single(.now))
    }

    deinit {
        account.shouldBeServiceTaskMaster.set(.single(.never))
        updates.dispose()
    }

    public static func data(for call: LoomCall) -> (any LoomAppDataBackend)? {
        (call.origin as? LoomView).flatMap { LoomScreenController.account(of: $0) as? SignInRequests ?? LoomScreenController.owner(of: $0)?.host() }
    }

    public func applyExternalLoginCode(_ code: String) { requests.applyExternalLoginCode(code) }
}

final class TermsOfServicePage: LoomBoundLibrary, LoomPageBackend {
    private var shown: Set<String> = []

    init?(_: LoomScreenArguments) {}

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("page") { self }
    }

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .termsOfService else { return nil }
        var pinned: TermsOfServiceUpdate?
        return (backend.engine.account.stateManager.termsOfServiceUpdate |> deliverOnMainQueue).start(next: { [weak self] current in
            if pinned == nil, let current {
                pinned = current
                self?.shown.insert(current.id)
            }
            guard let terms = pinned else { return emit(LoomAppDataUpdate(["id": "", "text": "", "entities": .list([]), "age": .null, "active": false])) }
            emit(LoomAppDataUpdate(.record(["id": .string(terms.id), "text": .string(terms.text), "entities": .list(terms.entities.compactMap(Self.entity)),
                "age": .optionalInt(terms.ageConfirmation), "active": .bool(current != nil)])))
        }).dispose
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch write.fields {
        case let .acceptTerms(id):
            guard shown.contains(id) else { call.fail("invalid"); return true }
            backend.complete(call, backend.engine.accountData.acceptTermsOfService(id: id))
        case .declineTerms:
            guard !shown.isEmpty, let accountManager = backend.hooks.context?.sharedContext.accountManager else { call.fail("invalid"); return true }
            let account = backend.engine.account.id
            backend.complete(call, backend.engine.auth.deleteAccount(reason: "GDPR", password: nil) |> afterCompleted {
                _ = logoutFromAccount(id: account, accountManager: accountManager, alreadyLoggedOutRemotely: true).start()
            })
        default:
            return false
        }
        return true
    }

    private static func entity(_ entity: MessageTextEntity) -> Value? {
        let kind: String
        var fields: [String: Value] = ["start": .int(entity.range.lowerBound), "end": .int(entity.range.upperBound)]
        switch entity.type {
        case .Bold: kind = "bold"
        case .Italic: kind = "italic"
        case let .TextUrl(url):
            kind = "url"
            fields["url"] = .string(url)
        case .Mention: kind = "mention"
        default: return nil
        }
        fields["kind"] = .string(kind)
        return .record(fields)
    }
}
