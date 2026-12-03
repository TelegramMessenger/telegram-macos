import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import TelegramContext
import InputDataUI
import Localization
import WalletContext
import PasscodeCore
import LoomCore
import LoomTelegram

@available(macOS 10.15, *)
private final class WalletReplaceFlow {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    let walletContext: WalletContext
    let createFlow: WalletFlowAuthorization
    let replaceDisposable = MetaDisposable()
    let creationWatchDisposable = MetaDisposable()
    private var isCreating = false

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.createFlow = WalletFlowAuthorization(walletContext: walletContext, reason: walletConfirmAccessFlowReason)
    }

    deinit {
        createFlow.end()
        replaceDisposable.dispose()
        creationWatchDisposable.dispose()
    }

    private func complete(_ toastTitle: String, _ toastText: String, _ targetWindow: Window) {
        let context = self.context
        let environment = self.environment
        let walletContext = self.walletContext
        _ = (ApplicationSpecificNotice.resetWalletGramTooltip(accountManager: context.sharedContext.accountManager)
        |> deliverOnMainQueue).startStandalone(next: {
            closeAllModals(window: targetWindow)
            environment.showModalText(for: targetWindow, text: toastText, title: toastTitle)
            showWallet(context: context, environment: environment, walletContext: walletContext, for: targetWindow)
        })
    }

    func create(window targetWindow: Window, failedEvent: @escaping () -> Void) {
        guard !isCreating, walletContext.stateValue.activeOperation == nil else {
            failedEvent()
            return
        }
        isCreating = true
        let walletContext = self.walletContext
        let createFlow = self.createFlow
        let createdWallet = Atomic<WalletContext.WalletInfo?>(value: nil)
        let finishOnce = Atomic<Bool>(value: false)
        let finishCreation: () -> Void = { [weak self] in
            guard !finishOnce.swap(true) else { return }
            createFlow.end()
            self?.complete(L.wallet.replaceControllerCreatedTitle, L.wallet.replaceControllerCreatedInfo, targetWindow)
        }
        creationWatchDisposable.set((walletContext.state
        |> filter { state in
            guard let created = createdWallet.with({ $0 }), state.activeOperation == nil else { return false }
            guard case let .wallet(info) = state.phase else { return false }
            return info.address == created.address && info.publicKey == created.publicKey && info.canSign
        }
        |> take(1)
        |> deliverOnMainQueue).start(next: { _ in
            finishCreation()
        }))
        replaceDisposable.set(performWalletAuthorizedOperation(context: context, environment: environment, window: targetWindow, showsProgress: false, operation: { password in
            let creation: Signal<WalletContext.WalletInfo, WalletContext.WalletError>
            if let created = createdWallet.with({ $0 }) {
                creation = .single(created)
            } else {
                creation = createFlow.authorize()
                |> mapToSignal { session in
                    walletContext.createWallet(password: password, session: session)
                }
            }
            return creation
            |> deliverOnMainQueue
            |> mapToSignal { created -> Signal<WalletContext.WalletInfo, WalletContext.WalletError> in
                _ = createdWallet.swap(created)
                return createFlow.authorize()
                |> mapToSignal { session in
                    walletContext.completeWalletCreation(created, password: password, session: session)
                }
            }
        }, next: { _ in
            finishCreation()
        }, failed: { [weak self] error in
            guard let self, !finishOnce.with({ $0 }) else { return }
            self.creationWatchDisposable.set(nil)
            if error == .authorizationCancelled {
                createFlow.end()
            }
            self.isCreating = false
            failedEvent()
            presentWalletAuthorizationError(environment: self.environment, error, window: targetWindow, fallbackTitle: L.wallet.replaceControllerReplaceFailedTitle, fallbackText: L.wallet.replaceControllerCheckConnection)
        }))
    }

    func importExisting(window targetWindow: Window) {
        guard !isCreating else { return }
        if let controller = WalletImportController(context: context, environment: environment, walletContext: walletContext, onImported: { [weak self] in
            self?.complete(L.wallet.replaceControllerImportedTitle, L.wallet.replaceControllerImportedInfo, targetWindow)
        }) {
            showModal(with: controller, for: targetWindow)
        }
    }
}

@available(macOS 10.15, *)
func walletReplaceLoomLibrary(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext) -> LoomLibraries {
    let flow = WalletReplaceFlow(context: context, environment: environment, walletContext: walletContext)
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    func window(_ call: LoomCall) -> Window {
        walletUIWindow(context, (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) })
    }
    libraries.implementAction("wallet.createNew") { args, call in
        let event = args[0].text
        flow.create(window: window(call), failedEvent: { call.send(event, []) })
    }
    libraries.implementAction("wallet.importExisting") { _, call in
        flow.importExisting(window: window(call))
    }
    return libraries
}
