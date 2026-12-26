import ApiCredentials
import Foundation
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramHelpers
import TelegramTheme
import TelegramUtils
import ThemeSettings

extension AuthTransferExportedToken: @retroactive Equatable {
    public static func == (lhs: AuthTransferExportedToken, rhs: AuthTransferExportedToken) -> Bool {
        lhs.value == rhs.value && lhs.validUntil == rhs.validUntil
    }
}

extension ExportAuthTransferTokenResult: @retroactive Equatable {
    public static func == (lhs: ExportAuthTransferTokenResult, rhs: ExportAuthTransferTokenResult) -> Bool {
        switch (lhs, rhs) {
        case (.changeAccountAndRetry, .changeAccountAndRetry), (.loggedIn, .loggedIn), (.passwordRequested, .passwordRequested):
            return true
        case let (.displayToken(lhsToken), .displayToken(rhsToken)):
            return lhsToken == rhsToken
        default:
            return false
        }
    }
}

final class SignInRequests: LoomAppDataBackend, LoomScreenLibrary {
    private static let languageKey = "Login.ContinueOnLanguage"

    struct PasskeyChallengeData: Equatable {
        let relyingPartyIdentifier: String
        let challengeData: Data
    }

    private struct State: Equatable {
        var state: UnauthorizedAccountStateContents?
        var tokenResult: ExportAuthTransferTokenResult?
        var tokenAvailable = true
        var qrEnabled = true
        var error: String?
        var codeError: AuthorizationCodeVerificationError?
        var emailSetupError: AuthorizationSendEmailCodeError?
        var passwordError: AuthorizationPasswordVerificationError?
        var emailError: PasswordRecoveryError?
        var signError: SignUpError?
        var locked = false
        var resetting = false
        var countries: [Country] = []
        var lockAfterLogin = false
        var passkeyChallengeData: PasskeyChallengeData?
        var passkeyWindowDismissed = false
    }

    struct CodeCountdown {
        private var request: UnauthorizedAccountStateContents?
        private var startedAt: TimeInterval = 0

        mutating func start(for state: UnauthorizedAccountStateContents, now: TimeInterval) -> TimeInterval {
            guard case let .confirmationCodeEntry(_, _, _, timeout, _, _, _, _) = state, timeout != nil else {
                request = nil
                return 0
            }
            if request != state {
                request = state
                startedAt = now
            }
            return startedAt
        }
    }

    let hub = LoomAppDataHub()
    private let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account)]), NoError>
    private let otherAccounts: [(String?, AccountRecordId, Bool)]
    private let switchToAccountHandler: (AccountRecordId) -> Void
    private let steps: AuthStepsHost

    private let subscriptions = DisposableSet()
    private let tokenEventsDisposable = MetaDisposable()
    private let tokenDisposable = MetaDisposable()
    private let exportTokenDisposable = MetaDisposable()
    private let actionDisposable = MetaDisposable()
    private let stepRequestDisposable = MetaDisposable()
    private var passkeyAvailabilityRequested = false

    private let stateView = Promise<PostboxStateView>()
    private var account: UnauthorizedAccount {
        didSet { stateView.set(account.postbox.stateView()) }
    }
    private var engine: TelegramEngineUnauthorized { .init(account: account) }

    private let statePromise = ValuePromise(State(), ignoreRepeated: true)
    private let stateValue = Atomic(value: State())
    private let shellState = ValuePromise<Value>(ignoreRepeated: true)
    private var stepStates: [String: ValuePromise<Value>] = [:]
    private var secrets: [String: LoomSecretField] = [:]

    private var promptId = 0
    private var shell: LoomRecord
    private var switchAccounts: [String: AccountRecordId] = [:]
    private var started = false

    private var errorRevisions: [String: Int] = [:]
    private var phoneRecord: [String: Value] = [:]
    private var phoneNumber = ""
    private var codeReady = false
    private var codeLength = 0
    private var codeLocked = false
    private var codeCountdown = CodeCountdown()
    private var pendingExternalCode = ""
    private var currentCodeType: SentAuthorizationCodeType?
    private var wordStartsWith: String?
    private var passwordHint: String = ""
    private var passwordNumber: String?
    private var qrToken: String?

    init(
        account: UnauthorizedAccount,
        accountManager: AccountManager<TelegramAccountManagerTypes>,
        activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account)]), NoError>,
        otherAccounts: [(String?, AccountRecordId, Bool)],
        switchToAccount: @escaping (AccountRecordId) -> Void,
        steps: AuthStepsHost
    ) {
        self.account = account
        self.accountManager = accountManager
        self.activeAccounts = activeAccounts
        self.otherAccounts = otherAccounts
        self.switchToAccountHandler = switchToAccount
        self.steps = steps
        shell = [
            "stage": "", "locked": false, "hasOtherAccounts": .bool(!otherAccounts.isEmpty),
            "proxyReady": false, "probeFailed": false, "proxyHasServers": false, "proxyEnabled": false, "proxyHasActiveServer": false,
            "proxyConnection": "updating", "languageTitle": "", "languageCode": "", "currentLanguage": "",
            "prompt": ["id": 0, "kind": "", "value": ""],
        ]
        self.stateView.set(account.postbox.stateView())
        for step in ["phone", "code", "password", "email", "emailSetup", "word", "awaitingReset", "signup", "qr"] {
            stepStates[step] = ValuePromise<Value>(.record(["ready": .bool(false)]), ignoreRepeated: true)
        }
        shellState.set(.record(shell))
    }

    deinit { stop() }

    func present(_ native: Any, for call: LoomCall) {}
    func setting(_ key: String) -> LoomAppSetting? { nil }
    func start(_ requestRead: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void { {} }

    func startScoped(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        switch requestRead.fields {
        case .authState:
            startIfNeeded()
            let sub = (shellState.get() |> deliverOnMainQueue).start(next: { emit($0) })
            return { [weak self] in
                sub.dispose()
                self?.stop()
            }
        case .authStep(let step):
            guard let promise = stepStates[step] else {
                emit(.null)
                return {}
            }
            if ["code", "password", "email", "word"].contains(step) {
                bindSecret(step: step, call: call)
            }
            let sub = (promise.get() |> deliverOnMainQueue).start(next: { emit($0) })
            return { sub.dispose() }
        default:
            emit(.null)
            return {}
        }
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        switch requestAction.fields {
        case .authOpenProxy:
            steps.openProxy(call: call, network: account.network, accountManager: accountManager)
        case .authRemoveAuth:
            removeAuth()
        case .authCancelLogin:
            cancelLogin()
        case .authSendCode(let inputPhoneNumber):
            sendCode(inputPhoneNumber)
        case .authSwitchToAccount(let inputAccountId):
            if let accountId = switchAccounts[inputAccountId] {
                removeAuthAndSwitch(to: accountId)
            }
        case .authPerformAccountReset:
            performAccountResetAction()
        case .authRequestReset:
            publishPrompt("resetAccount")
        case .authSubmitEmail(let inputEmail):
            submitEmailSetup(inputEmail)
        case .authClearError(let inputStep):
            clearError(step: inputStep)
        case .authSubmitSecret(let inputStep):
            secrets[inputStep]?.submit()
        case .authClearSecret(let inputStep):
            secrets[inputStep]?.clear()
        case .authCheckWord:
            checkWordPrefix()
        case .authRequestEmailReset:
            publishPrompt("emailReset")
        case .authForgotPassword(let inputEvent, let inputReset):
            handleForgotPassword(event: inputEvent, reset: inputReset, call: call)
        case .authChangeNumber:
            stepRequestDisposable.set(nil)
            updateState { $0.locked = false; $0.codeError = nil }
            resetAccountToEmpty()
        case .authResendCode:
            publishPrompt("smsAppError")
        case .authCancelQr:
            tokenDisposable.set(nil)
            let tokenMissing = qrToken == nil
            updateState {
                $0.tokenAvailable = false
                if tokenMissing { $0.tokenResult = nil }
            }
        case .authUseQr:
            updateState {
                $0.tokenAvailable = true
                $0.tokenResult = nil
            }
        case .authPasskey:
            triggerPasskeyLogin()
        case .authSubmitPhone(let inputNumber):
            publishPrompt("confirmPhone", value: inputNumber)
        case .authSubmitSignup(let inputFirstName, let inputLastName, let photo):
            submitSignup(firstName: inputFirstName, lastName: inputLastName, photo: photo.isEmpty ? nil : photo)
        case .authPickSignupPhoto(let inputEvent):
            steps.signupPhotos.pick(event: inputEvent, call: call)
        case .authRemoveSignupPhoto:
            steps.signupPhotos.clear()
        default:
            break
        }
    }

    func write(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard case let .authApplyLanguage(code) = requestWrite.fields, !code.isEmpty else {
            return call.fail(.string("language"))
        }
        let disposable = (engine.localization.downloadAndApplyLocalization(accountManager: accountManager, languageCode: code) |> deliverOnMainQueue).start(error: { _ in
            call.fail(.string("failed"))
        }, completed: {
            call.reply(.bool(true))
        })
        call.onCancel { disposable.dispose() }
    }

    func applyExternalLoginCode(_ code: String) {
        guard codeReady else { return }
        let digits = code.filter { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count == codeLength else { return }
        guard let secret = secrets["code"], secret.isAttached else {
            pendingExternalCode = digits
            return
        }
        secret.fill(digits, submits: !codeLocked)
    }

    private func bindSecret(step: String, call: LoomCall) {
        guard let secret = (call.origin as? LoomView)?.secretField("auth.\(step)") else { return }
        secret.onSubmit = { [weak self] in self?.submitSecret($0, step: step) }
        secrets[step] = secret
        guard step == "code" else { return }
        secret.onAttach = { [weak self] in
            DispatchQueue.main.async { self?.flushPendingExternalCode() }
        }
        flushPendingExternalCode()
    }

    private func flushPendingExternalCode() {
        guard !pendingExternalCode.isEmpty, let secret = secrets["code"], secret.isAttached else { return }
        let digits = pendingExternalCode
        pendingExternalCode = ""
        guard digits.count == codeLength else { return }
        secret.fill(digits, submits: !codeLocked)
    }

    func submitSecret(_ value: String, step: String) {
        switch step {
        case "code":
            submitCodeEntry(value)
        case "password":
            guard !stateValue.with({ $0.locked }), !value.isEmpty else { return }
            submitPassword(value)
        case "email":
            submitEmailRecovery(value)
        case "word":
            guard !stateValue.with({ $0.locked }), !value.isEmpty else { return }
            submitAuthorizationCode(.phoneCode(value))
        default:
            break
        }
    }

    private func stop() {
        for item in [subscriptions, tokenEventsDisposable, tokenDisposable, exportTokenDisposable, actionDisposable, stepRequestDisposable] as [Disposable] {
            item.dispose()
        }
    }

    private func startIfNeeded() {
        guard !started else { return }
        started = true
        if otherAccounts.isEmpty {
            _ = updateThemeInteractivetly(accountManager: accountManager, f: { $0.withUpdatedBubbled(true) }).start()
        }
        let engine = self.engine
        let accountManager = self.accountManager
        let getCountries = appearanceSignal |> map { $0.language.baseLanguageCode } |> mapToSignal { langCode in
            engine.localization.getCountriesList(accountManager: accountManager, langCode: langCode)
        }
        let signal = combineLatest(queue: .mainQueue(), stateView.get(), unauthorizedConfiguration(accountManager: accountManager) |> take(1), getCountries)
        let account = self.account
        subscriptions.add(signal.start(next: { [weak self] view, configuration, countries in
            let value = view.state as? UnauthorizedAccountState ?? UnauthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, contents: .empty)
            self?.updateState {
                $0.state = value.contents
                $0.qrEnabled = configuration.qr != .disabled
                $0.countries = countries
            }
        }))
        subscriptions.add((statePromise.get() |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.applyState(state)
        }))
        if otherAccounts.isEmpty {
            subscriptions.add((engine.localization.currentlySuggestedLocalization(extractKeys: [Self.languageKey]) |> deliverOnMainQueue).start(next: { [weak self] info in
                guard let self, let info else { return }
                self.updateShell([
                    "currentLanguage": .string(appCurrentLanguage.baseLanguageCode),
                    "languageTitle": .string(Self.localizedKey(Self.languageKey, in: info)),
                    "languageCode": .string(info.languageCode),
                ])
            }))
        }
        let proxySignal = accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { view in
            view.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings
        }
        subscriptions.add(combineLatest(proxySignal |> deliverOnMainQueue, account.network.connectionStatus |> deliverOnMainQueue).start(next: { [weak self] pref, connection in
            self?.updateShell([
                "proxyReady": true,
                "proxyHasServers": .bool(!pref.servers.isEmpty),
                "proxyEnabled": .bool(pref.enabled),
                "proxyHasActiveServer": .bool(pref.effectiveActiveServer != nil),
                "proxyConnection": .string(Self.connectionKind(connection)),
            ])
        }))
        let delaySignal = engine.auth.test() |> take(1) |> timeout(10, queue: .mainQueue(), alternate: .fail("timeout")) |> deliverOnMainQueue
        subscriptions.add(delaySignal.start(error: { [weak self] _ in
            self?.updateShell(["probeFailed": true])
        }))
    }

    private static func connectionKind(_ status: ConnectionStatus) -> String {
        switch status {
        case .connecting: return "connecting"
        case .online: return "online"
        case .waitingForNetwork: return "waitingForNetwork"
        default: return "updating"
        }
    }

    private func updateState(_ f: (inout State) -> Void) {
        statePromise.set(stateValue.modify { current in
            var next = current
            f(&next)
            return next
        })
    }

    private func publishPrompt(_ kind: String, value: String = "") {
        promptId += 1
        updateShell(["prompt": ["id": .int(promptId), "kind": .string(kind), "value": .string(value)]])
    }

    private static func localizedKey(_ key: String, in info: SuggestedLocalizationInfo) -> String {
        for entry in info.extractedEntries {
            if case let .string(entryKey, value) = entry, entryKey == key {
                return value
            }
        }
        return NSLocalizedString(key, comment: "")
    }

    private func updateShell(_ changes: LoomRecord) {
        shell = shell.merging(changes)
        shellState.set(.record(shell))
    }

    private func nextErrorRevision(_ step: String, hasError: Bool) -> Int {
        if hasError { errorRevisions[step, default: 0] += 1 }
        return errorRevisions[step, default: 0]
    }

    private func prefillPhone(_ number: String) {
        phoneNumber = number
        guard !phoneRecord.isEmpty else { return }
        phoneRecord["external"] = .string(number)
        stepStates["phone"]?.set(.record(phoneRecord))
    }

    private func clearError(step: String) {
        switch step {
        case "phone": updateState { $0.error = nil }
        case "signup": updateState { $0.signError = nil }
        case "emailSetup": updateState { $0.emailSetupError = nil }
        case "email": updateState { $0.emailError = nil }
        case "password": if !stateValue.with({ $0.locked }) { updateState { $0.locked = false; $0.passwordError = nil } }
        case "code", "word": updateState { $0.codeError = nil }
        default: break
        }
    }

    private func checkWordPrefix() {
        let word = secrets["word"]?.text ?? ""
        if let startsWith = wordStartsWith, !startsWith.isEmpty, !word.isEmpty, !word.hasPrefix(startsWith) {
            updateState { $0.codeError = .invalidCode }
        } else {
            updateState { $0.codeError = nil }
        }
    }

    private func submitEmailSetup(_ email: String) {
        updateState { $0.locked = true }
        _ = (sendLoginEmailCode(account: account, email: email) |> deliverOnMainQueue).start(error: { [weak self] error in
            self?.updateState { $0.locked = false; $0.emailSetupError = error }
        }, completed: { [weak self] in
            self?.updateState { $0.locked = false; $0.emailSetupError = nil }
        })
    }

    private func submitCodeEntry(_ code: String) {
        if case let .email(_, _, _, _, _, setup)? = currentCodeType, setup {
            updateState { $0.locked = true }
            stepRequestDisposable.set((verifyLoginEmailSetup(account: account, code: .emailCode(code)) |> deliverOnMainQueue).start(error: { [weak self] error in
                self?.updateState {
                    switch error {
                    case .invalidCode: $0.codeError = .invalidCode
                    case .limitExceeded: $0.codeError = .limitExceeded
                    case .codeExpired: $0.codeError = .codeExpired
                    case .invalidEmailToken: $0.codeError = .invalidEmailToken
                    case .emailNotAllowed: $0.codeError = .invalidEmailAddress
                    case .generic, .timeout: $0.codeError = .generic
                    }
                    $0.locked = false
                }
            }, completed: { [weak self] in
                self?.updateState { $0.locked = false; $0.codeError = nil; $0.lockAfterLogin = false }
            }))
            return
        }
        let authorizationCode: AuthorizationCode = if case .email? = currentCodeType { .emailVerification(.emailCode(code)) } else { .phoneCode(code) }
        submitAuthorizationCode(authorizationCode)
    }

    private func submitPassword(_ password: String) {
        updateState { $0.locked = true; $0.error = nil }
        let signal = authorizeWithPassword(accountManager: accountManager, account: account, password: password, syncContacts: false) |> deliverOnMainQueue
        stepRequestDisposable.set(signal.start(next: { [weak self] _ in
            self?.updateState { $0.locked = false; $0.lockAfterLogin = true; $0.passwordError = nil }
        }, error: { [weak self] error in
            self?.updateState { $0.locked = false; $0.lockAfterLogin = false; $0.passwordError = error }
        }))
    }

    private func handleForgotPassword(event: String, reset: Bool, call: LoomCall) {
        if reset {
            publishPrompt("resetAccount")
            return
        }
        let hint = passwordHint
        let number = passwordNumber
        updateState { $0.locked = true }
        _ = (engine.auth.requestTwoStepVerificationPasswordRecoveryCode() |> deliverOnMainQueue).start(next: { [weak self] pattern in
            self?.updateState {
                $0.locked = false
                $0.state = .passwordRecovery(hint: hint, number: number, code: nil, emailPattern: pattern, syncContacts: false)
            }
        }, error: { [weak self] error in
            if case .limitExceeded = error {
                self?.updateState { $0.locked = false; $0.passwordError = .limitExceeded }
                return
            }
            self?.publishPrompt("recoveryMailFailed")
            self?.updateState { $0.locked = false }
            if !event.isEmpty { call.send(event, []) }
        })
    }

    private func submitEmailRecovery(_ code: String) {
        let engine = self.engine
        let accountManager = self.accountManager
        updateState { $0.locked = true; $0.emailError = nil }
        _ = engine.auth.performPasswordRecovery(code: code, updatedPassword: .none).start(next: { [weak self] data in
            _ = (loginWithRecoveredAccountData(accountManager: accountManager, account: engine.account, recoveredAccountData: data, syncContacts: false) |> deliverOnMainQueue).start(completed: {
                self?.updateState { $0.locked = false }
            })
        }, error: { [weak self] error in
            self?.updateState { $0.locked = false; $0.emailError = error }
        })
    }

    private func submitSignup(firstName: String, lastName: String, photo: String?) {
        guard !stateValue.with({ $0.locked }) else { return }
        let photoData = photo.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
        updateState { $0.locked = true }
        let signal = signUpWithName(accountManager: accountManager, account: account, firstName: firstName, lastName: lastName, avatarData: photoData, avatarVideo: nil, videoStartTimestamp: nil, forcedPasswordSetupNotice: { _ in nil }, simCheckRequiredNotice: { nil }) |> deliverOnMainQueue
        stepRequestDisposable.set(signal.start(error: { [weak self] error in
            self?.updateState { $0.signError = error; $0.locked = false }
        }, completed: { [weak self] in
            self?.updateState { $0.signError = nil; $0.locked = false; $0.lockAfterLogin = true }
        }))
    }

    private func resetAccountToEmpty(_ targetAccount: UnauthorizedAccount? = nil) {
        let target = targetAccount ?? account
        _ = target.postbox.transaction { transaction in
            transaction.setState(UnauthorizedAccountState(isTestingEnvironment: target.testingEnvironment, masterDatacenterId: target.masterDatacenterId, contents: .empty))
        }.start()
    }

    private func removeAuthAndSwitch(to accountId: AccountRecordId) {
        let switchAccount = switchToAccountHandler
        _ = (accountManager.transaction { $0.removeAuth() } |> deliverOnMainQueue).start(completed: {
            switchAccount(accountId)
        })
    }

    private func removeAuth() {
        stepRequestDisposable.set(nil)
        actionDisposable.set(nil)
        tokenDisposable.set(nil)
        _ = accountManager.transaction { $0.removeAuth() }.start()
    }

    private func cancelLogin() {
        stepRequestDisposable.set(nil)
        actionDisposable.set(nil)
        tokenDisposable.set(nil)
        updateState {
            $0 = State(state: .empty, tokenAvailable: false, qrEnabled: false, resetting: $0.resetting, countries: $0.countries,
                       lockAfterLogin: $0.lockAfterLogin, passkeyChallengeData: $0.passkeyChallengeData, passkeyWindowDismissed: $0.passkeyWindowDismissed)
        }
        resetAccountToEmpty()
    }

    private func performAccountResetAction() {
        guard !stateValue.with({ $0.resetting }) else { return }
        updateState { $0.locked = true; $0.resetting = true }
        _ = (performAccountReset(account: account) |> deliverOnMainQueue).start(error: { [weak self] error in
            self?.updateState { $0.locked = false; $0.resetting = false }
            self?.publishPrompt("refused", value: String(describing: error))
        }, completed: { [weak self] in
            self?.updateState { $0.locked = false; $0.resetting = false }
        })
    }

    private func refreshToken() {
        guard stateValue.with({ $0.tokenAvailable && $0.qrEnabled && !$0.lockAfterLogin }) else { return }
        let accountManager = self.accountManager
        let tokenSignal: Signal<ExportAuthTransferTokenResult, ExportAuthTransferTokenError> = activeAccounts |> castError(ExportAuthTransferTokenError.self) |> take(1) |> deliverOnMainQueue |> mapToSignal { [weak self] accounts in
            guard let engine = self?.engine else { return .complete() }
            return engine.auth.exportAuthTransferToken(accountManager: accountManager, otherAccountUserIds: accounts.accounts.map { $0.1.peerId.id }, syncContacts: false)
        }
        let request = MetaDisposable()
        tokenDisposable.set(request)
        request.set((tokenSignal |> deliverOnMainQueue).start(next: { [weak self] result in
            self?.updateState { $0.tokenResult = result }
        }, error: { [weak self] _ in
            self?.updateState { $0.tokenResult = nil }
        }))
    }

    private func observeLoginTokenEvents(on target: UnauthorizedAccount) {
        tokenEventsDisposable.set((target.updateLoginTokenEvents |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.refreshToken()
        }))
    }

    private func passkeyAvailable(in state: State) -> Bool {
        state.passkeyChallengeData != nil && state.passkeyWindowDismissed
    }

    private func triggerPasskeyLogin() {
        if let challengeData = stateValue.with({ $0.passkeyChallengeData }) {
            performPasskeyLogin(challengeData: challengeData)
        }
    }

    private func updateTokenStep(_ token: AuthTransferExportedToken?, state: State) {
        qrToken = token?.value.base64EncodedString()
        stepStates["qr"]?.set(.record([
            "ready": true,
            "token": qrToken.map(Value.string) ?? .null,
            "updatedAt": .double(ProcessInfo.processInfo.systemUptime),
            "passkeyAvailable": .bool(passkeyAvailable(in: state)),
        ]))
    }

    private func submitAuthorizationCode(_ code: AuthorizationCode) {
        let account = self.account
        updateState { $0.locked = true }
        let signal = authorizeWithCode(accountManager: accountManager, account: account, code: code, termsOfService: nil, forcedPasswordSetupNotice: { _ in nil }) |> deliverOnMainQueue
        stepRequestDisposable.set(signal.start(next: { [weak self] value in
            self?.updateState {
                $0.locked = false
                $0.codeError = nil
                $0.lockAfterLogin = false
            }
            if case let .signUp(data) = value {
                _ = beginSignUp(account: account, data: data).start()
            }
        }, error: { [weak self] error in
            guard let self else { return }
            self.updateState {
                if case .codeExpired = error {
                    $0.codeError = nil
                    $0.error = "codeExpired"
                } else {
                    $0.codeError = error
                    $0.error = nil
                }
                $0.locked = false
            }
            if case .codeExpired = error {
                self.resetAccountToEmpty(account)
            }
        }))
    }

    private func applyState(_ state: State) {
        var stage: String?
        exportTokenDisposable.set(nil)
        tokenEventsDisposable.set(nil)

        let currentState: UnauthorizedAccountStateContents = state.state ?? .empty
        let countdownStart = codeCountdown.start(for: currentState, now: Date().timeIntervalSince1970)
        if state.lockAfterLogin { return }

        if state.tokenAvailable, state.qrEnabled {
            if let token = state.tokenResult {
                switch token {
                case let .displayToken(token):
                    stage = "displayToken"
                    updateTokenStep(token, state: state)
                    checkPasskeyAvailabilityIfNeeded(in: state)
                    let timeout = min(max(5, token.validUntil - Int32(account.network.globalTime)), 30)
                    exportTokenDisposable.set((Signal<Never, NoError>.complete() |> delay(Double(timeout), queue: .mainQueue())).start(completed: { [weak self] in
                        self?.refreshToken()
                    }))
                    observeLoginTokenEvents(on: account)
                case let .changeAccountAndRetry(nextAccount):
                    stage = "changeAccountAndRetry"
                    exportTokenDisposable.set(nil)
                    account = nextAccount
                    refreshToken()
                    observeLoginTokenEvents(on: nextAccount)
                case let .passwordRequested(nextAccount):
                    account = nextAccount
                    exportTokenDisposable.set(nil)
                    tokenEventsDisposable.set(nil)
                    stage = "passwordRequested"
                    updateState {
                        $0.tokenResult = nil
                        $0.tokenAvailable = false
                    }
                case .loggedIn:
                    exportTokenDisposable.set(nil)
                    tokenEventsDisposable.set(nil)
                }
            } else {
                stage = "requestToken"
                updateTokenStep(nil, state: state)
            }
            if state.tokenResult == nil {
                refreshToken()
            }
        } else {
            switch currentState {
            case .phoneEntry, .empty:
                stage = "phoneEntry"
                let entry: Value = if case let .phoneEntry(countryCode, number) = currentState { .record(["code": .int(Int(countryCode)), "number": .string(number)]) } else { .null }
                phoneRecord = [
                    "ready": .bool(true),
                    "locked": .bool(state.locked),
                    "error": .string(state.error ?? ""),
                    "qrEnabled": .bool(state.qrEnabled),
                    "passkeyAvailable": .bool(passkeyAvailable(in: state)),
                    "appName": .string(appName),
                    "countries": steps.countryValues(state.countries),
                    "region": .string(SystemLanguage.formats.regionCode ?? "US"),
                    "entry": entry,
                    "external": .string(phoneNumber),
                ]
                stepStates["phone"]?.set(.record(phoneRecord))
                checkPasskeyAvailabilityIfNeeded(in: state)

            case let .confirmationCodeEntry(number, type, _, timeout, nextType, _, _, _):
                prefillPhone(number)
                currentCodeType = type
                switch type {
                case .emailSetupRequired:
                    stage = "emailSetupRequired"
                    let rev = nextErrorRevision("emailSetup", hasError: state.emailSetupError != nil)
                    stepStates["emailSetup"]?.set(.record([
                        "ready": .bool(true),
                        "locked": .bool(state.locked),
                        "error": .string(state.emailSetupError.map(String.init(describing:)) ?? ""),
                        "errorRevision": .int(rev),
                    ]))
                case .word, .phrase:
                    stage = "wordOrPhrase"
                    let (kind, startsWith): (String?, String?) = switch type {
                    case let .phrase(value): ("phrase", value)
                    case let .word(value): ("word", value)
                    default: (nil, nil)
                    }
                    wordStartsWith = startsWith
                    let rev = nextErrorRevision("word", hasError: state.codeError != nil)
                    stepStates["word"]?.set(.record([
                        "ready": .bool(true),
                        "locked": .bool(state.locked),
                        "error": .string(state.codeError.map(String.init(describing:)) ?? ""),
                        "errorRevision": .int(rev),
                        "kind": kind.map(Value.string) ?? .null,
                        "startsWith": startsWith.map(Value.string) ?? .null,
                        "number": .string(number),
                    ]))
                default:
                    stage = "confirmationCodeEntry"
                    let (kind, length, emailPattern, fragmentUrl): (String, Int32?, String?, String?) = switch type {
                    case let .otherSession(value): ("otherSession", value, nil, nil)
                    case let .sms(value): ("sms", value, nil, nil)
                    case let .firebase(_, value): ("firebase", value, nil, nil)
                    case let .call(value): ("call", value, nil, nil)
                    case let .missedCall(_, value): ("missedCall", value, nil, nil)
                    case let .fragment(url, value): ("fragment", value, nil, url)
                    case let .email(pattern, value, _, _, _, _): ("email", value, pattern, nil)
                    case .flashCall: ("flashCall", nil, nil, nil)
                    case .emailSetupRequired: ("emailSetupRequired", nil, nil, nil)
                    case .word: ("word", nil, nil, nil)
                    case .phrase: ("phrase", nil, nil, nil)
                    }
                    let rev = nextErrorRevision("code", hasError: state.codeError != nil)
                    codeReady = true
                    codeLength = Int(length ?? 0)
                    codeLocked = state.locked
                    stepStates["code"]?.set(.record([
                        "ready": .bool(true),
                        "locked": .bool(state.locked),
                        "error": state.codeError.map { .string(String(describing: $0)) } ?? .null,
                        "errorRevision": .int(rev),
                        "kind": .string(kind),
                        "length": length.map { .int(Int($0)) } ?? .null,
                        "number": .string(formatPhoneNumber(number)),
                        "emailPattern": emailPattern.map(Value.string) ?? .null,
                        "fragmentUrl": fragmentUrl.map(Value.string) ?? .null,
                        "nextType": nextType.map { .string(String(describing: $0)) } ?? .null,
                        "countdownStart": .double(countdownStart),
                        "timeout": timeout.map { .int(Int($0)) } ?? .null,
                    ]))
                }

            case let .passwordEntry(hint, number, _, _, _):
                stage = "passwordEntry"
                passwordHint = hint
                passwordNumber = number
                if let number { prefillPhone(number) }
                let rev = nextErrorRevision("password", hasError: state.passwordError != nil)
                stepStates["password"]?.set(.record([
                    "ready": .bool(true),
                    "locked": .bool(state.locked),
                    "resetting": .bool(state.resetting),
                    "error": state.passwordError.map { .string(String(describing: $0)) } ?? .null,
                    "errorRevision": .int(rev),
                    "hint": .string(hint),
                ]))

            case let .awaitingAccountReset(protectedUntil, number, _):
                stage = "awaitingAccountReset"
                stepStates["awaitingReset"]?.set(.record([
                    "ready": .bool(true),
                    "protectedUntil": .int(Int(protectedUntil)),
                    "number": .string(formatPhoneNumber(number ?? "")),
                    "resetting": .bool(state.resetting),
                ]))

            case let .passwordRecovery(_, _, _, pattern, _):
                stage = "passwordRecovery"
                let rev = nextErrorRevision("email", hasError: state.emailError != nil)
                stepStates["email"]?.set(.record([
                    "ready": .bool(true),
                    "locked": .bool(state.locked),
                    "error": state.emailError.map { .string(String(describing: $0)) } ?? .null,
                    "errorRevision": .int(rev),
                    "pattern": .string(pattern),
                ]))

            case .signUp:
                stage = "signUp"
                stepStates["signup"]?.set(.record([
                    "ready": .bool(true),
                    "locked": .bool(state.locked),
                    "error": state.signError.map { .string(String(describing: $0)) } ?? .null,
                ]))

            case .payment:
                let account = self.account
                _ = (account.postbox.transaction { transaction -> Bool in
                    guard let state = transaction.getState() as? UnauthorizedAccountState, case .payment = state.contents else { return false }
                    transaction.setState(UnauthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, contents: .empty))
                    return true
                } |> deliverOnMainQueue).start(next: { [weak self] didReset in
                    if didReset { self?.publishPrompt("smsFee") }
                })
            }
        }

        guard let stage else { return }
        updateShell(["stage": .string(stage), "locked": .bool(state.locked)])
    }

    private func sendCode(_ phoneNumber: String) {
        let logInNumber = formatPhoneNumber(phoneNumber)
        for case let (number?, accountId, isTestingEnvironment) in otherAccounts {
            guard isTestingEnvironment == account.testingEnvironment && formatPhoneNumber(number) == logInNumber else { continue }
            let key = "switch-\(promptId + 1)"
            switchAccounts[key] = accountId
            publishPrompt("alreadyAuthorized", value: key)
            return
        }
        stepRequestDisposable.set(nil)
        updateState { $0.locked = true }
        let signal = sendAuthorizationCode(accountManager: accountManager, account: account, phoneNumber: phoneNumber, apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash, pushNotificationConfiguration: nil, firebaseSecretStream: .never(), syncContacts: false, forcedPasswordSetupNotice: { _ in nil })
            |> timeout(20, queue: Queue.mainQueue(), alternate: .fail(.timeout))
            |> deliverOnMainQueue

        actionDisposable.set(signal.start(next: { [weak self] result in
            self?.updateState {
                $0.error = nil
                $0.codeError = nil
                $0.emailSetupError = nil
                $0.locked = false
            }
            if case let .sentCode(nextAccount) = result { self?.account = nextAccount }
        }, error: { [weak self] in self?.receiveSendCodeError($0, phoneNumber: phoneNumber) }))
        _ = engine.localization.markSuggestedLocalizationAsSeenInteractively(languageCode: SystemLanguage.current.code).start()
    }

    func receiveSendCodeError(_ error: AuthorizationCodeRequestError, phoneNumber: String) {
        guard case .timeout = error else { return updateState { $0.error = Self.requestErrorName(error); $0.locked = false } }
        updateState { $0.error = nil; $0.locked = false }
        publishPrompt("connectionError", value: phoneNumber)
    }

    private func parsePasskeyData(_ passkeyDataString: String) -> PasskeyChallengeData? {
        guard let passkeyData = passkeyDataString.data(using: .utf8),
              let params = try? JSONSerialization.jsonObject(with: passkeyData) as? [String: Any],
              let pkDict = params["publicKey"] as? [String: Any],
              let relyingPartyIdentifier = pkDict["rpId"] as? String,
              let challengeBase64 = pkDict["challenge"] as? String else {
            return nil
        }
        var padded = challengeBase64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while padded.count % 4 != 0 { padded.append("=") }
        guard let challengeData = Data(base64Encoded: padded) else { return nil }
        return PasskeyChallengeData(relyingPartyIdentifier: relyingPartyIdentifier, challengeData: challengeData)
    }

    private func checkPasskeyAvailabilityIfNeeded(in state: State) {
        #if APP_STORE || os(Linux) || os(Android) || os(Windows)
        guard #available(macOS 12.0, *), state.passkeyChallengeData == nil, !passkeyAvailabilityRequested else { return }
        passkeyAvailabilityRequested = true
        subscriptions.add((engine.auth.requestPasskeyLoginData(apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash) |> deliverOnMainQueue).start(next: { [weak self] in self?.receivePasskeyData($0) }))
        #endif
    }

    func receivePasskeyData(_ passkeyDataString: String?) {
        let challengeData = passkeyDataString.flatMap { parsePasskeyData($0) }
        updateState { $0.passkeyChallengeData = challengeData }
        #if os(Linux) || os(Android) || os(Windows)
        updateState { $0.passkeyWindowDismissed = Platform.current.passkeys.isAvailable }
        #else
        if let challengeData { performPasskeyLogin(challengeData: challengeData) }
        #endif
    }

    private func performPasskeyLogin(challengeData: PasskeyChallengeData) {
        Platform.current.passkeys.assert(relyingParty: challengeData.relyingPartyIdentifier, challenge: challengeData.challengeData, anchor: steps.presentationAnchor) { [weak self] assertion in
            guard let self else { return }
            guard let assertion, let clientData = String(data: assertion.clientDataJSON, encoding: .utf8), let userHandle = String(data: assertion.userID, encoding: .utf8) else {
                if assertion == nil { self.updateState { $0.passkeyWindowDismissed = true } }
                return
            }
            let id = assertion.credentialID.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            self.loginWithPasskey(AuthorizationPasskeyData(id: id, clientData: clientData, authenticatorData: assertion.authenticatorData, signature: assertion.signature, userHandle: userHandle))
        }
    }

    private func loginWithPasskey(_ passkey: AuthorizationPasskeyData) {
        let userHandleComponents = passkey.userHandle.components(separatedBy: ":")
        guard userHandleComponents.count >= 2, let odPeerId = Int64(userHandleComponents[1]) else {
            performPasskeyAuthorization(passkey: passkey)
            return
        }
        actionDisposable.set((activeAccounts |> take(1) |> deliverOnMainQueue).start(next: { [weak self] accounts in
            guard let self else { return }
            if let existingAccount = accounts.accounts.first(where: { $0.1.peerId.id._internalGetInt64Value() == odPeerId }) {
                if accounts.primary?.id == existingAccount.0 {
                    _ = self.accountManager.transaction { $0.removeAuth() }.start()
                } else {
                    self.removeAuthAndSwitch(to: existingAccount.0)
                }
                return
            }
            self.performPasskeyAuthorization(passkey: passkey)
        }))
    }

    private func performPasskeyAuthorization(passkey: AuthorizationPasskeyData) {
        updateState { $0.locked = true }
        let signal = authorizeWithPasskey(
            accountManager: accountManager,
            account: account,
            passkey: passkey,
            foreignDatacenter: nil,
            forcedPasswordSetupNotice: { _ in nil },
            syncContacts: false
        ) |> deliverOnMainQueue

        actionDisposable.set(signal.start(next: { [weak self] result in
            guard let self else { return }
            self.updateState { $0.locked = false; $0.tokenAvailable = false }
            self.account = result.updatedAccount
        }, error: { [weak self] error in
            guard let self else { return }
            self.updateState { $0.locked = false }
            self.publishPrompt("refused", value: String(describing: error))
        }))
    }

    private static func requestErrorName(_ error: AuthorizationCodeRequestError) -> String {
        switch error {
        case .invalidPhoneNumber: return "invalidPhoneNumber"
        case .limitExceeded: return "limitExceeded"
        case .phoneBanned: return "phoneBanned"
        case let .generic(info): return info?.1 == "PHONE_CODE_EXPIRED" ? "codeExpired" : "generic"
        case .phoneLimitExceeded: return "phoneLimitExceeded"
        case .timeout: return "timeout"
        case .appOutdated: return "appOutdated"
        }
    }
}

extension LoomSecretField {
    func fill(_ digits: String, submits: Bool) {
        set(digits)
        focus()
        if submits { submit() }
    }
}
