import AuthenticationServices
import Cocoa
import Foundation
import InAppSettings
import Localization
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import ThemeSettings

extension AuthTransferExportedToken: @retroactive Equatable {
    public static func == (lhs: AuthTransferExportedToken, rhs: AuthTransferExportedToken) -> Bool {
        lhs.value == rhs.value && lhs.validUntil == rhs.validUntil
    }
}

extension AuthorizationCodeRequestError: @retroactive Equatable {
    public static func == (lhs: AuthorizationCodeRequestError, rhs: AuthorizationCodeRequestError) -> Bool {
        switch (lhs, rhs) {
        case (.invalidPhoneNumber, .invalidPhoneNumber), (.limitExceeded, .limitExceeded),
             (.phoneLimitExceeded, .phoneLimitExceeded), (.phoneBanned, .phoneBanned),
             (.timeout, .timeout), (.appOutdated, .appOutdated):
            return true
        case let (.generic(lhsInfo), .generic(rhsInfo)):
            return lhsInfo?.0 == rhsInfo?.0 && lhsInfo?.1 == rhsInfo?.1
        default:
            return false
        }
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

public struct LoomAppDataAuthSecret {
    public let text: () -> String
    public let submit: () -> Void
    public let clear: () -> Void
    public let fill: (String, Bool) -> Void
    public let isAttached: () -> Bool

    public init(text: @escaping () -> String, submit: @escaping () -> Void, clear: @escaping () -> Void, fill: @escaping (String, Bool) -> Void, isAttached: @escaping () -> Bool) {
        (self.text, self.submit, self.clear, self.fill, self.isAttached) = (text, submit, clear, fill, isAttached)
    }
}

public struct LoomAppDataAuthPhone {
    public let setCountries: ([Country]) -> Void
    public let setEntry: (Int32, String) -> Void
    public let setExternal: (String) -> Void
    public let setLocked: (Bool) -> Void
    public let selectCountry: (String) -> Void
    public let submit: () -> Void
    public let refresh: () -> Void
    public let state: () -> [String: Value]
    public let onChange: (@escaping () -> Void) -> Void
    public let onSubmit: (@escaping (String) -> Void) -> Void

    public init(
        setCountries: @escaping ([Country]) -> Void,
        setEntry: @escaping (Int32, String) -> Void,
        setExternal: @escaping (String) -> Void,
        setLocked: @escaping (Bool) -> Void,
        selectCountry: @escaping (String) -> Void,
        submit: @escaping () -> Void,
        refresh: @escaping () -> Void,
        state: @escaping () -> [String: Value],
        onChange: @escaping (@escaping () -> Void) -> Void,
        onSubmit: @escaping (@escaping (String) -> Void) -> Void
    ) {
        self.setCountries = setCountries
        self.setEntry = setEntry
        self.setExternal = setExternal
        self.setLocked = setLocked
        self.selectCountry = selectCountry
        self.submit = submit
        self.refresh = refresh
        self.state = state
        self.onChange = onChange
        self.onSubmit = onSubmit
    }
}

public struct LoomAppDataAuthHooks {
    public let apiId: Int32
    public let apiHash: String
    public let appName: String
    public let languageCode: Signal<String, NoError>
    public let currentLanguage: () -> String
    public let formatPhone: (String) -> String
    public let openProxy: (LoomCall, Network) -> Void
    public let pickPhoto: (String, LoomCall) -> Void
    public let removePhoto: () -> Void
    public let presentationAnchor: () -> NSWindow?
    public let bindSecret: (String, LoomCall, @escaping (String) -> Void, @escaping () -> Void) -> LoomAppDataAuthSecret?
    public let phone: LoomAppDataAuthPhone

    public init(
        apiId: Int32,
        apiHash: String,
        appName: String,
        languageCode: Signal<String, NoError>,
        currentLanguage: @escaping () -> String,
        formatPhone: @escaping (String) -> String,
        openProxy: @escaping (LoomCall, Network) -> Void,
        pickPhoto: @escaping (String, LoomCall) -> Void,
        removePhoto: @escaping () -> Void,
        presentationAnchor: @escaping () -> NSWindow?,
        bindSecret: @escaping (String, LoomCall, @escaping (String) -> Void, @escaping () -> Void) -> LoomAppDataAuthSecret?,
        phone: LoomAppDataAuthPhone
    ) {
        self.apiId = apiId
        self.apiHash = apiHash
        self.appName = appName
        self.languageCode = languageCode
        self.currentLanguage = currentLanguage
        self.formatPhone = formatPhone
        self.openProxy = openProxy
        self.pickPhoto = pickPhoto
        self.removePhoto = removePhoto
        self.presentationAnchor = presentationAnchor
        self.bindSecret = bindSecret
        self.phone = phone
    }
}

public final class LoomAppDataAuthBackend: NSObject, LoomAppDataBackend {
    private static let languageKey = "Login.ContinueOnLanguage"

    public struct PasskeyChallengeData: Equatable {
        public let relyingPartyIdentifier: String
        public let challengeData: Data
    }

    public struct State: Equatable {
        public var state: UnauthorizedAccountStateContents?
        public var tokenResult: ExportAuthTransferTokenResult?
        public var tokenAvailable: Bool
        public var qrEnabled: Bool
        public var error: AuthorizationCodeRequestError?
        public var codeError: AuthorizationCodeVerificationError?
        public var emailSetupError: AuthorizationSendEmailCodeError?
        public var passwordError: AuthorizationPasswordVerificationError?
        public var emailError: PasswordRecoveryError?
        public var signError: SignUpError?
        public var locked: Bool = false
        public var resetting: Bool = false
        public var countries: [Country] = []
        public var lockAfterLogin: Bool = false
        public var passkeyChallengeData: PasskeyChallengeData? = nil
        public var passkeyWindowDismissed: Bool = false

        public init(state: UnauthorizedAccountStateContents? = nil, tokenResult: ExportAuthTransferTokenResult? = nil, tokenAvailable: Bool, qrEnabled: Bool) {
            self.state = state
            self.tokenResult = tokenResult
            self.tokenAvailable = tokenAvailable
            self.qrEnabled = qrEnabled
        }
    }

    public static func stateAfterSendCodeTimeout(_ state: State) -> State {
        var state = state
        state.locked = false
        return state
    }

    public static func renderNeedsLoginToken(_ state: State) -> Bool {
        state.tokenAvailable && state.qrEnabled && state.tokenResult == nil
    }

    public static func stateAfterSentCode(_ state: State) -> State {
        var state = state
        state.error = nil
        state.codeError = nil
        state.emailSetupError = nil
        state.locked = false
        return state
    }

    public static func stateAfterCancellingLogin(_ state: State) -> State {
        var state = state
        state.state = .empty
        state.locked = false
        state.tokenAvailable = false
        state.tokenResult = nil
        state.qrEnabled = false
        state.error = nil
        state.codeError = nil
        state.emailSetupError = nil
        state.signError = nil
        state.emailError = nil
        state.passwordError = nil
        return state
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

    private struct PhoneEntry: Equatable {
        let code: Int32
        let number: String
    }

    private struct Shell: Encodable {
        struct Prompt: Encodable {
            var id = 0
            var kind = ""
            var value = ""
        }
        var stage = ""
        var locked = false
        var hasOtherAccounts = false
        var proxyReady = false
        var probeFailed = false
        var proxyHasServers = false
        var proxyEnabled = false
        var proxyHasActiveServer = false
        var proxyConnection = "updating"
        var languageTitle = ""
        var languageCode = ""
        var currentLanguage = ""
        var prompt = Prompt()
    }

    public let hub = LoomAppDataHub()
    private let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account)]), NoError>
    private let otherAccountPhoneNumbers: ((String, AccountRecordId, Bool)?, [(String, AccountRecordId, Bool)])
    private let switchToAccountHandler: (AccountRecordId) -> Void
    private let hooks: LoomAppDataAuthHooks

    private let disposable = MetaDisposable()
    private let tokenEventsDisposable = MetaDisposable()
    private let tokenDisposable = MetaDisposable()
    private let stateDisposable = MetaDisposable()
    private let exportTokenDisposable = MetaDisposable()
    private let actionDisposable = MetaDisposable()
    private let suggestedLanguageDisposable = MetaDisposable()
    private let proxyDisposable = MetaDisposable()
    private let delayDisposable = MetaDisposable()
    private let passkeyDisposable = MetaDisposable()
    private let stepRequestDisposable = MetaDisposable()
    private var passkeyAvailabilityRequested = false

    private let stateView = Promise<PostboxStateView>()
    private var account: UnauthorizedAccount {
        didSet { stateView.set(account.postbox.stateView()) }
    }
    private var engine: TelegramEngineUnauthorized { .init(account: account) }

    private let statePromise: ValuePromise<State>
    private let stateValue: Atomic<State>
    private let shellState = ValuePromise<Value>(ignoreRepeated: true)
    private var stepStates: [String: ValuePromise<Value>] = [:]
    private var secrets: [String: LoomAppDataAuthSecret] = [:]

    private var shell = Shell()
    private var switchAccounts: [String: AccountRecordId] = [:]
    private var started = false

    private var errorRevisions: [String: Int] = [:]
    private var phoneRecord: [String: Value] = [:]
    private var phoneCountries: [Country] = []
    private var phoneEntry: PhoneEntry?
    private var codeReady = false
    private var codeLength = 0
    private var codeLocked = false
    private var codeCountdown = CodeCountdown()
    private var pendingExternalCode = ""
    private var currentCodeType: SentAuthorizationCodeType?
    private var wordStartsWith: String?
    private var passwordHint: String = ""
    private var passwordNumber: String?
    private var qrReady = false
    private var qrToken: String?
    private var qrUpdatedAt: TimeInterval = 0
    private var qrPasskey = false

    public init(
        account: UnauthorizedAccount,
        accountManager: AccountManager<TelegramAccountManagerTypes>,
        activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account)]), NoError>,
        otherAccountPhoneNumbers: ((String, AccountRecordId, Bool)?, [(String, AccountRecordId, Bool)]),
        switchToAccount: @escaping (AccountRecordId) -> Void,
        hooks: LoomAppDataAuthHooks
    ) {
        self.account = account
        self.accountManager = accountManager
        self.activeAccounts = activeAccounts
        self.otherAccountPhoneNumbers = otherAccountPhoneNumbers
        self.switchToAccountHandler = switchToAccount
        self.hooks = hooks
        self.shell.hasOtherAccounts = !otherAccountPhoneNumbers.1.isEmpty
        self.stateView.set(account.postbox.stateView())
        let initialState = State(state: nil, tokenResult: nil, tokenAvailable: true, qrEnabled: true)
        self.statePromise = ValuePromise(initialState, ignoreRepeated: true)
        self.stateValue = Atomic(value: initialState)
        for step in ["phone", "code", "password", "email", "emailSetup", "word", "awaitingReset", "signup", "qr"] {
            stepStates[step] = ValuePromise<Value>(.record(["ready": .bool(false)]), ignoreRepeated: true)
        }
        super.init()
        hooks.phone.onChange { [weak self] in self?.publishPhoneStep() }
        hooks.phone.onSubmit { [weak self] number in self?.publishPrompt("confirmPhone", value: number) }
        publishShellState()
    }

    deinit { stop() }

    public func present(_ native: Any, for call: LoomCall) {}
    public func setting(_ key: String) -> LoomAppSetting? { nil }
    public func start(_ requestRead: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void { {} }

    public func startScoped(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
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

    public func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        switch requestAction.fields {
        case .authOpenProxy:
            hooks.openProxy(call, account.network)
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
        case .authSelectCountry(let inputId):
            if let id = inputId { hooks.phone.selectCountry(id) }
        case .authSubmitPhone:
            hooks.phone.submit()
        case .authSubmitSignup(let inputFirstName, let inputLastName, let photo):
            submitSignup(firstName: inputFirstName, lastName: inputLastName, photo: photo.isEmpty ? nil : photo)
        case .authPickSignupPhoto(let inputEvent):
            hooks.pickPhoto(inputEvent, call)
        case .authRemoveSignupPhoto:
            hooks.removePhoto()
        default:
            break
        }
    }

    public func write(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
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

    public func applyExternalLoginCode(_ code: String) {
        guard codeReady else { return }
        let digits = code.filter { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count == codeLength else { return }
        guard let secret = secrets["code"], secret.isAttached() else {
            pendingExternalCode = digits
            return
        }
        secret.fill(digits, !codeLocked)
    }

    private func bindSecret(step: String, call: LoomCall) {
        let key = "auth.\(step)"
        let secret = hooks.bindSecret(key, call, { [weak self] value in
            self?.handleSecretSubmit(step: step, value: value)
        }, { [weak self] in
            if step == "code" {
                DispatchQueue.main.async { self?.flushPendingExternalCode() }
            }
        })
        if let secret {
            secrets[step] = secret
            if step == "code" { flushPendingExternalCode() }
        }
    }

    private func flushPendingExternalCode() {
        guard !pendingExternalCode.isEmpty, let secret = secrets["code"], secret.isAttached() else { return }
        let digits = pendingExternalCode
        pendingExternalCode = ""
        guard digits.count == codeLength else { return }
        secret.fill(digits, !codeLocked)
    }

    private func handleSecretSubmit(step: String, value: String) {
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
        for item in [disposable, tokenEventsDisposable, tokenDisposable, stateDisposable, exportTokenDisposable, actionDisposable, suggestedLanguageDisposable, proxyDisposable, delayDisposable, passkeyDisposable, stepRequestDisposable] {
            item.dispose()
        }
    }

    private func startIfNeeded() {
        guard !started else { return }
        started = true
        if otherAccountPhoneNumbers.1.isEmpty {
            _ = updateThemeInteractivetly(accountManager: accountManager, f: { $0.withUpdatedBubbled(true) }).start()
        }
        let engine = self.engine
        let accountManager = self.accountManager
        let getCountries = hooks.languageCode |> mapToSignal { langCode in
            engine.localization.getCountriesList(accountManager: accountManager, langCode: langCode)
        }
        let signal = combineLatest(queue: .mainQueue(), stateView.get(), unauthorizedConfiguration(accountManager: accountManager) |> take(1), getCountries)
        let account = self.account
        disposable.set(signal.start(next: { [weak self] view, configuration, countries in
            let value = view.state as? UnauthorizedAccountState ?? UnauthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, contents: .empty)
            self?.updateState {
                $0.state = value.contents
                $0.qrEnabled = configuration.qr != .disabled
                $0.countries = countries
            }
        }))
        stateDisposable.set((statePromise.get() |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.applyState(state)
        }))
        if otherAccountPhoneNumbers.1.isEmpty {
            suggestedLanguageDisposable.set((engine.localization.currentlySuggestedLocalization(extractKeys: [Self.languageKey]) |> deliverOnMainQueue).start(next: { [weak self] info in
                guard let self, let info else { return }
                self.shell.currentLanguage = self.hooks.currentLanguage()
                self.shell.languageTitle = Self.localizedKey(Self.languageKey, in: info)
                self.shell.languageCode = info.languageCode
                self.publishShellState()
            }))
        }
        let proxySignal = accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { view in
            view.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings
        }
        proxyDisposable.set(combineLatest(proxySignal |> deliverOnMainQueue, account.network.connectionStatus |> deliverOnMainQueue).start(next: { [weak self] pref, connection in
            guard let self else { return }
            self.shell.proxyReady = true
            self.shell.proxyHasServers = !pref.servers.isEmpty
            self.shell.proxyEnabled = pref.enabled
            self.shell.proxyHasActiveServer = pref.effectiveActiveServer != nil
            self.shell.proxyConnection = Self.connectionKind(connection)
            self.publishShellState()
        }))
        let delaySignal = engine.auth.test() |> take(1) |> timeout(10, queue: .mainQueue(), alternate: .fail("timeout")) |> deliverOnMainQueue
        delayDisposable.set(delaySignal.start(error: { [weak self] _ in
            guard let self else { return }
            self.shell.probeFailed = true
            self.publishShellState()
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

    private func modifyState(_ f: (State) -> State) {
        statePromise.set(stateValue.modify(f))
    }

    private func updateState(_ f: (inout State) -> Void) {
        modifyState { current in
            var next = current
            f(&next)
            return next
        }
    }

    private func publishPrompt(_ kind: String, value: String = "") {
        shell.prompt = .init(id: shell.prompt.id + 1, kind: kind, value: value)
        publishShellState()
    }

    private static func localizedKey(_ key: String, in info: SuggestedLocalizationInfo) -> String {
        for entry in info.extractedEntries {
            if case let .string(entryKey, value) = entry, entryKey == key {
                return value
            }
        }
        return NSLocalizedString(key, comment: "")
    }

    private func publishShellState() {
        shellState.set(.record([
            "stage": .string(shell.stage),
            "locked": .bool(shell.locked),
            "hasOtherAccounts": .bool(shell.hasOtherAccounts),
            "proxyReady": .bool(shell.proxyReady),
            "probeFailed": .bool(shell.probeFailed),
            "proxyHasServers": .bool(shell.proxyHasServers),
            "proxyEnabled": .bool(shell.proxyEnabled),
            "proxyHasActiveServer": .bool(shell.proxyHasActiveServer),
            "proxyConnection": .string(shell.proxyConnection),
            "languageTitle": .string(shell.languageTitle),
            "languageCode": .string(shell.languageCode),
            "currentLanguage": .string(shell.currentLanguage),
            "prompt": .record([
                "id": .int(shell.prompt.id),
                "kind": .string(shell.prompt.kind),
                "value": .string(shell.prompt.value),
            ]),
        ]))
    }

    private func nextErrorRevision(_ step: String, hasError: Bool) -> Int {
        if hasError { errorRevisions[step, default: 0] += 1 }
        return errorRevisions[step, default: 0]
    }

    private func publishPhoneStep() {
        guard !phoneRecord.isEmpty else { return }
        var record = phoneRecord
        for (key, value) in hooks.phone.state() { record[key] = value }
        stepStates["phone"]?.set(.record(record))
    }

    private func publishQrStep() {
        guard qrReady else { return }
        stepStates["qr"]?.set(.record([
            "ready": .bool(true),
            "token": qrToken.map(Value.string) ?? .null,
            "updatedAt": .double(qrUpdatedAt),
            "passkeyAvailable": .bool(qrPasskey),
        ]))
    }

    private func clearError(step: String) {
        switch step {
        case "emailSetup": updateState { $0.emailSetupError = nil }
        case "email": updateState { $0.emailError = nil }
        case "password": if !stateValue.with({ $0.locked }) { updateState { $0.locked = false; $0.passwordError = nil } }
        case "code", "word": updateState { $0.codeError = nil }
        default: break
        }
    }

    private func checkWordPrefix() {
        let word = secrets["word"]?.text() ?? ""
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
                    case .emailNotAllowed, .generic, .timeout: $0.codeError = .generic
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
        }, error: { [weak self] _ in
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
        modifyState(Self.stateAfterCancellingLogin)
        resetAccountToEmpty()
    }

    private func performAccountResetAction() {
        guard !stateValue.with({ $0.resetting }) else { return }
        updateState { $0.locked = true; $0.resetting = true }
        _ = (performAccountReset(account: account) |> deliverOnMainQueue).start(error: { [weak self] _ in
            self?.updateState { $0.locked = false; $0.resetting = false }
            self?.publishPrompt("unknownError")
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
        #if APP_STORE
        return state.passkeyChallengeData != nil && state.passkeyWindowDismissed
        #else
        return false
        #endif
    }

    private func triggerPasskeyLogin() {
        #if APP_STORE
        if #available(macOS 12.0, *), let challengeData = stateValue.with({ $0.passkeyChallengeData }) {
            performPasskeyLogin(challengeData: challengeData)
        }
        #endif
    }

    private func updateTokenStep(_ token: AuthTransferExportedToken?, state: State) {
        qrToken = token?.value.base64EncodedString()
        qrUpdatedAt = ProcessInfo.processInfo.systemUptime
        #if APP_STORE
        qrPasskey = passkeyAvailable(in: state)
        #endif
        qrReady = true
        publishQrStep()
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
                    $0.error = .timeout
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
            if Self.renderNeedsLoginToken(state) {
                refreshToken()
            }
        } else {
            switch currentState {
            case .phoneEntry, .empty:
                stage = "phoneEntry"
                let entry: PhoneEntry? = if case let .phoneEntry(countryCode, number) = currentState { PhoneEntry(code: countryCode, number: number) } else { nil }
                let countriesChanged = phoneCountries != state.countries
                if countriesChanged {
                    phoneCountries = state.countries
                    hooks.phone.setCountries(state.countries)
                }
                hooks.phone.setLocked(state.locked)
                if phoneEntry != entry || countriesChanged {
                    phoneEntry = entry
                    if let entry { hooks.phone.setEntry(entry.code, entry.number) }
                }
                phoneRecord = [
                    "ready": .bool(true),
                    "locked": .bool(state.locked),
                    "error": .string(state.error.map(Self.requestErrorName) ?? ""),
                    "qrEnabled": .bool(state.qrEnabled),
                    "passkeyAvailable": .bool(passkeyAvailable(in: state)),
                    "appName": .string(hooks.appName),
                ]
                hooks.phone.refresh()
                checkPasskeyAvailabilityIfNeeded(in: state)

            case let .confirmationCodeEntry(number, type, _, timeout, nextType, _, _, _):
                hooks.phone.setExternal(number)
                currentCodeType = type
                switch type {
                case .emailSetupRequired:
                    stage = "emailSetupRequired"
                    let rev = nextErrorRevision("emailSetup", hasError: state.emailSetupError != nil)
                    stepStates["emailSetup"]?.set(.record([
                        "ready": .bool(true),
                        "locked": .bool(state.locked),
                        "error": .string(state.emailSetupError.map(Self.sendEmailErrorName) ?? ""),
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
                        "error": .string(state.codeError.map(Self.verificationErrorName) ?? ""),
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
                        "error": state.codeError.map { .string(Self.verificationErrorName($0)) } ?? .null,
                        "errorRevision": .int(rev),
                        "kind": .string(kind),
                        "length": length.map { .int(Int($0)) } ?? .null,
                        "number": .string(hooks.formatPhone(number)),
                        "emailPattern": emailPattern.map(Value.string) ?? .null,
                        "fragmentUrl": fragmentUrl.map(Value.string) ?? .null,
                        "nextType": nextType.map { .string(Self.nextTypeName($0)) } ?? .null,
                        "countdownStart": .double(countdownStart),
                        "timeout": timeout.map { .int(Int($0)) } ?? .null,
                    ]))
                }

            case let .passwordEntry(hint, number, _, _, _):
                stage = "passwordEntry"
                passwordHint = hint
                passwordNumber = number
                if let number { hooks.phone.setExternal(number) }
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
                    "number": .string(hooks.formatPhone(number ?? "")),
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
        shell.stage = stage
        shell.locked = state.locked
        publishShellState()
    }

    private func sendCode(_ phoneNumber: String) {
        let logInNumber = hooks.formatPhone(phoneNumber)
        for (number, accountId, isTestingEnvironment) in otherAccountPhoneNumbers.1 {
            if isTestingEnvironment == account.testingEnvironment && hooks.formatPhone(number) == logInNumber {
                let key = "switch-\(shell.prompt.id + 1)"
                switchAccounts[key] = accountId
                publishPrompt("alreadyAuthorized", value: key)
                return
            }
        }
        stepRequestDisposable.set(nil)
        updateState { $0.locked = true }
        let signal = sendAuthorizationCode(accountManager: accountManager, account: account, phoneNumber: phoneNumber, apiId: hooks.apiId, apiHash: hooks.apiHash, pushNotificationConfiguration: nil, firebaseSecretStream: .never(), syncContacts: false, forcedPasswordSetupNotice: { _ in nil })
            |> mapError(Optional.init)
            |> timeout(20, queue: Queue.mainQueue(), alternate: .fail(nil))
            |> deliverOnMainQueue

        actionDisposable.set(signal.start(next: { [weak self] result in
            self?.modifyState(Self.stateAfterSentCode)
            if case let .sentCode(nextAccount) = result { self?.account = nextAccount }
        }, error: { [weak self] error in
            guard let self else { return }
            if let error {
                self.updateState { $0.error = error; $0.locked = false }
            } else {
                self.modifyState(Self.stateAfterSendCodeTimeout)
                self.publishPrompt("connectionError", value: phoneNumber)
            }
        }))
        _ = engine.localization.markSuggestedLocalizationAsSeenInteractively(languageCode: Locale.current.languageCode ?? "en").start()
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
        #if APP_STORE
        guard #available(macOS 12.0, *), state.passkeyChallengeData == nil, !passkeyAvailabilityRequested else { return }
        passkeyAvailabilityRequested = true
        passkeyDisposable.set((engine.auth.requestPasskeyLoginData(apiId: hooks.apiId, apiHash: hooks.apiHash) |> deliverOnMainQueue).start(next: { [weak self] passkeyDataString in
            guard let self else { return }
            let challengeData = passkeyDataString.flatMap { self.parsePasskeyData($0) }
            self.updateState { $0.passkeyChallengeData = challengeData }
            if let challengeData { self.performPasskeyLogin(challengeData: challengeData) }
        }))
        #endif
    }

    @available(macOS 12.0, *)
    private func performPasskeyLogin(challengeData: PasskeyChallengeData) {
        let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: challengeData.relyingPartyIdentifier)
            .createCredentialAssertionRequest(challenge: challengeData.challengeData)
        let authController = ASAuthorizationController(authorizationRequests: [request])
        authController.delegate = self
        authController.presentationContextProvider = self
        authController.performRequests()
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
            self.publishPrompt("passkeyError", value: Self.verificationErrorName(error))
        }))
    }

    static func verificationErrorName(_ error: AuthorizationCodeVerificationError) -> String {
        switch error {
        case .limitExceeded: return "limitExceeded"
        case .invalidCode: return "invalidCode"
        case .invalidEmailToken: return "invalidEmailToken"
        case .generic: return "generic"
        case .codeExpired: return "codeExpired"
        case .invalidEmailAddress: return "invalidEmailAddress"
        }
    }

    static func nextTypeName(_ type: AuthorizationCodeNextType) -> String {
        switch type {
        case .call: return "call"
        case .sms: return "sms"
        case .flashCall: return "flashCall"
        case .missedCall: return "missedCall"
        case .fragment: return "fragment"
        }
    }

    static func sendEmailErrorName(_ error: AuthorizationSendEmailCodeError) -> String {
        switch error {
        case .limitExceeded: return "limitExceeded"
        case .invalidEmail: return "invalidEmail"
        case .emailNotAllowed: return "emailNotAllowed"
        case .codeExpired: return "codeExpired"
        case .generic: return "generic"
        case .timeout: return "timeout"
        }
    }

    static func requestErrorName(_ error: AuthorizationCodeRequestError) -> String {
        switch error {
        case .invalidPhoneNumber: return "invalidPhoneNumber"
        case .limitExceeded: return "limitExceeded"
        case .phoneBanned: return "phoneBanned"
        case .generic: return "generic"
        case .phoneLimitExceeded: return "phoneLimitExceeded"
        case .timeout: return "timeout"
        case .appOutdated: return "appOutdated"
        }
    }
}

@available(macOS 12.0, *)
extension LoomAppDataAuthBackend: ASAuthorizationControllerDelegate {
    public func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard #available(macOS 13.0, *),
              let credential = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion,
              let clientData = String(data: credential.rawClientDataJSON, encoding: .utf8),
              let userHandle = String(data: credential.userID, encoding: .utf8) else {
            return
        }
        let id = credential.credentialID.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        loginWithPasskey(AuthorizationPasskeyData(
            id: id,
            clientData: clientData,
            authenticatorData: credential.rawAuthenticatorData,
            signature: credential.signature,
            userHandle: userHandle
        ))
    }

    public func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        updateState { $0.passkeyWindowDismissed = true }
    }
}

@available(macOS 12.0, *)
extension LoomAppDataAuthBackend: ASAuthorizationControllerPresentationContextProviding {
    public func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        hooks.presentationAnchor()!
    }
}
