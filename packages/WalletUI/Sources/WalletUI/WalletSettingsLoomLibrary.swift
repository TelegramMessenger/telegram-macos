import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramTheme
import InputDataUI
import Localization
import WalletContext
import LoomCore
import LoomTelegram

@available(macOS 10.15, *)
private enum WalletBackupAction {
    case enable
    case disable

    func isAvailable(for info: WalletContext.WalletInfo) -> Bool {
        switch self {
        case .enable:
            return info.canEnableBackup
        case .disable:
            return info.backupEnabled
        }
    }
}

func walletDisableBackupConfirmationText(updateSecretPhrase: Bool) -> String {
    return updateSecretPhrase
        ? L.wallet.settingsControllerDisableBackupConfirmUpdatePhrase
        : L.wallet.settingsControllerDisableBackupConfirm
}

@available(macOS 10.15, *)
private func walletPreviousWalletRecords(_ wallets: [WalletContext.PreviousWallet], calendar: Calendar, today: Date) -> [Value] {
    let relativeDays = calendar.dateInterval(of: .day, for: today).map { day in
        calendar.startOfDay(for: day.start.addingTimeInterval(-1)) ..< day.end
    }
    lazy var dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = appAppearance.locale
        formatter.setLocalizedDateFormatFromTemplate("d MMM yyyy")
        return formatter
    }()
    return wallets.map { wallet in
        let date = Date(timeIntervalSince1970: TimeInterval(wallet.lastUsedAt))
        let isRelative = relativeDays?.contains(date) ?? (calendar.isDateInToday(date) || calendar.isDateInYesterday(date))
        return .record([
            "id": .string(wallet.id),
            "address": .string(wallet.address),
            "groups": .list(walletAddressGroups(wallet.address).map(Value.string)),
            "amount": wallet.balance.map { .string(formatTonAmountText($0, maxDecimalPositions: 2)) } ?? .null,
            "lastUsedAt": .int(Int(wallet.lastUsedAt)),
            "date": isRelative ? .null : .string(dateFormatter.string(from: date)),
        ])
    }
}

@available(macOS 10.15, *)
private func walletSettingsRecord(_ walletState: WalletContext.State, previousWallets: [WalletContext.PreviousWallet]) -> Value {
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: Date())
    var record: [String: Value] = [
        "ready": .bool(true),
        "todayStart": .int(Int(today.timeIntervalSince1970)),
        "previous": .list(walletPreviousWalletRecords(previousWallets, calendar: calendar, today: today)),
    ]
    switch walletState.phase {
    case let .wallet(info):
        record["phase"] = .string("wallet")
        record["canSign"] = .bool(info.canSign)
        record["canExportPhrase"] = .bool(info.canExportPhrase)
        record["canEnableBackup"] = .bool(info.canEnableBackup)
        record["backupEnabled"] = .bool(info.backupEnabled)
    case .failed:
        record["phase"] = .string("failed")
    case .restoring:
        record["phase"] = .string("restoring")
    case .creating:
        record["phase"] = .string("creating")
    case .empty:
        record["phase"] = .string("empty")
    }
    return .record(record)
}

@available(macOS 10.15, *)
private final class WalletSettingsLoomFlow {
    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    private let walletContext: WalletContext
    private let settingsFlow: WalletFlowAuthorization
    private let restoreAuthorization: WalletFlowAuthorization

    private let actionsDisposable = DisposableSet()
    private let recoveryDisposable = MetaDisposable()
    private let backupDisposable = MetaDisposable()
    private let backupAccessDisposable = MetaDisposable()
    private let previousWalletsDisposable = MetaDisposable()
    private let previousPhraseDisposable = MetaDisposable()

    private weak var screen: LoomScreenController?
    private var walletState: WalletContext.State
    private var previousWallets: [WalletContext.PreviousWallet] = []
    private var published: Value?
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextSubscriber = 0

    private var preparedBackupDisable: WalletContext.PreparedBackupDisable?
    private var isPreparingBackupDisable = false
    private var isDisablingBackup = false
    private var backupWordsClose: (() -> Void)?
    private var backupWordsWindow: (() -> Window?)?
    private var disableBackupWalletIdentity: (address: String, publicKey: String)?
    private var disableBackupGeneration: UInt64 = 0
    private var isOpeningPreviousWalletPhrase = false

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.settingsFlow = WalletFlowAuthorization(walletContext: walletContext, reason: walletConfirmAccessFlowReason)
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)
        self.walletState = walletContext.stateValue
        actionsDisposable.add(previousWalletsDisposable)
        actionsDisposable.add(previousPhraseDisposable)
        actionsDisposable.add(recoveryDisposable)
        actionsDisposable.add(backupDisposable)
        actionsDisposable.add(backupAccessDisposable)
        actionsDisposable.add((walletContext.state |> deliverOnMainQueue).start(next: { [weak self] walletState in
            self?.walletStateChanged(walletState)
        }))
        reloadPreviousWallets()
    }

    deinit {
        if let prepared = preparedBackupDisable {
            walletContext.discardPreparedBackupDisable(prepared)
        }
        preparedBackupDisable = nil
        settingsFlow.end()
        restoreAuthorization.end()
        actionsDisposable.dispose()
    }

    func attach(_ call: LoomCall) {
        if screen == nil, let view = call.origin as? NSView {
            screen = LoomScreenController.owner(of: view)
        }
    }

    private var window: Window {
        walletUIWindow(context, screen)
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextSubscriber
        nextSubscriber += 1
        subscribers[id] = update
        let value = published ?? walletSettingsRecord(walletState, previousWallets: previousWallets)
        published = value
        update(value)
        return { [weak self] in
            self?.subscribers[id] = nil
        }
    }

    private func publish() {
        let value = walletSettingsRecord(walletState, previousWallets: previousWallets)
        guard value != published else {
            return
        }
        published = value
        subscribers.values.forEach { $0(value) }
    }

    private func reloadPreviousWallets() {
        previousWalletsDisposable.set((walletContext.previousWallets()
        |> deliverOnMainQueue).start(next: { [weak self] wallets in
            guard let self else {
                return
            }
            self.previousWallets = wallets
            self.publish()
        }))
    }

    private func walletStateChanged(_ walletState: WalletContext.State) {
        let previousWalletState = self.walletState
        if case let .wallet(previousInfo) = previousWalletState.phase {
            switch walletState.phase {
            case let .wallet(info) where previousInfo.address == info.address && previousInfo.publicKey == info.publicKey:
                break
            default:
                abandonBackupAccess()
            }
        }
        if previousWalletState.phase != walletState.phase || previousWalletState.walletAddress != walletState.walletAddress { reloadPreviousWallets() }
        self.walletState = walletState
        publish()
        reconcileBackupDisableWalletState(walletState)
    }

    private func setPreparedBackupDisable(_ prepared: WalletContext.PreparedBackupDisable?) {
        if let previous = preparedBackupDisable, previous.id != prepared?.id {
            walletContext.discardPreparedBackupDisable(previous)
        }
        preparedBackupDisable = prepared
    }

    private func abandonBackupAccess() {
        backupAccessDisposable.set(nil)
        restoreAuthorization.end()
    }

    private func abandonWalletFlow() {
        abandonBackupAccess()
        previousPhraseDisposable.set(nil)
        isOpeningPreviousWalletPhrase = false
        disableBackupGeneration &+= 1
        disableBackupWalletIdentity = nil
        backupDisposable.set(nil)
        isPreparingBackupDisable = false
        isDisablingBackup = false
        setPreparedBackupDisable(nil)
        settingsFlow.end()
    }

    private func dismissBackupWordsFlow() {
        let close = backupWordsClose
        backupWordsClose = nil
        backupWordsWindow = nil
        abandonWalletFlow()
        close?()
    }

    private func disableBackupFeeText(_ fee: Int64) -> String {
        var text = formatGramsText(fee, maxDecimalPositions: 5)
        let fiat = walletContext.stateValue.fiat
        if let rate = fiat.selectedRate, rate.unitsPerGram.isFinite, rate.unitsPerGram > 0 {
            if Double(fee) / 1_000_000_000 * rate.unitsPerGram < 0.005 {
                text += " (<\(formatFiatValue(0.01, currencySymbol: fiat.selectedCurrency.symbol)))"
            } else {
                text += " (~\(formatTonFiatValue(fee, rate: rate.unitsPerGram, currencySymbol: fiat.selectedCurrency.symbol)))"
            }
        }
        return text
    }

    private func disableBackupErrorMessage(_ error: WalletContext.WalletError?) -> (title: String, text: String) {
        switch error {
        case .proofInvalid?:
            return (L.wallet.settingsControllerErrorProofInvalidTitle, L.wallet.settingsControllerErrorProofInvalid)
        case .proofExpired?:
            return (L.wallet.settingsControllerErrorProofExpiredTitle, L.wallet.settingsControllerErrorProofExpired)
        case .rotationNotFound?:
            return (L.wallet.settingsControllerErrorRotationPendingTitle, L.wallet.settingsControllerErrorRotationPending)
        case .keyRotationFailed?:
            return (L.wallet.settingsControllerErrorKeyRotationFailedTitle, L.wallet.settingsControllerErrorKeyRotationFailed)
        case let .insufficientBalance(required)?:
            return (L.wallet.settingsControllerErrorInsufficientBalanceTitle, L.wallet.settingsControllerErrorInsufficientBalance(disableBackupFeeText(required)))
        default:
            return error.flatMap(walletAuthorizationErrorMessage)
                ?? (L.wallet.settingsControllerErrorDisableBackupTitle, L.wallet.settingsControllerErrorDisableBackup)
        }
    }

    private func presentDisableBackupError(_ error: WalletContext.WalletError, _ targetWindow: Window) {
        if error == .authorizationCancelled {
            settingsFlow.end()
            return
        }
        let message = disableBackupErrorMessage(error)
        environment.alert(for: targetWindow, header: message.title, info: message.text)
    }

    private func presentFinalDisableBackupConfirmation(_ prepared: WalletContext.PreparedBackupDisable, _ phraseWindow: Window, _ dismiss: @escaping () -> Void) {
        let information = walletDisableBackupConfirmationText(updateSecretPhrase: prepared.updateSecretPhrase)
        let generation = disableBackupGeneration
        environment.verifyAlert(for: phraseWindow, header: L.wallet.settingsControllerDisableBackupConfirmTitle, information: information, ok: L.wallet.settingsControllerDisable, cancel: L.wallet.settingsControllerCancel, successHandler: { [weak self] _ in
            guard let self, !self.isDisablingBackup, self.disableBackupGeneration == generation, self.preparedBackupDisable?.id == prepared.id else {
                return
            }
            self.isDisablingBackup = true
            let context = self.context
            let walletContext = self.walletContext
            let settingsFlow = self.settingsFlow
            self.backupDisposable.set(performWalletAuthorizedOperation(context: context, environment: self.environment, window: phraseWindow, operation: { password in
                settingsFlow.authorize()
                |> mapToSignal { session in
                    walletContext.disableBackup(prepared, password: password, session: session)
                }
            }, next: { [weak self] _ in
                guard let self, self.disableBackupGeneration == generation, self.preparedBackupDisable?.id == prepared.id else {
                    return
                }
                self.isDisablingBackup = false
                self.disableBackupWalletIdentity = nil
                self.settingsFlow.end()
                self.preparedBackupDisable = nil
                self.backupWordsClose = nil
                self.backupWordsWindow = nil
                dismiss()
                self.environment.showModalText(for: self.window, text: L.wallet.settingsControllerBackupDisabledNotice, title: L.wallet.settingsControllerBackupDisabled)
            }, failed: { [weak self] error in
                guard let self, self.disableBackupGeneration == generation, self.preparedBackupDisable?.id == prepared.id else {
                    return
                }
                self.isDisablingBackup = false
                if error == .preparedBackupDisableExpired {
                    self.presentDisableBackupAlert(restarting: true)
                    return
                }
                if case let .backupDisableNeedsConfirmation(updated) = error {
                    self.setPreparedBackupDisable(updated)
                    self.presentFinalDisableBackupConfirmation(updated, phraseWindow, dismiss)
                    return
                }
                self.presentDisableBackupError(error, phraseWindow)
            }))
        }, cancelHandler: { [weak self] in
            self?.dismissBackupWordsFlow()
        })
    }

    private func presentFinalDisableBackup(_ prepared: WalletContext.PreparedBackupDisable, _ phraseWindow: Window, _ dismiss: @escaping () -> Void) {
        guard !isDisablingBackup, preparedBackupDisable?.id == prepared.id else {
            return
        }
        let generation = disableBackupGeneration
        isDisablingBackup = true
        let walletContext = self.walletContext
        backupDisposable.set((walletModalProgress(signal: settingsFlow.authorize()
        |> mapToSignal { session in
            walletContext.refreshPreparedBackupDisable(prepared, session: session)
        }, for: phraseWindow)
        |> deliverOnMainQueue).start(next: { [weak self] updated in
            guard let self, self.disableBackupGeneration == generation, self.preparedBackupDisable?.id == prepared.id else {
                return
            }
            self.isDisablingBackup = false
            self.setPreparedBackupDisable(updated)
            self.presentFinalDisableBackupConfirmation(updated, phraseWindow, dismiss)
        }, error: { [weak self] error in
            guard let self, self.disableBackupGeneration == generation, self.preparedBackupDisable?.id == prepared.id else {
                return
            }
            self.isDisablingBackup = false
            if error == .preparedBackupDisableExpired {
                self.presentDisableBackupAlert(restarting: true)
                return
            }
            self.presentDisableBackupError(error, phraseWindow)
        }))
    }

    private func showReceive(_ targetWindow: Window) {
        guard case let .wallet(info) = walletContext.stateValue.phase else {
            return
        }
        if let controller = WalletReceiveController(context: context, environment: environment, walletContext: walletContext, address: info.address) {
            showModal(with: controller, for: targetWindow)
        }
    }

    private func continueWithPreparedBackupDisable(_ prepared: WalletContext.PreparedBackupDisable, _ targetWindow: Window) {
        if let fee = prepared.networkFeeNanograms {
            guard let balance = walletContext.stateValue.balance.currentValue else {
                abandonWalletFlow()
                presentDisableBackupError(.network, targetWindow)
                return
            }
            if balance < fee {
                abandonWalletFlow()
                let message = disableBackupErrorMessage(.insufficientBalance(required: fee))
                environment.verifyAlert(for: targetWindow, header: message.title, information: message.text, ok: L.wallet.settingsControllerTopUp, cancel: L.wallet.settingsControllerNotNow, successHandler: { [weak self] _ in
                    self?.showReceive(targetWindow)
                })
                return
            }
        }
        guard let (wordsController, dismissWords) = WalletBackupDisableWordsController(context: context, environment: environment, walletContext: walletContext, words: prepared.words, updateSecretPhrase: prepared.updateSecretPhrase, onVerified: { [weak self] phraseWindow, dismiss in
            self?.presentFinalDisableBackup(prepared, phraseWindow, dismiss)
        }, dismissed: { [weak self] in
            guard let self, self.preparedBackupDisable?.id == prepared.id else {
                return
            }
            self.backupWordsClose = nil
            self.backupWordsWindow = nil
            self.abandonWalletFlow()
        }) else {
            abandonWalletFlow()
            return
        }
        backupWordsClose = dismissWords
        backupWordsWindow = { [weak wordsController] in
            wordsController?.window
        }
        showModal(with: wordsController, for: targetWindow)
    }

    private func prepareDisableBackup(_ updateSecretPhrase: Bool, _ replacingWords: Bool, _ targetWindow: Window) {
        guard !isPreparingBackupDisable else {
            return
        }
        let generation = disableBackupGeneration
        isPreparingBackupDisable = true
        let walletContext = self.walletContext
        backupDisposable.set((walletModalProgress(signal: settingsFlow.authorize()
        |> mapToSignal { session in
            walletContext.prepareDisableBackup(updateSecretPhrase: updateSecretPhrase, session: session)
        }, for: targetWindow)
        |> deliverOnMainQueue).start(next: { [weak self] prepared in
            guard let self, self.disableBackupGeneration == generation else {
                walletContext.discardPreparedBackupDisable(prepared)
                return
            }
            self.isPreparingBackupDisable = false
            self.setPreparedBackupDisable(prepared)
            if replacingWords {
                let close = self.backupWordsClose
                self.backupWordsClose = nil
                self.backupWordsWindow = nil
                close?()
                self.continueWithPreparedBackupDisable(prepared, self.window)
            } else {
                self.continueWithPreparedBackupDisable(prepared, targetWindow)
            }
        }, error: { [weak self] error in
            guard let self, self.disableBackupGeneration == generation else {
                return
            }
            self.isPreparingBackupDisable = false
            self.presentDisableBackupError(error, targetWindow)
        }))
    }

    private func presentDisableBackupTopUp(restarting: Bool) {
        if restarting {
            dismissBackupWordsFlow()
        } else {
            abandonWalletFlow()
        }
        let targetWindow = window
        environment.verifyAlert(for: targetWindow, header: L.wallet.settingsControllerDisableBackupConfirmTitle, information: L.wallet.settingsControllerDisableBackupZeroBalance, ok: L.wallet.settingsControllerTopUp, cancel: L.wallet.settingsControllerCancel, successHandler: { [weak self] _ in
            self?.showReceive(targetWindow)
        })
    }

    private func presentDisableBackupAlert(restarting: Bool) {
        if restarting, preparedBackupDisable == nil || backupWordsClose == nil {
            return
        }
        guard walletContext.stateValue.activeOperation == nil,
              case let .wallet(info) = walletContext.stateValue.phase,
              info.backupEnabled else {
            return
        }
        let targetWindow = restarting ? (backupWordsWindow?() ?? window) : window
        let updateSecretPhrase = restarting && preparedBackupDisable?.updateSecretPhrase == true
        disableBackupWalletIdentity = (info.address, info.publicKey)
        environment.verifyAlert(for: targetWindow, header: L.wallet.settingsControllerDisableBackupConfirmTitle, information: L.wallet.settingsControllerDisableBackupManualRecovery, ok: L.wallet.settingsControllerDisable, cancel: L.wallet.settingsControllerCancel, option: L.wallet.settingsControllerUpdateSecretPhrase, optionIsSelected: updateSecretPhrase, successHandler: { [weak self] updateSecretPhrase in
            guard let self else {
                return
            }
            if updateSecretPhrase, walletDisableBackupRequiresTopUp(self.walletContext.stateValue) {
                self.presentDisableBackupTopUp(restarting: restarting)
                return
            }
            self.prepareDisableBackup(updateSecretPhrase, restarting, targetWindow)
        }, cancelHandler: { [weak self] in
            if restarting {
                self?.dismissBackupWordsFlow()
            } else {
                self?.abandonWalletFlow()
            }
        })
    }

    private func reconcileBackupDisableWalletState(_ walletState: WalletContext.State) {
        guard let identity = disableBackupWalletIdentity else {
            return
        }
        switch walletState.phase {
        case .restoring, .creating:
            return
        case let .wallet(info):
            if info.address == identity.address {
                if info.publicKey == identity.publicKey {
                    if !info.backupEnabled, !isDisablingBackup {
                        dismissBackupWordsFlow()
                    }
                    return
                }
                if let newPublicKey = preparedBackupDisable?.rotation?.newPublicKey,
                   info.publicKey == newPublicKey.map({ String(format: "%02x", $0) }).joined() {
                    return
                }
            }
        case .empty, .failed:
            break
        }
        let targetWindow = backupWordsWindow?() ?? window
        dismissBackupWordsFlow()
        environment.alert(for: targetWindow, header: L.wallet.settingsControllerWalletChanged, info: L.wallet.settingsControllerWalletChangedInfo)
    }

    private func openBackupPhraseInput(_ expectedAddress: String) {
        guard case let .wallet(info) = walletContext.stateValue.phase, info.address == expectedAddress, info.canEnableBackup else {
            return
        }
        abandonWalletFlow()
        let targetWindow = window
        let environment = self.environment
        if let controller = WalletImportController(context: context, environment: environment, walletContext: walletContext, mode: .enableBackup(expectedAddress: expectedAddress), onImported: {
            environment.showModalText(for: targetWindow, text: L.wallet.settingsControllerBackupEnabledNotice, title: L.wallet.settingsControllerBackupEnabled)
        }) {
            showModal(with: controller, for: targetWindow)
        }
    }

    private func enableBackup() {
        guard walletContext.stateValue.activeOperation == nil,
              case let .wallet(info) = walletContext.stateValue.phase,
              info.canEnableBackup else {
            return
        }
        guard info.canSign else {
            openBackupPhraseInput(info.address)
            return
        }
        let targetWindow = window
        let walletContext = self.walletContext
        backupDisposable.set((walletModalProgress(signal: settingsFlow.authorize()
        |> mapToSignal { session in
            walletContext.enableBackup(expectedAddress: info.address, session: session)
        }, for: targetWindow)
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else {
                return
            }
            self.settingsFlow.end()
            self.environment.showModalText(for: targetWindow, text: L.wallet.settingsControllerBackupEnabledNotice, title: L.wallet.settingsControllerBackupEnabled)
        }, error: { [weak self] error in
            guard let self else {
                return
            }
            if error == .authorizationCancelled {
                self.settingsFlow.end()
            }
            presentWalletBackupEnableError(environment: self.environment, error, window: targetWindow, retry: { [weak self] in
                self?.enableBackup()
            }, enterSecretPhrase: { [weak self] in
                self?.openBackupPhraseInput(info.address)
            })
        }))
    }

    private func performBackupAction(_ action: WalletBackupAction) {
        switch action {
        case .enable:
            enableBackup()
        case .disable:
            presentDisableBackupAlert(restarting: false)
        }
    }

    private func beginBackupAction(_ action: WalletBackupAction) {
        guard walletContext.stateValue.activeOperation == nil,
              case let .wallet(info) = walletContext.stateValue.phase,
              action.isAvailable(for: info) else {
            return
        }
        abandonWalletFlow()
        if case .enable = action {
            enableBackup()
            return
        }
        if info.canSign {
            performBackupAction(action)
            return
        }
        let targetWindow = window
        let walletContext = self.walletContext
        let resumeIfReady: () -> Void = { [weak self] in
            guard walletContext.stateValue.activeOperation == nil,
                  case let .wallet(current) = walletContext.stateValue.phase,
                  current.address == info.address, current.publicKey == info.publicKey,
                  current.canSign, action.isAvailable(for: current) else {
                return
            }
            self?.performBackupAction(action)
        }
        if info.canExportPhrase {
            backupAccessDisposable.set(walletRestoreSigningAccess(context: context, environment: environment, window: targetWindow, walletContext: walletContext, authorization: restoreAuthorization, retry: { [weak self] in
                self?.beginBackupAction(action)
            }, next: {
                resumeIfReady()
            }, failed: {}))
        } else {
            let context = self.context
            let environment = self.environment
            environment.verifyAlert(for: targetWindow, header: L.wallet.settingsControllerSecretPhraseRequired, information: L.wallet.settingsControllerSecretPhraseRequiredForBackup, ok: L.wallet.settingsControllerProceed, cancel: L.wallet.settingsControllerCancel, successHandler: { _ in
                if let controller = WalletImportController(context: context, environment: environment, walletContext: walletContext, mode: .enterRecoveryPhrase, onImported: {
                    environment.showModalText(for: targetWindow, text: L.wallet.settingsControllerWalletImportedInfo, title: L.wallet.settingsControllerWalletImported)
                    delay(0.4, closure: {
                        resumeIfReady()
                    })
                }) {
                    showModal(with: controller, for: targetWindow)
                }
            })
        }
    }

    func enableBackupAction() {
        beginBackupAction(.enable)
    }

    func disableBackupAction() {
        beginBackupAction(.disable)
    }

    func enterRecoveryPhrase() {
        guard walletContext.stateValue.activeOperation == nil else {
            return
        }
        abandonWalletFlow()
        let context = self.context
        let environment = self.environment
        if let controller = WalletImportController(context: context, environment: environment, walletContext: walletContext, mode: .enterRecoveryPhrase, onImported: {
            environment.showModalText(for: context.window, text: L.wallet.settingsControllerWalletImportedInfo, title: L.wallet.settingsControllerWalletImported)
        }) {
            showModal(with: controller, for: context.window)
        }
    }

    func showRecoveryPhrase() {
        guard case let .wallet(info) = walletContext.stateValue.phase, info.canRevealPhrase else {
            return
        }
        abandonWalletFlow()
        let targetWindow = window
        let context = self.context
        let environment = self.environment
        let walletContext = self.walletContext
        guard let info = WalletInfoController(context: context, environment: environment, walletContext: walletContext, mode: .recovery, completion: { [weak self] in
            self?.recoveryDisposable.set(performWalletAuthorizedOperation(context: context, environment: environment, window: targetWindow, operation: { password in
                walletContext.recoveryPhrase(password: password)
            }, next: { words in
                if let wordsController = WalletWordsController(context: context, environment: environment, walletContext: walletContext, words: words, dismissOnBackgroundOrLock: true) {
                    showModal(with: wordsController, for: targetWindow)
                }
            }, failed: { error in
                presentWalletAuthorizationError(environment: environment, error, window: targetWindow, fallbackTitle: L.wallet.settingsControllerShowSecretPhraseFailed, fallbackText: L.wallet.settingsControllerCheckNetwork)
            }))
        }) else {
            return
        }
        showModal(with: info, for: targetWindow)
    }

    func showPreviousWallet(_ id: String) {
        guard !isOpeningPreviousWalletPhrase,
              walletContext.stateValue.activeOperation == nil,
              let wallet = walletUniquePreviousWallets(previousWallets).first(where: { $0.id == id }) else {
            return
        }
        abandonWalletFlow()
        isOpeningPreviousWalletPhrase = true
        let targetWindow = window
        let context = self.context
        let environment = self.environment
        let walletContext = self.walletContext
        previousPhraseDisposable.set((walletModalProgress(signal: walletContext.previousWalletRecoveryPhrase(id: wallet.id), for: targetWindow)
        |> deliverOnMainQueue).start(next: { [weak self] words in
            self?.isOpeningPreviousWalletPhrase = false
            if let wordsController = WalletWordsController(context: context, environment: environment, walletContext: walletContext, words: words, dismissOnBackgroundOrLock: true) {
                showModal(with: wordsController, for: targetWindow)
            }
        }, error: { [weak self] error in
            self?.isOpeningPreviousWalletPhrase = false
            presentWalletAuthorizationError(environment: environment, error, window: targetWindow, fallbackTitle: L.wallet.settingsControllerShowSecretPhraseFailed, fallbackText: L.wallet.settingsControllerCheckNetwork)
        }, completed: { [weak self] in
            self?.isOpeningPreviousWalletPhrase = false
        }))
    }

    func deleteWallet() {
        abandonWalletFlow()
        let targetWindow = window
        let context = self.context
        let environment = self.environment
        let walletContext = self.walletContext
        delay(0.25, closure: {
            if let replaceController = WalletReplaceController(context: context, environment: environment, walletContext: walletContext) {
                showModal(with: replaceController, for: targetWindow)
            }
        })
    }

    func confirm(_ call: LoomCall, title: String, text: String, ok: String, cancel: String, event: String) {
        environment.verifyAlert(for: window, header: title, information: text, ok: ok, cancel: cancel, successHandler: { _ in
            call.send(event, [])
        })
    }
}

@available(macOS 10.15, *)
func walletSettingsLoomLibrary(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext) -> LoomLibraries {
    let flow = WalletSettingsLoomFlow(context: context, environment: environment, walletContext: walletContext)
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    libraries.implementSource("wallet.settings") { _, call, update in
        flow.attach(call)
        return flow.subscribe(update)
    }
    libraries.implementAction("wallet.showPhrase") { _, call in
        flow.attach(call)
        flow.showRecoveryPhrase()
    }
    libraries.implementAction("wallet.enterPhrase") { _, call in
        flow.attach(call)
        flow.enterRecoveryPhrase()
    }
    libraries.implementAction("wallet.enableBackup") { _, call in
        flow.attach(call)
        flow.enableBackupAction()
    }
    libraries.implementAction("wallet.disableBackup") { _, call in
        flow.attach(call)
        flow.disableBackupAction()
    }
    libraries.implementAction("wallet.delete") { _, call in
        flow.attach(call)
        flow.deleteWallet()
    }
    libraries.implementAction("wallet.openPrevious") { args, call in
        flow.attach(call)
        flow.showPreviousWallet(args.first?.text ?? "")
    }
    libraries.implementAction("wallet.confirm") { args, call in
        guard args.count == 5 else { return }
        flow.attach(call)
        flow.confirm(call, title: args[1].text, text: args[2].text, ok: args[3].text, cancel: args[4].text, event: args[0].text)
    }
    return libraries
}
