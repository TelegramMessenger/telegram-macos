import Foundation
import Cocoa
import SwiftSignalKit
import TelegramCore
import Localization
import Postbox
import TGUIKit
import ApiCredentials
import InAppSettings
import ThemeSettings
import AuthenticationServices
import TelegramTheme
import TelegramUtils
import TelegramContext
import BasicAlerts
import InputDataUI
import PhoneNumberUtils
import LoomCore
import LoomTelegram
import LoomUI

private let languageKey: String = "Login.ContinueOnLanguage"

extension AuthTransferExportedToken : @retroactive Equatable {
    public static func == (lhs: AuthTransferExportedToken, rhs: AuthTransferExportedToken) -> Bool {
        return lhs.value == rhs.value && lhs.validUntil == rhs.validUntil
    }
}

extension AuthorizationCodeRequestError : @retroactive Equatable {
    public static func == (lhs: AuthorizationCodeRequestError, rhs: AuthorizationCodeRequestError) -> Bool {
        switch lhs {
        case .invalidPhoneNumber:
            if case .invalidPhoneNumber = rhs {
                return true
            }
        case .limitExceeded:
            if case .limitExceeded = rhs {
                return true
            }
        case let .generic(lhsInfo):
            if case let .generic(rhsInfo) = rhs {
                return lhsInfo?.0 == rhsInfo?.0 && lhsInfo?.1 == rhsInfo?.1
            }
        case .phoneLimitExceeded:
            if case .phoneLimitExceeded = rhs {
                return true
            }
        case .phoneBanned:
            if case .phoneBanned = rhs {
                return true
            }
        case .timeout:
            if case .timeout = rhs {
                return true
            }
        case .appOutdated:
            if case .appOutdated = rhs {
                return true
            }
        }
        return false
    }
}

extension ExportAuthTransferTokenResult : @retroactive Equatable {
    public static func == (lhs: ExportAuthTransferTokenResult, rhs: ExportAuthTransferTokenResult) -> Bool {
        switch lhs {
        case .changeAccountAndRetry:
            switch rhs {
            case .changeAccountAndRetry:
                return true
            default:
                return false
            }
        case let .displayToken(token):
            switch rhs {
            case .displayToken(token):
                return true
            default:
                return false
            }
        case .loggedIn:
            switch rhs {
            case .loggedIn:
                return true
            default:
                return false
            }
        case .passwordRequested:
            switch rhs {
            case .passwordRequested:
                return true
            default:
                return false
            }
        }
    }
}

public final class AuthSession: NSObject {
    enum Step: String {
        case loading
        case token
        case phone
        case code
        case password
        case email
        case awaitingReset
        case signup
        case word
        case emailSetup

        var index: Int {
            switch self {
            case .loading: return 0
            case .token: return 1
            case .phone: return 2
            case .code: return 3
            case .password: return 4
            case .email: return 5
            case .awaitingReset: return 6
            case .signup: return 7
            case .word, .emailSetup: return 8
            }
        }
    }

    struct PasskeyChallengeData: Equatable {
        let relyingPartyIdentifier: String
        let challengeData: Data
    }

    struct State: Equatable {
        var state: UnauthorizedAccountStateContents?
        var tokenResult: ExportAuthTransferTokenResult?
        var tokenAvailable: Bool
        var configuration: UnauthorizedConfiguration = .defaultValue
        var qrEnabled: Bool
        var error: AuthorizationCodeRequestError?
        var codeError: AuthorizationCodeVerificationError?
        var emailSetupError: AuthorizationSendEmailCodeError?
        var passwordError: AuthorizationPasswordVerificationError?
        var emailError: PasswordRecoveryError?
        var signError: SignUpError?
        var locked: Bool = false
        var countries: [Country] = []
        var lockAfterLogin: Bool = false
        var passkeyChallengeData: PasskeyChallengeData? = nil
        var passkeyWindowDismissed: Bool = false
    }

    static func stateAfterSendCodeTimeout(_ state: State) -> State {
        var state = state
        state.locked = false
        return state
    }

    static func renderNeedsLoginToken(_ state: State) -> Bool {
        return state.tokenAvailable && state.qrEnabled && state.tokenResult == nil
    }

    static func stateAfterSentCode(_ state: State) -> State {
        var state = state
        state.error = nil
        state.codeError = nil
        state.emailSetupError = nil
        state.locked = false
        return state
    }

    static func stateAfterCancellingLogin(_ state: State) -> State {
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
        didSet {
            stateView.set(account.postbox.stateView())
        }
    }
    private var stateViewValue: Signal<PostboxStateView, NoError> {
        return stateView.get()
    }
    private let sharedContext: any SharedAccountContextProtocol
    private var engine: TelegramEngineUnauthorized {
        return .init(account: self.account)
    }
    private let otherAccountPhoneNumbers: ((String, AccountRecordId, Bool)?, [(String, AccountRecordId, Bool)])

    private let statePromise: ValuePromise<State>
    private let stateValue: Atomic<State>
    private let shellState = ValuePromise<Value>(ignoreRepeated: true)

    private var currentStep: Step?
    private var proxyReady = false
    private var proxyForceHidden = true
    private var proxyHasServers = false
    private var proxyEnabled = false
    private var proxyHasActiveServer = false
    private var proxyConnection = "updating"
    private var languageTitle = ""
    private var languageCode = ""
    private var promptId = 0
    private var promptKind = ""
    private var promptValue = ""
    private var promptSecondary = ""
    private var switchAccounts: [String: AccountRecordId] = [:]
    private var started = false

    private let updateContext: AuthUpdateLoomLibrary.Context?

    private let loading_c: ViewController?
    private let token: (controller: ViewController, session: Auth_TokenSession)?
    private let phone_number: (controller: ViewController, session: Auth_PhoneNumberSession)?
    private let code_entry: (controller: ViewController, session: Auth_CodeEntrySession)?
    private let password_entry: (controller: ViewController, session: Auth_PasswordEntrySession)?
    private let email_recovery: (controller: ViewController, session: Auth_EmailSession)?
    private let awaiting_reset: (controller: ViewController, session: Auth_AwaitingResetSession)?
    private let signup: (controller: ViewController, session: Auth_SignupSession)?
    private let word: (controller: ViewController, session: Auth_WordSession)?
    private let email_setup: (controller: ViewController, session: Auth_EmailSetupSession)?

    private weak var stepHostView: NSView?
    private var stepSlots: [String: AuthHostedControllerView] = [:]
    private var shownStep: ViewController?
    private weak var stepsTheme: PresentationTheme?

    let libraries: LoomLibraries
    var media: LoomNativeControlFactory {
        return { [weak self] element, _ in
            guard let self else { return nil }
            let source = element.style.image
            if source.hasPrefix("authStep:") {
                guard let slot = self.stepSlot(for: String(source.dropFirst("authStep:".count))) else { return nil }
                self.stepHostView = slot
                return AuthStepControl(session: self, slot: slot)
            }
            return nil
        }
    }

    public init(_ account: UnauthorizedAccount, sharedContext: any SharedAccountContextProtocol, otherAccountPhoneNumbers: ((String, AccountRecordId, Bool)?, [(String, AccountRecordId, Bool)])) {
        self.account = account
        self.sharedContext = sharedContext
        self.otherAccountPhoneNumbers = otherAccountPhoneNumbers
        self.stateView.set(account.postbox.stateView())

        let stepFrame = NSMakeRect(0, 0, 380, 300)
        let environment = InputDataUIHooks.shared.loomEnvironment(theme)
        func makeStep<Session>(_ id: String, _ session: Session) -> (controller: ViewController, session: Session)? {
            guard let environment,
                  let screen = LoomScreens.controller(id, environment: environment, native: ["session": session]) else {
                return nil
            }
            screen._frameRect = stepFrame
            return (screen, session)
        }
        self.token = makeStep("auth.qr", Auth_TokenSession())
        let loading = environment.flatMap {
            LoomScreens.controller("auth.loading", environment: $0)
        }
        loading?._frameRect = stepFrame
        self.loading_c = loading
        self.phone_number = makeStep("auth.phone", Auth_PhoneNumberSession())
        self.code_entry = makeStep("auth.code", Auth_CodeEntrySession())
        self.password_entry = makeStep("auth.password", Auth_PasswordEntrySession())
        self.email_recovery = makeStep("auth.email", Auth_EmailSession())
        self.awaiting_reset = makeStep("auth.awaitingreset", Auth_AwaitingResetSession())
        self.signup = makeStep("auth.signup", Auth_SignupSession())
        self.word = makeStep("auth.word", Auth_WordSession())
        self.email_setup = makeStep("auth.emailsetup", Auth_EmailSetupSession())

        #if APP_STORE
        self.updateContext = nil
        #else
        self.updateContext = AuthUIHooks.shared.makeUpdateContext(sharedContext)
        #endif

        let initialState = State(state: nil, tokenResult: nil, tokenAvailable: true, configuration: .defaultValue, qrEnabled: true)
        self.statePromise = ValuePromise(initialState, ignoreRepeated: true)
        self.stateValue = Atomic(value: initialState)
        self.libraries = LoomTelegramLibraries.registry()

        super.init()

        self.publishShellState()
        self.installLibraries()
    }

    deinit {
        stop()
    }

    public func applyExternalLoginCode(_ code: String) {
        self.code_entry?.session.applyExternalLoginCode(code)
    }

    private func stop() {
        disposable.dispose()
        tokenEventsDisposable.dispose()
        tokenDisposable.dispose()
        stateDisposable.dispose()
        exportTokenDisposable.dispose()
        actionDisposable.dispose()
        suggestedLanguageDisposable.dispose()
        proxyDisposable.dispose()
        delayDisposable.dispose()
        passkeyDisposable.dispose()
        stepRequestDisposable.dispose()
    }

    private func installLibraries() {
        AuthUpdateLoomLibrary.install(on: libraries, context: updateContext)
        libraries.implementSource("auth.state") { [weak self] _, _, update in
            guard let self else { return {} }
            self.startIfNeeded()
            let sub = (self.shellState.get() |> deliverOnMainQueue).start(next: { update($0) })
            return { [weak self] in
                sub.dispose()
                self?.stop()
            }
        }
        libraries.implementAction("auth.activate") { _, _ in
            NSApp.activate(ignoringOtherApps: true)
        }
        libraries.implementAction("auth.openProxy") { [weak self] _, call in
            guard let self else { return }
            self.proxyForceHidden = false
            self.publishShellState()
            self.openProxy(window: self.resolveWindow(call))
        }
        libraries.implementAction("auth.removeAuth") { [weak self] _, _ in
            self?.removeAuth()
        }
        libraries.implementAction("auth.cancelLogin") { [weak self] _, _ in
            self?.cancelLogin()
        }
        libraries.implementAction("auth.applyLanguage") { [weak self] args, call in
            guard let self, let code = args.first?.asString, !code.isEmpty else { return }
            self.languageTitle = ""
            self.languageCode = ""
            self.publishShellState()
            if let window = self.resolveWindow(call) {
                _ = showModalProgress(signal: self.engine.localization.downloadAndApplyLocalization(accountManager: self.sharedContext.accountManager, languageCode: code), for: window).start()
            }
        }
        libraries.implementAction("auth.sendCode") { [weak self] args, _ in
            guard let self, let number = args.first?.asString, !number.isEmpty else { return }
            self.sendCode(number)
        }
        libraries.implementAction("auth.switchToAccount") { [weak self] args, _ in
            guard let self, let key = args.first?.asString, let accountId = self.switchAccounts[key] else { return }
            let sharedContext = self.sharedContext
            _ = (sharedContext.accountManager.transaction({ transaction in
                transaction.removeAuth()
            }) |> deliverOnMainQueue).start(completed: {
                sharedContext.switchToAccount(id: accountId, action: nil)
            })
        }
        libraries.implementAction("auth.performAccountReset") { [weak self] args, call in
            guard let self else { return }
            let lockStep = args.first?.isTruthy == true
            self.performAccountResetAction(lockStep: lockStep, window: self.resolveWindow(call))
        }
        libraries.implementAction("auth.showAlreadyAuthorized") { [weak self] args, call in
            guard let self, let window = self.resolveWindow(call) else { return }
            let event = args.first?.text ?? ""
            verifyAlert_button(for: window, information: L.login.phoneNumberAlreadyAuthorized, ok: L.modal.ok, cancel: "", option: L.login.phoneNumberAlreadyAuthorizedSwitch, successHandler: { result in
                if case .thrid = result, !event.isEmpty {
                    call.send(event, [])
                }
            })
        }
        libraries.implementAction("auth.showConnectionError") { [weak self] args, call in
            guard let self, let window = self.resolveWindow(call) else { return }
            let event = args.first?.text ?? ""
            verifyAlert_button(for: window, header: L.login.connectionErrorHeader, information: L.login.connectionErrorInfo, ok: L.login.connectionErrorTryAgain, option: L.login.connectionErrorUseProxy, successHandler: { result in
                guard !event.isEmpty else { return }
                switch result {
                case .basic:
                    call.send(event, [.int(0)])
                case .thrid:
                    call.send(event, [.int(1)])
                }
            })
        }
        libraries.implementAction("auth.showSmsAppError") { [weak self] args, call in
            guard let self, let window = self.resolveWindow(call) else { return }
            let event = args.first?.text ?? ""
            verifyAlert_button(for: window, information: L.login.smsAppErr, cancel: L.login.smsAppErrGotoSite, successHandler: { _ in
            }, cancelHandler: {
                if !event.isEmpty {
                    call.send(event, [])
                }
            })
        }
        libraries.implementAction("auth.showAlert") { [weak self] args, call in
            guard let self, let window = self.resolveWindow(call), args.count >= 2 else { return }
            alert(for: window, header: args[0].text, info: args[1].text)
        }
        libraries.implementAction("auth.openExternal") { args, _ in
            let url = args.first?.text ?? ""
            if !url.isEmpty {
                AuthUIHooks.shared.executeInApp(.external(link: url, false))
            }
        }
    }

    private func resolveWindow(_ call: LoomCall?) -> Window? {
        if let view = call?.origin as? NSView, let window = view.window as? Window {
            return window
        }
        if let window = stepHostView?.window as? Window {
            return window
        }
        return (NSApp.keyWindow as? Window) ?? (NSApp.mainWindow as? Window)
    }

    private func startIfNeeded() {
        guard !started else { return }
        started = true

        let sharedContext = self.sharedContext
        if otherAccountPhoneNumbers.1.isEmpty {
            _ = updateThemeInteractivetly(accountManager: sharedContext.accountManager, f: {
                $0.withUpdatedBubbled(true)
            }).start()
        }

        let engine = self.engine
        let getCountries = appearanceSignal |> mapToSignal { appearance in
            engine.localization.getCountriesList(accountManager: sharedContext.accountManager, langCode: appearance.language.baseLanguageCode)
        }
        let signal = combineLatest(queue: .mainQueue(), stateViewValue, unauthorizedConfiguration(accountManager: sharedContext.accountManager) |> take(1), getCountries)
        let account = self.account

        self.disposable.set(signal.start(next: { [weak self] view, configuration, countries in
            let value = view.state as? UnauthorizedAccountState ?? UnauthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, contents: .empty)
            self?.modifyState { current in
                var current = current
                current.state = value.contents
                current.configuration = configuration
                current.qrEnabled = configuration.qr != .disabled
                current.countries = countries
                return current
            }
        }))

        self.stateDisposable.set((statePromise.get() |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.applyState(state)
        }))

        if otherAccountPhoneNumbers.1.isEmpty {
            suggestedLanguageDisposable.set((engine.localization.currentlySuggestedLocalization(extractKeys: [languageKey]) |> deliverOnMainQueue).start(next: { [weak self] info in
                guard let self else { return }
                if let info = info, info.languageCode != appCurrentLanguage.baseLanguageCode {
                    self.languageTitle = info.localizedKey(languageKey)
                    self.languageCode = info.languageCode
                    self.publishShellState()
                }
            }))
        }

        let proxySignal = sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { view in
            view.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings
        }
        proxyDisposable.set(combineLatest(proxySignal |> deliverOnMainQueue, account.network.connectionStatus |> deliverOnMainQueue).start(next: { [weak self] pref, connection in
            guard let self else { return }
            self.proxyReady = true
            self.proxyHasServers = !pref.servers.isEmpty
            self.proxyEnabled = pref.enabled
            self.proxyHasActiveServer = pref.effectiveActiveServer != nil
            self.proxyConnection = Self.connectionKind(connection)
            self.publishShellState()
        }))

        let delaySignal = engine.auth.test() |> take(1) |> timeout(10, queue: .mainQueue(), alternate: .fail("timeout")) |> deliverOnMainQueue
        delayDisposable.set(delaySignal.start(error: { [weak self] _ in
            guard let self else { return }
            self.proxyForceHidden = false
            self.publishShellState()
        }))
    }

    private static func connectionKind(_ status: ConnectionStatus) -> String {
        switch status {
        case .connecting:
            return "connecting"
        case .online:
            return "online"
        case .waitingForNetwork:
            return "waitingForNetwork"
        default:
            return "updating"
        }
    }

    private func modifyState(_ f: (State) -> State) {
        statePromise.set(stateValue.modify(f))
    }

    private func publishPrompt(_ kind: String, value: String = "", secondary: String = "") {
        promptId += 1
        promptKind = kind
        promptValue = value
        promptSecondary = secondary
        publishShellState()
    }

    private func publishShellState() {
        shellState.set(.record([
            "ready": .bool(currentStep != nil),
            "step": .string(currentStep?.rawValue ?? ""),
            "stepIndex": .int(currentStep?.index ?? 0),
            "hasOtherAccounts": .bool(!otherAccountPhoneNumbers.1.isEmpty),
            "proxyReady": .bool(proxyReady),
            "proxyForceHidden": .bool(proxyForceHidden),
            "proxyHasServers": .bool(proxyHasServers),
            "proxyEnabled": .bool(proxyEnabled),
            "proxyHasActiveServer": .bool(proxyHasActiveServer),
            "proxyConnection": .string(proxyConnection),
            "languageTitle": .string(languageTitle),
            "languageCode": .string(languageCode),
            "prompt": .record([
                "id": .int(promptId),
                "kind": .string(promptKind),
                "value": .string(promptValue),
                "secondary": .string(promptSecondary),
            ]),
        ]))
    }

    func controller(for stepName: String) -> ViewController? {
        guard let step = Step(rawValue: stepName) else { return nil }
        switch step {
        case .loading: return loading_c
        case .token: return self.token?.controller
        case .phone: return phone_number?.controller
        case .code: return code_entry?.controller
        case .password: return password_entry?.controller
        case .email: return email_recovery?.controller
        case .awaitingReset: return awaiting_reset?.controller
        case .signup: return signup?.controller
        case .word: return word?.controller
        case .emailSetup: return email_setup?.controller
        }
    }

    func updateStepThemes(_ theme: PresentationTheme) {
        guard stepsTheme !== theme else { return }
        stepsTheme = theme
        loading_c?.updateLocalizationAndTheme(theme: theme)
    }

    fileprivate func stepSlot(for stepName: String) -> AuthHostedControllerView? {
        if let slot = stepSlots[stepName] {
            return slot
        }
        guard let controller = controller(for: stepName) else { return nil }
        let slot = AuthHostedControllerView(controller: controller)
        slot.detached = { [weak self, weak slot] in
            guard let self, let slot, slot.superview == nil, self.shownStep !== slot.controller else { return }
            slot.controller.viewDidDisappear(true)
        }
        stepSlots[stepName] = slot
        return slot
    }

    fileprivate func stepWillAppear(_ slot: AuthHostedControllerView) {
        let controller = slot.controller
        let previous = shownStep
        shownStep = controller
        if let host = slot.superview,
           let own = host.subviews.firstIndex(of: slot),
           let top = host.subviews.lastIndex(where: { view in view !== slot && stepSlots.values.contains(where: { $0 === view }) }),
           top > own {
            host.addSubview(slot, positioned: .above, relativeTo: host.subviews[top])
        }
        controller.viewWillAppear(true)
        _ = slot.window?.makeFirstResponder(controller.firstResponder())
        if let previous, previous !== controller {
            previous.viewWillDisappear(true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak slot] in
            guard let self, let slot, slot.superview != nil, self.shownStep === slot.controller else { return }
            slot.controller.viewDidAppear(true)
        }
    }

    private func removeAuth() {
        stepRequestDisposable.set(nil)
        actionDisposable.set(nil)
        tokenDisposable.set(nil)
        _ = sharedContext.accountManager.transaction({ transaction in
            transaction.removeAuth()
        }).start()
    }

    private func cancelLogin() {
        stepRequestDisposable.set(nil)
        actionDisposable.set(nil)
        tokenDisposable.set(nil)
        modifyState(AuthSession.stateAfterCancellingLogin)
        let account = self.account
        _ = (account.postbox.transaction { transaction in
            transaction.setState(UnauthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, contents: .empty))
        }).start()
    }

    private func openProxy(window: Window?) {
        guard let window, let environment = InputDataUIHooks.shared.loomEnvironment(theme) else { return }
        var pushController: ((ViewController) -> Void)? = nil
        let push: (ViewController) -> Void = { controller in
            pushController?(controller)
        }
        guard let controller = LoomScreens.controller(
            "proxy.list",
            environment: environment,
            state: ["showUseCalls": .bool(false)],
            native: [
                "accountManager": sharedContext.accountManager,
                "network": account.network,
                "pushController": push,
            ]
        ) else { return }
        let navigation = NavigationViewController(controller, window)
        navigation._frameRect = NSMakeRect(0, 0, 350, 440)
        navigation.readyOnce()
        pushController = { [weak navigation] controller in
            navigation?.push(controller)
        }
        showModal(with: navigation, for: window)
    }

    private func performAccountResetAction(lockStep: Bool, window: Window?) {
        let account = self.account
        if lockStep {
            modifyState { current in
                var current = current
                current.locked = true
                return current
            }
            let signal = performAccountReset(account: account) |> deliverOnMainQueue
            _ = signal.start(error: { [weak self] _ in
                self?.modifyState { current in
                    var current = current
                    current.locked = false
                    return current
                }
                self?.publishPrompt("unknownError")
            }, completed: { [weak self] in
                self?.modifyState { current in
                    var current = current
                    current.locked = false
                    return current
                }
            })
        } else {
            guard let window else { return }
            _ = showModalProgress(signal: performAccountReset(account: account) |> deliverOnMainQueue, for: window).start(error: { [weak self] _ in
                self?.publishPrompt("unknownError")
            })
        }
    }

    private func refreshToken() {
        let available = stateValue.with { $0.tokenAvailable && $0.qrEnabled && !$0.lockAfterLogin }
        guard available else { return }
        let sharedContext = self.sharedContext
        let tokenSignal: Signal<ExportAuthTransferTokenResult, ExportAuthTransferTokenError> = sharedContext.activeAccounts |> castError(ExportAuthTransferTokenError.self) |> take(1) |> deliverOnMainQueue |> mapToSignal { [weak self] accounts in
            guard let engine = self?.engine else {
                return .complete()
            }
            return engine.auth.exportAuthTransferToken(accountManager: sharedContext.accountManager, otherAccountUserIds: accounts.accounts.map { $0.1.peerId.id }, syncContacts: false)
        }
        let request = MetaDisposable()
        self.tokenDisposable.set(request)
        request.set((tokenSignal |> deliverOnMainQueue).start(next: { [weak self] result in
            self?.modifyState { current in
                var current = current
                current.tokenResult = result
                return current
            }
        }, error: { [weak self] _ in
            self?.modifyState { current in
                var current = current
                current.tokenResult = nil
                return current
            }
        }))
    }

    private func applyState(_ state: State) {
        let sharedContext = self.sharedContext
        var step: Step?

        self.exportTokenDisposable.set(nil)
        self.tokenEventsDisposable.set(nil)

        let currentState: UnauthorizedAccountStateContents = state.state ?? .empty

        if state.lockAfterLogin {
            return
        }

        if state.tokenAvailable, state.qrEnabled {
            if let token = state.tokenResult {
                switch token {
                case let .displayToken(token):
                    step = .token
                    self.token?.session.update(token, cancel: { [weak self] in
                        self?.tokenDisposable.set(nil)
                        self?.modifyState { current in
                            var current = current
                            current.tokenAvailable = false
                            return current
                        }
                    }, loginWithPasskey: { [weak self] in
                        #if APP_STORE
                        if #available(macOS 12.0, *), let challengeData = state.passkeyChallengeData {
                            self?.performPasskeyLogin(challengeData: challengeData)
                        }
                        #endif
                    })
                    #if APP_STORE
                    self.token?.session.updatePasskeyAvailable(state.passkeyChallengeData != nil && state.passkeyWindowDismissed)
                    if #available(macOS 12.0, *), state.passkeyChallengeData == nil {
                        self.checkPasskeyAvailability()
                    }
                    #endif

                    let timestamp = Int32(account.network.globalTime)
                    let timeout = min(max(5, token.validUntil - timestamp), 30)
                    self.exportTokenDisposable.set((Signal<Never, NoError>.complete()
                        |> delay(Double(timeout), queue: .mainQueue())).start(completed: { [weak self] in
                            self?.refreshToken()
                        }))
                    self.tokenEventsDisposable.set((self.account.updateLoginTokenEvents |> deliverOnMainQueue).start(next: { [weak self] _ in
                        self?.refreshToken()
                    }))

                case let .changeAccountAndRetry(account):
                    step = .token
                    self.exportTokenDisposable.set(nil)
                    self.account = account
                    self.refreshToken()
                    let events = account.updateLoginTokenEvents |> deliverOnMainQueue
                    self.tokenEventsDisposable.set(events.start(next: { [weak self] _ in
                        self?.refreshToken()
                    }))

                case let .passwordRequested(account):
                    self.account = account
                    self.exportTokenDisposable.set(nil)
                    self.tokenEventsDisposable.set(nil)
                    step = .password
                    modifyState { current in
                        var current = current
                        current.tokenResult = nil
                        current.tokenAvailable = false
                        return current
                    }

                case .loggedIn:
                    self.exportTokenDisposable.set(nil)
                    self.tokenEventsDisposable.set(nil)
                }
            } else {
                step = .token
                self.token?.session.update(nil, cancel: { [weak self] in
                    self?.tokenDisposable.set(nil)
                    self?.modifyState { current in
                        var current = current
                        current.tokenAvailable = false
                        current.tokenResult = nil
                        return current
                    }
                }, loginWithPasskey: { [weak self] in
                    #if APP_STORE
                    if #available(macOS 12.0, *), let challengeData = state.passkeyChallengeData {
                        self?.performPasskeyLogin(challengeData: challengeData)
                    }
                    #endif
                })
                #if APP_STORE
                self.token?.session.updatePasskeyAvailable(state.passkeyChallengeData != nil && state.passkeyWindowDismissed)
                #endif
            }
            if AuthSession.renderNeedsLoginToken(state) {
                refreshToken()
            }
        } else {
            switch currentState {
            case .phoneEntry, .empty:
                step = .phone
                #if APP_STORE
                let passkeyAvailable = state.passkeyChallengeData != nil && state.passkeyWindowDismissed
                #else
                let passkeyAvailable = false
                #endif
                phone_number?.session.update(state.locked, state: currentState, countries: state.countries, error: state.error, qrEnabled: state.qrEnabled, passkeyAvailable: passkeyAvailable, takeToken: { [weak self] in
                    self?.modifyState { current in
                        var current = current
                        current.tokenAvailable = true
                        current.tokenResult = nil
                        return current
                    }
                }, takeNext: { [weak self] value in
                    self?.publishPrompt("confirmPhone", value: formatPhoneNumber(value), secondary: value)
                }, loginWithPasskey: { [weak self] in
                    #if APP_STORE
                    if #available(macOS 12.0, *), let challengeData = state.passkeyChallengeData {
                        self?.performPasskeyLogin(challengeData: challengeData)
                    }
                    #endif
                })
                #if APP_STORE
                if #available(macOS 12.0, *), state.passkeyChallengeData == nil {
                    self.checkPasskeyAvailability()
                }
                #endif

            case let .confirmationCodeEntry(number, type, _, timeout, nextType, _, _, _):
                switch type {
                case .word, .phrase:
                    step = .word
                case .emailSetupRequired:
                    step = .emailSetup
                default:
                    step = .code
                }
                phone_number?.session.set(number: number)
                switch type {
                case .emailSetupRequired:
                    email_setup?.session.update(locked: state.locked, error: state.emailSetupError, takeNext: { [weak self] email in
                        guard let self else { return }
                        let account = self.account
                        self.modifyState { current in
                            var current = current
                            current.locked = true
                            return current
                        }
                        _ = (sendLoginEmailCode(account: account, email: email)
                            |> deliverOnMainQueue).start(error: { [weak self] error in
                                self?.modifyState { current in
                                    var current = current
                                    current.locked = false
                                    current.emailSetupError = error
                                    return current
                                }
                            }, completed: { [weak self] in
                                self?.modifyState { current in
                                    var current = current
                                    current.locked = false
                                    current.emailSetupError = nil
                                    return current
                                }
                            })
                    }, takeError: { [weak self] in
                        self?.modifyState { current in
                            var current = current
                            current.emailSetupError = nil
                            return current
                        }
                    })

                case .word, .phrase:
                    word?.session.update(locked: state.locked, error: state.codeError, phonenumber: number, timeout: timeout, codeType: type, nextType: nextType, takeNext: { [weak self] code in
                        guard let self else { return }
                        let account = self.account
                        self.modifyState { current in
                            var current = current
                            current.locked = true
                            return current
                        }
                        let signal = authorizeWithCode(accountManager: sharedContext.accountManager, account: account, code: .phoneCode(code), termsOfService: nil, forcedPasswordSetupNotice: { _ in
                            return nil
                        }) |> deliverOnMainQueue

                        self.stepRequestDisposable.set(signal.start(next: { [weak self] value in
                            self?.modifyState { current in
                                var current = current
                                current.locked = false
                                current.codeError = nil
                                current.lockAfterLogin = false
                                return current
                            }
                            switch value {
                            case let .signUp(data):
                                _ = beginSignUp(account: account, data: data).start()
                            case .loggedIn:
                                break
                            }
                        }, error: { [weak self] error in
                            guard let self else { return }
                            let account = self.account
                            self.modifyState { current in
                                var current = current
                                if case .codeExpired = error {
                                    current.codeError = nil
                                    current.error = .timeout
                                } else {
                                    current.codeError = error
                                    current.error = nil
                                }
                                current.locked = false
                                return current
                            }
                            if case .codeExpired = error {
                                _ = (account.postbox.transaction { transaction in
                                    transaction.setState(UnauthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, contents: .empty))
                                }).start()
                            }
                        }))
                    }, takeError: { [weak self] in
                        self?.modifyState { current in
                            var current = current
                            current.codeError = nil
                            return current
                        }
                    }, makeError: { [weak self] error in
                        self?.modifyState { current in
                            var current = current
                            current.codeError = error
                            return current
                        }
                    }, takeReset: {
                    }, takeResend: { [weak self] in
                        self?.publishPrompt("smsAppError")
                    }, takeNextType: { [weak self] in
                        guard let account = self?.account else { return }
                        _ = resendAuthorizationCode(accountManager: sharedContext.accountManager, account: account, apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash, firebaseSecretStream: .single([:])).startStandalone()
                    })

                default:
                    code_entry?.session.update(locked: state.locked, error: state.codeError, number: number, type: type, timeout: timeout, nextType: nextType, takeEdit: { [weak self] in
                        guard let self else { return }
                        self.stepRequestDisposable.set(nil)
                        self.modifyState { current in
                            var current = current
                            current.locked = false
                            current.codeError = nil
                            return current
                        }
                        let account = self.account
                        _ = (account.postbox.transaction { transaction in
                            transaction.setState(UnauthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, contents: .empty))
                        }).start()
                    }, takeNext: { [weak self] code in
                        guard let self else { return }
                        let account = self.account
                        self.modifyState { current in
                            var current = current
                            current.locked = true
                            return current
                        }
                        if case let .email(_, _, _, _, _, setup) = type, setup {
                            self.stepRequestDisposable.set((verifyLoginEmailSetup(account: account, code: .emailCode(code))
                                |> deliverOnMainQueue).start(error: { [weak self] error in
                                    self?.modifyState { current in
                                        var current = current
                                        switch error {
                                        case .invalidCode:
                                            current.codeError = .invalidCode
                                        case .limitExceeded:
                                            current.codeError = .limitExceeded
                                        case .codeExpired:
                                            current.codeError = .codeExpired
                                        case .invalidEmailToken:
                                            current.codeError = .invalidEmailToken
                                        case .emailNotAllowed, .generic, .timeout:
                                            current.codeError = .generic
                                        }
                                        current.locked = false
                                        return current
                                    }
                                }, completed: { [weak self] in
                                    self?.modifyState { current in
                                        var current = current
                                        current.locked = false
                                        current.codeError = nil
                                        current.lockAfterLogin = false
                                        return current
                                    }
                                }))
                            return
                        }

                        let authorizationCode: AuthorizationCode
                        if case .email = type {
                            authorizationCode = .emailVerification(.emailCode(code))
                        } else {
                            authorizationCode = .phoneCode(code)
                        }

                        let signal = authorizeWithCode(accountManager: sharedContext.accountManager, account: account, code: authorizationCode, termsOfService: nil, forcedPasswordSetupNotice: { _ in
                            return nil
                        }) |> deliverOnMainQueue

                        self.stepRequestDisposable.set(signal.start(next: { [weak self] value in
                            self?.modifyState { current in
                                var current = current
                                current.locked = false
                                current.codeError = nil
                                current.lockAfterLogin = false
                                return current
                            }
                            switch value {
                            case let .signUp(data):
                                _ = beginSignUp(account: account, data: data).start()
                            case .loggedIn:
                                break
                            }
                        }, error: { [weak self] error in
                            guard let self else { return }
                            let account = self.account
                            self.modifyState { current in
                                var current = current
                                if case .codeExpired = error {
                                    current.codeError = nil
                                    current.error = .timeout
                                } else {
                                    current.codeError = error
                                    current.error = nil
                                }
                                current.locked = false
                                return current
                            }
                            if case .codeExpired = error {
                                _ = (account.postbox.transaction { transaction in
                                    transaction.setState(UnauthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, contents: .empty))
                                }).start()
                            }
                        }))
                    }, takeResend: { [weak self] in
                        self?.publishPrompt("smsAppError")
                    }, takeError: { [weak self] in
                        self?.modifyState { current in
                            var current = current
                            current.codeError = nil
                            return current
                        }
                    })
                }

            case let .passwordEntry(hint, number, _, _, _):
                step = .password
                if let number = number {
                    phone_number?.session.set(number: number)
                }
                password_entry?.session.update(locked: state.locked, error: state.passwordError, hint: hint, takeNext: { [weak self] password in
                    guard let self else { return }
                    let account = self.account
                    self.modifyState { current in
                        var current = current
                        current.locked = true
                        current.error = nil
                        return current
                    }
                    let signal = authorizeWithPassword(accountManager: sharedContext.accountManager, account: account, password: password, syncContacts: false)
                        |> map { () -> AuthorizationPasswordVerificationError? in
                            return nil
                        }
                        |> `catch` { error -> Signal<AuthorizationPasswordVerificationError?, AuthorizationPasswordVerificationError> in
                            return .single(error)
                        }
                        |> mapError { _ in }
                        |> deliverOnMainQueue

                    self.stepRequestDisposable.set(signal.start(next: { [weak self] error in
                        self?.modifyState { current in
                            var current = current
                            current.locked = false
                            current.lockAfterLogin = error == nil
                            current.passwordError = error
                            return current
                        }
                    }))
                }, takeError: { [weak self] in
                    self?.modifyState { current in
                        var current = current
                        current.locked = false
                        current.passwordError = nil
                        return current
                    }
                }, takeForgot: { [weak self] reset, f in
                    guard let self else { return }
                    if reset {
                        self.publishPrompt("resetAccount")
                    } else {
                        self.modifyState { current in
                            var current = current
                            current.locked = true
                            return current
                        }
                        let signal = self.engine.auth.requestTwoStepVerificationPasswordRecoveryCode() |> deliverOnMainQueue
                        _ = signal.start(next: { [weak self] pattern in
                            self?.modifyState { current in
                                var current = current
                                current.locked = false
                                current.state = .passwordRecovery(hint: hint, number: number, code: nil, emailPattern: pattern, syncContacts: false)
                                return current
                            }
                        }, error: { [weak self] _ in
                            self?.publishPrompt("recoveryMailFailed")
                            self?.modifyState { current in
                                var current = current
                                current.locked = false
                                return current
                            }
                            f()
                        })
                    }
                })

            case let .awaitingAccountReset(protectedUntil, number, _):
                step = .awaitingReset
                awaiting_reset?.session.update(locked: state.locked, protectedUntil: protectedUntil, number: number, takeReset: { [weak self] in
                    self?.publishPrompt("resetAccount")
                })

            case let .passwordRecovery(_, _, _, pattern, _):
                step = .email
                email_recovery?.session.update(locked: state.locked, error: state.emailError, pattern: pattern, takeNext: { [weak self] value in
                    guard let self else { return }
                    let engine = self.engine
                    self.modifyState { current in
                        var current = current
                        current.locked = true
                        current.emailError = nil
                        return current
                    }
                    _ = engine.auth.performPasswordRecovery(code: value, updatedPassword: .none).start(next: { [weak self] data in
                        let auth = loginWithRecoveredAccountData(accountManager: sharedContext.accountManager, account: engine.account, recoveredAccountData: data, syncContacts: false) |> deliverOnMainQueue
                        _ = auth.start(completed: {
                            self?.modifyState { current in
                                var current = current
                                current.locked = false
                                return current
                            }
                        })
                    }, error: { [weak self] error in
                        self?.modifyState { current in
                            var current = current
                            current.locked = false
                            current.emailError = error
                            return current
                        }
                    })
                }, takeError: { [weak self] in
                    self?.modifyState { current in
                        var current = current
                        current.emailError = nil
                        return current
                    }
                }, takeReset: { [weak self] in
                    self?.publishPrompt("emailReset")
                })

            case .signUp:
                step = .signup
                signup?.session.update(state.locked, error: state.signError, takeNext: { [weak self] firstName, lastName, photo in
                    guard let self else { return }
                    let photoData: Data?
                    if let photo = photo {
                        photoData = try? Data(contentsOf: URL(fileURLWithPath: photo))
                    } else {
                        photoData = nil
                    }
                    self.modifyState { current in
                        var current = current
                        current.locked = true
                        return current
                    }
                    let signal = signUpWithName(accountManager: sharedContext.accountManager, account: self.account, firstName: firstName, lastName: lastName, avatarData: photoData, avatarVideo: nil, videoStartTimestamp: nil, forcedPasswordSetupNotice: { _ in
                        return nil
                    }) |> deliverOnMainQueue

                    self.stepRequestDisposable.set(signal.start(error: { [weak self] error in
                        self?.modifyState { current in
                            var current = current
                            current.signError = error
                            current.locked = false
                            return current
                        }
                    }, completed: { [weak self] in
                        self?.modifyState { current in
                            var current = current
                            current.signError = nil
                            current.locked = false
                            current.lockAfterLogin = true
                            return current
                        }
                    }))
                }, takeTerms: {
                })

            case .payment:
                let account = self.account
                _ = (account.postbox.transaction { transaction -> Bool in
                    guard let state = transaction.getState() as? UnauthorizedAccountState, case .payment = state.contents else {
                        return false
                    }
                    transaction.setState(UnauthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, contents: .empty))
                    return true
                } |> deliverOnMainQueue).start(next: { [weak self] didReset in
                    if didReset {
                        self?.publishPrompt("smsFee")
                    }
                })
            }
        }

        if let nextStep = step {
            if state.locked, nextStep != currentStep {
                return
            }
            if nextStep != currentStep {
                currentStep = nextStep
                languageTitle = ""
                languageCode = ""
                publishShellState()
            }
        }
    }

    private func sendCode(_ phoneNumber: String) {
        let logInNumber = formatPhoneNumber(phoneNumber)
        for (number, accountId, isTestingEnvironment) in self.otherAccountPhoneNumbers.1 {
            if isTestingEnvironment == self.account.testingEnvironment && formatPhoneNumber(number) == logInNumber {
                let key = "switch-\(promptId + 1)"
                switchAccounts[key] = accountId
                publishPrompt("alreadyAuthorized", value: key)
                return
            }
        }

        self.stepRequestDisposable.set(nil)
        modifyState { current in
            var current = current
            current.locked = true
            return current
        }
        let signal = sendAuthorizationCode(accountManager: sharedContext.accountManager, account: self.account, phoneNumber: phoneNumber, apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash, pushNotificationConfiguration: nil, firebaseSecretStream: .never(), syncContacts: false, forcedPasswordSetupNotice: { _ in return nil })
            |> map(Optional.init)
            |> mapError(Optional.init)
            |> timeout(20, queue: Queue.mainQueue(), alternate: .fail(nil))
            |> filter { $0 != nil }
            |> map { $0! }
            |> deliverOnMainQueue

        self.actionDisposable.set(signal.start(next: { [weak self] result in
            self?.modifyState(AuthSession.stateAfterSentCode)
            if case let .sentCode(account) = result {
                self?.account = account
            }
        }, error: { [weak self] error in
            guard let self else { return }
            if let error = error {
                self.modifyState { current in
                    var current = current
                    current.error = error
                    current.locked = false
                    return current
                }
            } else {
                self.modifyState(AuthSession.stateAfterSendCodeTimeout)
                self.publishPrompt("connectionError", value: phoneNumber)
            }
        }))
        _ = self.engine.localization.markSuggestedLocalizationAsSeenInteractively(languageCode: Locale.current.languageCode ?? "en").start()
    }

    private func parsePasskeyData(_ passkeyDataString: String) -> PasskeyChallengeData? {
        guard let passkeyData = passkeyDataString.data(using: .utf8) else {
            return nil
        }

        let decodeBase64: (String) -> Data? = { string in
            var string = string.replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            while string.count % 4 != 0 {
                string.append("=")
            }
            return Data(base64Encoded: string)
        }

        guard let params = try? JSONSerialization.jsonObject(with: passkeyData) as? [String: Any],
              let pkDict = params["publicKey"] as? [String: Any],
              let relyingPartyIdentifier = pkDict["rpId"] as? String,
              let challengeBase64 = pkDict["challenge"] as? String,
              let challengeData = decodeBase64(challengeBase64) else {
            return nil
        }

        return PasskeyChallengeData(relyingPartyIdentifier: relyingPartyIdentifier, challengeData: challengeData)
    }

    @available(macOS 12.0, *)
    private func checkPasskeyAvailability() {
        guard !self.passkeyAvailabilityRequested else {
            return
        }
        self.passkeyAvailabilityRequested = true
        let engine = self.engine

        passkeyDisposable.set((engine.auth.requestPasskeyLoginData(apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash)
            |> deliverOnMainQueue).start(next: { [weak self] passkeyDataString in
                guard let self else { return }

                var challengeData: PasskeyChallengeData? = nil
                if let passkeyDataString {
                    challengeData = self.parsePasskeyData(passkeyDataString)
                }

                self.modifyState { current in
                    var current = current
                    current.passkeyChallengeData = challengeData
                    return current
                }

                if let challengeData = challengeData {
                    self.performPasskeyLogin(challengeData: challengeData)
                }
            }))
    }

    @available(macOS 12.0, *)
    private func performPasskeyLogin(challengeData: PasskeyChallengeData) {
        let platformProvider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: challengeData.relyingPartyIdentifier)
        let platformKeyRequest = platformProvider.createCredentialAssertionRequest(challenge: challengeData.challengeData)
        let authController = ASAuthorizationController(authorizationRequests: [platformKeyRequest])
        authController.delegate = self
        authController.presentationContextProvider = self
        authController.performRequests()
    }

    private func loginWithPasskey(_ passkey: AuthorizationPasskeyData) {
        let userHandleComponents = passkey.userHandle.components(separatedBy: ":")
        if userHandleComponents.count >= 2, let odPeerId = Int64(userHandleComponents[1]) {
            let existingAccountSignal = sharedContext.activeAccounts
                |> take(1)
                |> deliverOnMainQueue

            actionDisposable.set(existingAccountSignal.start(next: { [weak self] accounts in
                guard let self else { return }

                if let existingAccount = accounts.accounts.first(where: { $0.1.peerId.id._internalGetInt64Value() == odPeerId }) {
                    if accounts.primary?.id == existingAccount.0 {
                        _ = self.sharedContext.accountManager.transaction({ transaction in
                            transaction.removeAuth()
                        }).start()
                    } else {
                        _ = (self.sharedContext.accountManager.transaction({ transaction in
                            transaction.removeAuth()
                        }) |> deliverOnMainQueue).start(completed: {
                            self.sharedContext.switchToAccount(id: existingAccount.0, action: nil)
                        })
                    }
                    return
                }

                self.performPasskeyAuthorization(passkey: passkey)
            }))
        } else {
            performPasskeyAuthorization(passkey: passkey)
        }
    }

    private func performPasskeyAuthorization(passkey: AuthorizationPasskeyData) {
        modifyState { current in
            var current = current
            current.locked = true
            return current
        }

        let signal = authorizeWithPasskey(
            accountManager: sharedContext.accountManager,
            account: account,
            passkey: passkey,
            foreignDatacenter: nil,
            forcedPasswordSetupNotice: { _ in return nil },
            syncContacts: false
        ) |> deliverOnMainQueue

        actionDisposable.set(signal.start(next: { [weak self] result in
            guard let self else { return }
            self.modifyState { current in
                var current = current
                current.locked = false
                current.tokenAvailable = false
                return current
            }
            self.account = result.updatedAccount
        }, error: { [weak self] error in
            guard let self else { return }
            self.modifyState { current in
                var current = current
                current.locked = false
                return current
            }
            let kind: String
            switch error {
            case .limitExceeded:
                kind = "limitExceeded"
            case .invalidCode:
                kind = "invalidCode"
            case .codeExpired:
                kind = "codeExpired"
            default:
                kind = "unknown"
            }
            self.publishPrompt("passkeyError", value: kind)
        }))
    }
}

@available(macOS 12.0, *)
extension AuthSession: ASAuthorizationControllerDelegate {
    public func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        let encodeBase64URL: (Data) -> String = { data in
            var string = data.base64EncodedString()
            string = string
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
            string = string.replacingOccurrences(of: "=", with: "")
            return string
        }

        if #available(macOS 13.0, *) {
            if let credential = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion {
                guard let clientData = String(data: credential.rawClientDataJSON, encoding: .utf8),
                      let userHandle = String(data: credential.userID, encoding: .utf8) else {
                    return
                }
                let passkey = AuthorizationPasskeyData(
                    id: encodeBase64URL(credential.credentialID),
                    clientData: clientData,
                    authenticatorData: credential.rawAuthenticatorData,
                    signature: credential.signature,
                    userHandle: userHandle
                )
                self.loginWithPasskey(passkey)
            }
        }
    }

    public func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        modifyState { current in
            var current = current
            current.passkeyWindowDismissed = true
            return current
        }
    }
}

@available(macOS 12.0, *)
extension AuthSession: ASAuthorizationControllerPresentationContextProviding {
    public func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        return (stepHostView?.window ?? NSApp.keyWindow ?? NSApp.mainWindow)!
    }
}

private final class AuthHostedControllerView: NSView {
    let controller: ViewController
    var detached: (() -> Void)?

    init(controller: ViewController) {
        self.controller = controller
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        autoresizesSubviews = false
        addSubview(controller.view)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        return true
    }

    override var wantsDefaultClipping: Bool {
        return false
    }

    override func layout() {
        super.layout()
        controller.frame = bounds
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil {
            detached?()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, window.firstResponder == nil || window.firstResponder === window else { return }
        _ = window.makeFirstResponder(controller.firstResponder())
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !controller.view.isHidden else { return nil }
        return super.hitTest(point)
    }
}

private final class AuthStepControl: LoomNativeControl {
    private let slot: AuthHostedControllerView
    private weak var session: AuthSession?
    private var started = false
    private weak var appliedTheme: PresentationTheme?

    var view: NSView { slot }

    init(session: AuthSession, slot: AuthHostedControllerView) {
        self.session = session
        self.slot = slot
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let session else { return }
        if appliedTheme !== presentation {
            appliedTheme = presentation
            session.updateStepThemes(presentation)
        }
        guard !started else { return }
        started = true
        session.stepWillAppear(slot)
    }
}
