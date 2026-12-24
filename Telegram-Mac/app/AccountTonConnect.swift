import PlatformServices
import Foundation
import SwiftSignalKit
import TelegramContext
import WalletContext
import WalletUI
import WebAppUI
import InputDataUI

@available(macOS 10.15, *)
final class AccountTonConnect: Disposable {
    private let context: AccountContext
    private var window: PlatformWindow { context.window }
    private let presentation = MetaDisposable()
    private let operation = MetaDisposable()
    private var requestId: String?
    private var dismiss: (() -> Void)?
    private var diagnosticId: UUID?
    private var closeDiagnostic: (() -> Void)?
    private var closing = false
    private var cancelled = false
    private var completion: ((Result<Void, WalletContext.WalletError>) -> Void)?
    private var latestState: WalletContext.TonConnectState?
    private var returnTarget: WalletContext.TonConnectReturn?

    init(context: AccountContext, wallet: WalletContext) {
        self.context = context
        presentation.set((wallet.tonConnectState |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.update(state, walletContext: wallet)
        }))
    }

    func dispose() {
        presentation.dispose()
        operation.dispose()
        dismiss?()
        dismiss = nil
        closeDiagnostic?()
        closeDiagnostic = nil
    }

    private func diagnosticText(_ failure: TonConnectFailure) -> String {
        switch failure {
        case .unavailable: return L.wallet.tonConnectErrorUnavailable
        case .invalidLink: return L.wallet.tonConnectErrorInvalidLink
        case .conflictingLink: return L.wallet.tonConnectErrorConflictingLink
        case .invalidManifest: return L.wallet.tonConnectErrorInvalidManifest
        case .wrongNetwork: return L.wallet.tonConnectErrorWrongNetwork
        case .bridgeUnavailable: return L.wallet.tonConnectErrorBridgeUnavailable
        case .outcomeUnknown: return L.wallet.tonConnectErrorOutcomeUnknown
        case .keyMismatch: return L.wallet.tonConnectErrorKeyMismatch
        case .expired: return L.wallet.tonConnectErrorExpired
        case .handledElsewhere: return L.wallet.tonConnectErrorHandledElsewhere
        case .insufficientBalance: return L.wallet.tonConnectErrorInsufficientBalance
        }
    }

    private func update(_ state: WalletContext.TonConnectState, walletContext: WalletContext) {
        let isWalletAvailable = self.context.appConfiguration.isWalletAvailable
        self.latestState = state
        if !state.presentationEnabled || self.diagnosticId != state.diagnostic?.id {
            let close = self.closeDiagnostic
            self.closeDiagnostic = nil
            self.diagnosticId = nil
            close?()
        }
        if isWalletAvailable, state.presentationEnabled, let diagnostic = state.diagnostic, self.diagnosticId != diagnostic.id {
            self.diagnosticId = diagnostic.id
            let message = self.diagnosticText(diagnostic.failure)
            if let requestId = diagnostic.requestId {
                let data = ModalAlertData(title: nil, info: message, ok: L.wallet.tonConnectRetry, mode: .confirm(text: L.alert.cancel, isThird: false))
                var handled = false
                let close = showDismissableModalAlert(for: self.window, data: data, completion: { [weak walletContext] _ in
                    handled = true
                    walletContext?.retryTonConnectRequest(id: requestId)
                }, cancel: { [weak walletContext] in
                    handled = true
                    walletContext?.closeTonConnectPresentation(id: requestId)
                }, onDeinit: { [weak walletContext] in
                    if !handled {
                        walletContext?.closeTonConnectPresentation(id: requestId)
                    }
                })
                self.closeDiagnostic = {
                    handled = true
                    close()
                }
            } else {
                let diagnosticId = diagnostic.id
                self.closeDiagnostic = showDismissableModalAlert(for: self.window, data: ModalAlertData(title: nil, info: message), onDeinit: { [weak walletContext] in
                    walletContext?.dismissTonConnectDiagnostic(id: diagnosticId)
                })
            }
        }
        guard state.presentationEnabled, let active = state.active else {
            self.dismissController(walletContext: walletContext)
            return
        }
        if self.closing {
            return
        }
        if let previousId = self.requestId, previousId != active.id {
            self.dismissController(walletContext: walletContext)
            return
        }
        guard isWalletAvailable || self.requestId == active.id else {
            return
        }
        switch active.status {
        case .ready:
            guard self.requestId == nil else {
                return
            }
            let subject: WalletTonConnectSubject
            switch active.content {
            case let .connect(request):
                subject = .connection(request)
            case let .operation(request): subject = .operation(request)
            case let .signData(request):
                subject = .operation(WalletContext.TonConnectOperationRequest(
                    id: request.id,
                    applicationName: request.applicationName,
                    domain: request.domain,
                    icon: request.icon,
                    method: .signData,
                    messages: [],
                    feeNanograms: nil,
                    validUntil: nil,
                    relayerWillSubmit: false,
                    needsWalletStateInit: false,
                    warnings: [],
                    actions: [],
                    signData: request
                ))
            }
            self.requestId = active.id
            self.cancelled = false
            let approval = WalletApproval(context: self.context, environment: makeAppWalletUIEnvironment(self.context), wallet: walletContext, subject: subject, showSuccess: BrowserStateContext.focusedWindow(for: self.context) == nil, authorize: { [weak self, weak walletContext] completion in
                guard let self, let walletContext, self.requestId == active.id else {
                    completion(.failure(.unavailable))
                    return
                }
                self.completion = completion
                let signal = walletContext.decideTonConnectRequest(id: active.id, approve: true)
                self.operation.set((signal |> deliverOnMainQueue).start(error: { [weak self] error in
                    guard let self, self.requestId == active.id else {
                        return
                    }
                    let completion = self.completion
                    self.completion = nil
                    completion?(.failure(error))
                }))
            }, cancelled: { [weak self] in
                guard let self, self.requestId == active.id else {
                    return
                }
                self.cancelled = true
            }, closed: { [weak self, weak walletContext] in
                guard let self, let walletContext else {
                    return
                }
                self.controllerClosed(id: active.id, walletContext: walletContext)
            })
            guard LoomScreens.open("wallet.tonconnect", context: self.context, native: ["session": approval], window: self.window) != nil else {
                self.cancelled = true
                self.controllerClosed(id: active.id, walletContext: walletContext)
                return
            }
            self.dismiss = { [weak approval] in approval?.dismiss() }
        case .processing:
            break
        case let .completed(decision):
            guard self.requestId == active.id else {
                walletContext.closeTonConnectPresentation(id: active.id)
                return
            }
            if decision.approved, let completion = self.completion {
                self.completion = nil
                self.closing = true
                self.returnTarget = decision.returnTarget
                completion(.success(Void()))
            } else {
                self.dismissController(walletContext: walletContext)
            }
        case .invalidated:
            if self.requestId == active.id {
                self.dismissController(walletContext: walletContext)
            } else {
                walletContext.closeTonConnectPresentation(id: active.id)
            }
        }
    }

    private func dismissController(walletContext: WalletContext) {
        guard !self.closing, let id = self.requestId else {
            return
        }
        self.closing = true
        self.completion = nil
        self.operation.set(nil)
        if let dismiss = self.dismiss {
            dismiss()
        } else {
            self.controllerClosed(id: id, walletContext: walletContext)
        }
    }

    private func controllerClosed(id: String, walletContext: WalletContext) {
        guard self.requestId == id else {
            return
        }
        let rejected = self.cancelled
        let target = self.returnTarget
        self.requestId = nil
        self.dismiss = nil
        self.completion = nil
        self.closing = false
        self.cancelled = false
        self.returnTarget = nil
        self.operation.set(nil)
        if rejected {
            walletContext.rejectTonConnectRequest(id: id)
        }
        walletContext.closeTonConnectPresentation(id: id)
        if let latest = self.latestState, let active = latest.active, active.id != id {
            self.update(latest, walletContext: walletContext)
        }
        guard self.requestId == nil else {
            return
        }
        guard let target else { return }
        switch target {
        case .back, .none, .url("tg://resolve"):
            break
        case let .url(url):
            execute(inapp: .external(link: url, false), window: self.window)
        }
    }
}
