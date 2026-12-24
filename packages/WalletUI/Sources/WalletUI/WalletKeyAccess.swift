import Foundation
import LoomUI; import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI
import WalletContext
import PasscodeCore
import LoomCore
import LoomTelegram

func walletWhenWindowCloses(_ window: @escaping () -> PlatformWindow?, _ closed: @escaping () -> Void) -> Disposable {
    let observer = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowWillClose), object: nil, queue: nil) { notification in
        guard let closing = notification.object as? PlatformWindow, closing === window() else { return }
        closed()
    }
    return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
}

@available(macOS 10.15, *)
public final class WalletKeyAccess: LoomBoundLibrary {
    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    public let walletContext: WalletContext
    private let settingsFlow: WalletFlowAuthorization
    private let restoreAuthorization: WalletFlowAuthorization

    private let actionsDisposable = DisposableSet()
    private let recoveryDisposable = MetaDisposable()
    private let backupDisposable = MetaDisposable()
    private let backupAccessDisposable = MetaDisposable()
    private let previousPhraseDisposable = MetaDisposable()

    private weak var screen: LoomScreenController?
    public var snapshot: (() -> WalletContext.State)?
    public var backupInfo: ((Bool) -> WalletContext.WalletInfo?)?
    public var enable: ((String, PasscodeSession) -> Signal<WalletContext.WalletInfo, WalletContext.WalletError>)?
    public var prepare: ((Bool, PasscodeSession) -> Signal<WalletContext.PreparedBackupDisable, WalletContext.WalletError>)?
    public var refresh: ((WalletContext.PreparedBackupDisable, PasscodeSession) -> Signal<WalletContext.PreparedBackupDisable, WalletContext.WalletError>)?
    public var disable: ((WalletContext.PreparedBackupDisable, String?, PasscodeSession) -> Signal<WalletContext.WalletInfo, WalletContext.WalletError>)?
    public var discard: ((WalletContext.PreparedBackupDisable) -> Void)?
    public var previous: ((String) -> Signal<[String], WalletContext.WalletError>?)?
    private let progress = ValuePromise<String>("", ignoreRepeated: true)
    public var progressId: Signal<String, NoError> { progress.get() }
    private(set) lazy var questions = WalletQuestions { [weak self] arguments in
        self?.screen?.handle("question", arguments) ?? false
    }
    private lazy var pending = WalletPendingControl { [weak self] in self?.progress.set($0) }

    private var preparedBackupDisable: WalletContext.PreparedBackupDisable?
    private var isPreparingBackupDisable = false
    private var isDisablingBackup = false
    private var backupWordsClose: (() -> Void)?
    private var backupWordsWindow: (() -> PlatformWindow?)?
    private var disableBackupWalletIdentity: (address: String, publicKey: String)?
    private var disableBackupGeneration: UInt64 = 0
    private var isOpeningPreviousWalletPhrase = false

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let environment: WalletUIEnvironment = arguments.native("environment"),
              let walletContext: WalletContext = arguments.native("wallet") else { return nil }
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.settingsFlow = WalletFlowAuthorization(walletContext: walletContext, reason: walletConfirmAccessFlowReason)
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)
        actionsDisposable.add(previousPhraseDisposable)
        actionsDisposable.add(recoveryDisposable)
        actionsDisposable.add(backupDisposable)
        actionsDisposable.add(backupAccessDisposable)
        actionsDisposable.add(walletWhenWindowCloses({ [weak self] in self?.window }) { [weak self] in self?.questions.refuse() })
    }

    deinit {
        if let prepared = preparedBackupDisable {
            discard?(prepared)
        }
        preparedBackupDisable = nil
        settingsFlow.end()
        restoreAuthorization.end()
        actionsDisposable.dispose()
    }

    public func answer(_ id: Int, _ accepted: Bool, _ choice: Value) { questions.reply(id, accepted: accepted, choice: choice) }
    public func refuse() { questions.refuse() }
    public func attach(_ call: LoomCall) {
        if screen == nil { screen = call.walletScreen }
    }

    var window: PlatformWindow {
        walletUIWindow(context, screen)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        installWalletAuthorizationPrompt(on: libraries)
        screen.libraries = libraries
    }

    public func close() {
        questions.close()
    }

    private func notify(_ notice: String) {
        _ = screen?.handle("notice", [.string(notice)])
    }

    public var backupIdentity: (String, String, Data?, Bool)? {
        disableBackupWalletIdentity.map { ($0.address, $0.publicKey, preparedBackupDisable?.rotation?.newPublicKey, isDisablingBackup) }
    }
    public func walletChanged(_ notifyChange: Bool) {
        dismissBackupWordsFlow()
        if notifyChange { notify("walletChanged") }
    }

    private func setPreparedBackupDisable(_ prepared: WalletContext.PreparedBackupDisable?) {
        if let previous = preparedBackupDisable, previous.id != prepared?.id {
            discard?(previous)
        }
        preparedBackupDisable = prepared
    }

    public func abandonBackupAccess() {
        backupAccessDisposable.set(nil)
        restoreAuthorization.end()
    }

    private func abandonWalletFlow() {
        questions.refuse()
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

    private func disableBackupFailure(_ error: WalletContext.WalletError) -> Value {
        let fiat = snapshot?().fiat
        return .record(LoomRecord(walletErrorFields(error).merging([
            "unitsPerGram": fiat?.selectedRate.flatMap { $0.unitsPerGram.isFinite ? .double($0.unitsPerGram) : nil } ?? .null,
            "currencySymbol": .string(fiat?.selectedCurrency.symbol ?? ""),
        ]) { $1 }))
    }

    private func presentDisableBackupError(_ error: WalletContext.WalletError) {
        if error == .authorizationCancelled {
            settingsFlow.end()
            return
        }
        _ = screen?.handle("disableBackupFailed", [disableBackupFailure(error)])
    }

    private func presentFinalDisableBackupConfirmation(_ prepared: WalletContext.PreparedBackupDisable, _ phraseWindow: PlatformWindow, _ progress: LoomSpinnerBinding, _ dismiss: @escaping () -> Void) {
        let generation = disableBackupGeneration
        questions.ask("finishDisableBackup", .record(["updatesPhrase": .bool(prepared.updateSecretPhrase)])) { [weak self] accepted, _ in
            guard accepted else {
                self?.dismissBackupWordsFlow()
                return
            }
            guard let self, !self.isDisablingBackup, self.disableBackupGeneration == generation, self.preparedBackupDisable?.id == prepared.id else {
                return
            }
            self.isDisablingBackup = true
            let context = self.context
            guard let disable = self.disable else { return }
            let settingsFlow = self.settingsFlow
            self.backupDisposable.set(performWalletAuthorizedOperation(context: context, window: phraseWindow, progress: progress, operation: { password in
                settingsFlow.authorize() |> mapToSignal { disable(prepared, password, $0) }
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
                self.notify("backupDisabled")
            }, failed: { [weak self] error in
                guard let self, self.disableBackupGeneration == generation, self.preparedBackupDisable?.id == prepared.id else {
                    return
                }
                self.isDisablingBackup = false
                if error == .preparedBackupDisableExpired {
                    self.presentDisableBackupAlert(restarting: true, progress: progress)
                    return
                }
                if case let .backupDisableNeedsConfirmation(updated) = error {
                    self.setPreparedBackupDisable(updated)
                    self.presentFinalDisableBackupConfirmation(updated, phraseWindow, progress, dismiss)
                    return
                }
                self.presentDisableBackupError(error)
            }))
        }
    }

    private func presentFinalDisableBackup(_ prepared: WalletContext.PreparedBackupDisable, _ phraseWindow: PlatformWindow, _ progress: LoomSpinnerBinding, _ dismiss: @escaping () -> Void) {
        guard !isDisablingBackup, preparedBackupDisable?.id == prepared.id else {
            return
        }
        let generation = disableBackupGeneration
        isDisablingBackup = true
        guard let refresh else { return }
        backupDisposable.set((walletSpinner(settingsFlow.authorize()
        |> mapToSignal { refresh(prepared, $0) }, progress: progress, window: phraseWindow)
        |> deliverOnMainQueue).start(next: { [weak self] updated in
            guard let self, self.disableBackupGeneration == generation, self.preparedBackupDisable?.id == prepared.id else {
                return
            }
            self.isDisablingBackup = false
            self.setPreparedBackupDisable(updated)
            self.presentFinalDisableBackupConfirmation(updated, phraseWindow, progress, dismiss)
        }, error: { [weak self] error in
            guard let self, self.disableBackupGeneration == generation, self.preparedBackupDisable?.id == prepared.id else {
                return
            }
            self.isDisablingBackup = false
            if error == .preparedBackupDisableExpired {
                self.presentDisableBackupAlert(restarting: true, progress: progress)
                return
            }
            self.presentDisableBackupError(error)
        }))
    }

    private func showReceive(_ targetWindow: PlatformWindow) {
        guard case let .wallet(info) = snapshot?().phase else {
            return
        }
        LoomScreens.present("wallet.receive", context: context, state: ["address": .string(info.address)], native: ["environment": environment, "wallet": walletContext], window: targetWindow)
    }

    private func continueWithPreparedBackupDisable(_ prepared: WalletContext.PreparedBackupDisable, _ targetWindow: PlatformWindow) {
        if let fee = prepared.networkFeeNanograms {
            guard let balance = snapshot?().balance.currentValue else {
                abandonWalletFlow()
                presentDisableBackupError(.network)
                return
            }
            if balance < fee {
                abandonWalletFlow()
                questions.ask("topUpFee", disableBackupFailure(.insufficientBalance(required: fee))) { [weak self] accepted, _ in
                    guard accepted else { return }
                    self?.showReceive(targetWindow)
                }
                return
            }
        }
        let mode = WalletImportMode.verify(prepared.words, keyRotation: prepared.updateSecretPhrase, allowsRepeatedCompletion: true)
        let verify = mode.verification(context: context, wallet: walletContext) { [weak self] window, progress, dismiss in
            self?.presentFinalDisableBackup(prepared, window, progress, dismiss)
        }
        guard let wordsController = LoomScreens.controller("wallet.words", context: context, state: ["replacement": .bool(prepared.updateSecretPhrase)],
                                                          native: ["words": WalletSecretWords(words: prepared.words), "verify": verify], onClose: { [weak self] in
            guard let self, self.preparedBackupDisable?.id == prepared.id else { return }
            self.backupWordsClose = nil
            self.backupWordsWindow = nil
            self.abandonWalletFlow()
        }) as? LoomScreenModal else {
            abandonWalletFlow()
            return
        }
        backupWordsClose = { [weak wordsController] in wordsController?.closeDirectly() }
        backupWordsWindow = { [weak wordsController] in
            wordsController?.window
        }
        LoomScreens.present(wordsController, for: targetWindow)
    }

    private func prepareDisableBackup(_ updateSecretPhrase: Bool, _ replacingWords: Bool, _ targetWindow: PlatformWindow, _ progress: LoomSpinnerBinding) {
        guard !isPreparingBackupDisable else {
            return
        }
        let generation = disableBackupGeneration
        isPreparingBackupDisable = true
        guard let prepare, let discard else { return }
        backupDisposable.set((walletSpinner(settingsFlow.authorize()
        |> mapToSignal { prepare(updateSecretPhrase, $0) }, progress: progress, window: targetWindow)
        |> deliverOnMainQueue).start(next: { [weak self] prepared in
            guard let self, self.disableBackupGeneration == generation else {
                discard(prepared)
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
            self.presentDisableBackupError(error)
        }))
    }

    private func presentDisableBackupTopUp(restarting: Bool) {
        if restarting {
            dismissBackupWordsFlow()
        } else {
            abandonWalletFlow()
        }
        let targetWindow = window
        questions.ask("topUpZeroBalance") { [weak self] accepted, _ in
            guard accepted else { return }
            self?.showReceive(targetWindow)
        }
    }

    private func presentDisableBackupAlert(restarting: Bool, progress: LoomSpinnerBinding? = nil) {
        questions.refuse()
        if restarting, preparedBackupDisable == nil || backupWordsClose == nil {
            return
        }
        guard let info = backupInfo?(false) else {
            return
        }
        let targetWindow = restarting ? (backupWordsWindow?() ?? window) : window
        let updateSecretPhrase = restarting && preparedBackupDisable?.updateSecretPhrase == true
        disableBackupWalletIdentity = (info.address, info.publicKey)
        questions.ask("disableBackup", .record(["updatesPhrase": .bool(updateSecretPhrase)])) { [weak self] accepted, choice in
            guard accepted else {
                if restarting {
                    self?.dismissBackupWordsFlow()
                } else {
                    self?.abandonWalletFlow()
                }
                return
            }
            guard let self else {
                return
            }
            let updateSecretPhrase = choice.isTruthy
            if updateSecretPhrase, self.snapshot?().balance.currentValue.map({ $0 < 500_000 }) == true {
                self.presentDisableBackupTopUp(restarting: restarting)
                return
            }
            self.prepareDisableBackup(updateSecretPhrase, restarting, targetWindow, progress ?? self.pending.progress("disable_backup"))
        }
    }

    private func openBackupPhraseInput(_ expectedAddress: String) {
        guard case let .wallet(info) = snapshot?().phase, info.address == expectedAddress, info.canEnableBackup else {
            return
        }
        abandonWalletFlow()
        let targetWindow = window
        LoomScreens.present("wallet.import", context: context, native: ["wallet": walletContext, "mode": WalletImportMode.enableBackup(expectedAddress: expectedAddress)], window: targetWindow)
    }

    private func enableBackup() {
        guard let info = backupInfo?(true) else {
            return
        }
        guard info.canSign else {
            openBackupPhraseInput(info.address)
            return
        }
        let targetWindow = window
        guard let enable else { return }
        backupDisposable.set((walletSpinner(settingsFlow.authorize()
        |> mapToSignal { enable(info.address, $0) }, progress: pending.progress("enable_backup"), window: targetWindow)
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else {
                return
            }
            self.settingsFlow.end()
            self.notify("backupEnabled")
        }, error: { [weak self] error in
            guard let self else {
                return
            }
            if error == .authorizationCancelled {
                self.settingsFlow.end()
                return
            }
            self.questions.ask("backupFailed", .record(LoomRecord(walletErrorFields(error)))) { [weak self] accepted, choice in
                guard accepted else { return }
                if choice.asString == "retry" {
                    self?.enableBackup()
                } else if choice.asString == "enterPhrase" {
                    self?.openBackupPhraseInput(info.address)
                }
            }
        }))
    }

    public func backup(_ enabling: Bool) {
        guard let info = backupInfo?(enabling) else { return }
        abandonWalletFlow()
        if enabling { return enableBackup() }
        if info.canSign { return presentDisableBackupAlert(restarting: false) }
        let targetWindow = window
        let walletContext = self.walletContext
        let resumeIfReady: () -> Void = { [weak self] in
            guard let self, let current = self.backupInfo?(false), current.canSign,
                  current.address == info.address, current.publicKey == info.publicKey else { return }
            self.presentDisableBackupAlert(restarting: false)
        }
        if info.canExportPhrase {
            backupAccessDisposable.set(walletRestoreSigningAccess(context: context, environment: environment, window: targetWindow, walletContext: walletContext, authorization: restoreAuthorization, progress: pending.progress("disable_backup"), retry: { [weak self] in
                self?.backup(false)
            }, next: {
                resumeIfReady()
            }, failed: {}))
        } else {
            let context = self.context
            questions.ask("enterPhraseForBackup") { accepted, _ in
                guard accepted else { return }
                LoomScreens.present("wallet.import", context: context, state: ["announcesImport": true], native: ["wallet": walletContext, "mode": WalletImportMode.enterRecoveryPhrase], window: targetWindow, onResult: {
                    if $0 == "imported" { delay(0.4, closure: resumeIfReady) }
                })
            }
        }
    }

    public func enterRecoveryPhrase() {
        abandonWalletFlow()
        let context = self.context
        LoomScreens.present("wallet.import", context: context, state: ["announcesImport": true], native: ["wallet": walletContext, "mode": WalletImportMode.enterRecoveryPhrase])
    }

    public func showRecoveryPhrase(_ request: @escaping (String?) -> Signal<[String], WalletContext.WalletError>) {
        abandonWalletFlow()
        let targetWindow = window
        let context = self.context
        let environment = self.environment
        LoomScreens.present("wallet.recoveryWarning", context: context, state: ["mode": "recovery"], window: targetWindow, onResult: { [weak self] _ in
            guard let self else { return }
            self.recoveryDisposable.set(performWalletAuthorizedOperation(context: context, window: targetWindow, progress: self.pending.progress("show_phrase"), operation: request, next: { words in
                LoomScreens.present("wallet.words", context: context, native: ["words": WalletSecretWords(words: words)], window: targetWindow)
            }, failed: { error in
                showWalletErrorNotice("phraseFailed", error, environment: environment, for: targetWindow)
            }))
        })
    }

    public func showPreviousWallet(_ id: String) {
        guard !isOpeningPreviousWalletPhrase, let request = previous?(id) else { return }
        abandonWalletFlow()
        isOpeningPreviousWalletPhrase = true
        let targetWindow = window
        let context = self.context
        let environment = self.environment
        previousPhraseDisposable.set((walletSpinner(request, progress: pending.progress(id), window: targetWindow)
        |> deliverOnMainQueue).start(next: { [weak self] words in
            self?.isOpeningPreviousWalletPhrase = false
            LoomScreens.present("wallet.words", context: context, native: ["words": WalletSecretWords(words: words)], window: targetWindow)
        }, error: { [weak self] error in
            self?.isOpeningPreviousWalletPhrase = false
            showWalletErrorNotice("phraseFailed", error, environment: environment, for: targetWindow)
        }, completed: { [weak self] in
            self?.isOpeningPreviousWalletPhrase = false
        }))
    }

    public func deleteWallet() {
        abandonWalletFlow()
        let targetWindow = window
        let context = self.context
        let environment = self.environment
        let walletContext = self.walletContext
        delay(0.25, closure: {
            WalletLoomScreens.replace(context: context, environment: environment, wallet: walletContext, window: targetWindow)
        })
    }
}
