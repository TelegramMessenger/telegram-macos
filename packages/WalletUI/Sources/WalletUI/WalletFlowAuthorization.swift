import LoomCore
import Foundation; import LoomUI; import PlatformServices
import SwiftSignalKit
import TelegramContext
import WalletContext
import PasscodeCore
import InputDataUI

@available(macOS 10.15, *)
final class WalletSigning {
    private let context: any AccountContextProtocol, wallet: WalletContext
    private let window: () -> PlatformWindow, registered: (String) -> Void
    let pending = MetaDisposable()
    private(set) var busy = false

    init(context: any AccountContextProtocol, wallet: WalletContext, window: @escaping () -> PlatformWindow, registered: @escaping (String) -> Void) {
        (self.context, self.wallet, self.window, self.registered) = (context, wallet, window, registered)
    }

    func authorize(_ reply: @escaping (Bool) -> Void) {
        guard !busy else { return }
        busy = true
        walletEnsureSigningAccess(context: context, walletContext: wallet, window: window(), cancelled: { [weak self] in if self != nil { reply(false) } },
                                  next: { [weak self] in if self != nil { reply(true) } })
    }

    func finish(_ id: String?) {
        if let id { registered(id) } else { busy = false }
    }

    deinit { pending.dispose() }
}

final class WalletKeyCreation {
    let authorize: (@escaping (Bool, Value) -> Void) -> Void
    private let pending = MetaDisposable()

    @available(macOS 10.15, *)
    init(context: any AccountContextProtocol, wallet: WalletContext, window: PlatformWindow) {
        let flow = WalletFlowAuthorization(walletContext: wallet, reason: walletConfirmAccessFlowReason)
        var busy = false
        authorize = { [pending] reply in
            guard !busy, wallet.stateValue.activeOperation == nil else { return reply(false, .null) }
            busy = true
            let created = Atomic<WalletContext.WalletInfo?>(value: nil)
            let lifetime = DisposableSet()
            pending.set(lifetime)
            var finished = false
            func finish(_ error: WalletContext.WalletError? = nil) {
                guard !finished else { return }
                finished = true
                if error == nil || error == .authorizationCancelled { flow.end() }
                busy = error == nil
                if let error, error != .authorizationCancelled {
                    reply(false, .record(LoomRecord(walletErrorFields(error))))
                } else {
                    reply(error == nil, .null)
                }
            }
            lifetime.add((wallet.state |> filter { state in
                guard let key = created.with({ $0 }), state.activeOperation == nil, let current = state.phase.walletInfo else { return false }
                return current.address == key.address && current.publicKey == key.publicKey && current.canSign
            } |> take(1) |> deliverOnMainQueue).start(next: { _ in finish() }))
            lifetime.add(performWalletAuthorizedOperation(context: context, window: window, showsProgress: false, operation: { password in
                let creation = created.with { $0 }.map { Signal<WalletContext.WalletInfo, WalletContext.WalletError>.single($0) }
                    ?? (flow.authorize() |> mapToSignal { wallet.createWallet(password: password, session: $0) })
                return creation |> deliverOnMainQueue |> mapToSignal { key in
                    _ = created.swap(key)
                    return flow.authorize() |> mapToSignal { wallet.completeWalletCreation(key, password: password, session: $0) }
                }
            }, next: { _ in finish() }, failed: { finish($0) }))
        }
    }

    deinit { pending.dispose() }
}

let walletRestoreFlowReason = L.wallet.flowAuthorizationRestoreReason
let walletConfirmAccessFlowReason = L.wallet.flowAuthorizationConfirmAccessReason

@available(macOS 10.15, *)
final class WalletFlowAuthorization {
    private let walletContext: WalletContext
    private let reason: String
    private var session: PasscodeSession?
    private(set) var generation: UInt64 = 0

    init(walletContext: WalletContext, reason: String) {
        self.walletContext = walletContext
        self.reason = reason
    }

    deinit {
        session?.invalidate()
    }

    var currentSession: PasscodeSession? {
        guard let session, session.isValid else {
            return nil
        }
        return session
    }

    func isCurrent(_ generation: UInt64) -> Bool {
        return self.generation == generation
    }

    func authorize() -> Signal<PasscodeSession, WalletContext.WalletError> {
        if let session = currentSession {
            return .single(session)
        }
        let generation = self.generation
        return walletContext.beginWalletFlow(reason: reason)
        |> deliverOnMainQueue
        |> mapToSignal { [weak self] session -> Signal<PasscodeSession, WalletContext.WalletError> in
            guard let self, self.generation == generation else {
                session.invalidate()
                return .fail(.authorizationCancelled)
            }
            self.session?.invalidate()
            self.session = session
            return .single(session)
        }
    }

    func end() {
        generation &+= 1
        session?.invalidate()
        session = nil
    }
}

@available(macOS 10.15, *)
func presentWalletRestoreError(context: any AccountContextProtocol, _ error: WalletContext.WalletError, window: PlatformWindow, retry: @escaping () -> Void, cancel: @escaping () -> Void) {
    guard error != .authorizationCancelled else {
        cancel()
        return
    }
    showWalletNotice("restoreFailed", walletErrorFields(error), context: context, for: window) { accepted in
        accepted ? retry() : cancel()
    }
}

@available(macOS 10.15, *)
func walletRestoreSigningAccess(
    context: any AccountContextProtocol,
    window: PlatformWindow,
    walletContext: WalletContext,
    authorization: WalletFlowAuthorization,
    progress: LoomSpinnerBinding? = nil,
    retry: @escaping () -> Void,
    next: @escaping () -> Void,
    failed: @escaping () -> Void
) -> Disposable {
    let generation = authorization.generation
    return performWalletAuthorizedOperation(context: context, window: window, progress: progress, operation: { password -> Signal<[String], WalletContext.WalletError> in
        guard authorization.isCurrent(generation) else {
            return .fail(.authorizationCancelled)
        }
        return authorization.authorize()
        |> mapToSignal { session in
            walletContext.recoveryPhrase(password: password, session: session)
        }
    }, next: { _ in
        guard authorization.isCurrent(generation) else {
            return
        }
        authorization.end()
        next()
    }, failed: { error in
        guard authorization.isCurrent(generation) else {
            return
        }
        presentWalletRestoreError(context: context, error, window: window, retry: {
            guard authorization.isCurrent(generation) else {
                return
            }
            retry()
        }, cancel: {
            guard authorization.isCurrent(generation) else {
                return
            }
            authorization.end()
            failed()
        })
    })
}

@available(macOS 10.15, *)
public func walletEnsureSigningAccess(context: any AccountContextProtocol, walletContext: WalletContext, window: PlatformWindow, cancelled: (() -> Void)? = nil, next: @escaping () -> Void) {
    guard case let .wallet(info) = walletContext.stateValue.phase, !info.canSign else {
        next()
        return
    }
    if info.canExportPhrase {
        let authorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)
        let disposable = MetaDisposable()
        var restore: (() -> Void)?
        restore = {
            disposable.set(walletRestoreSigningAccess(context: context, window: window, walletContext: walletContext, authorization: authorization, retry: {
                restore?()
            }, next: {
                restore = nil
                next()
            }, failed: {
                restore = nil
                cancelled?()
            }))
        }
        restore?()
    } else {
        showWalletNotice("phraseRequired", context: context, for: window) { accepted in
            guard accepted else { cancelled?(); return }
            var imported = false
            guard LoomScreens.present("wallet.import", context: context, native: ["wallet": walletContext, "mode": WalletImportMode.enterRecoveryPhrase], window: window, onResult: {
                guard $0 == "imported" else { return }
                imported = true
                next()
            }, onClose: cancelled.map { cancelled in
                {
                    Queue.mainQueue().async {
                        if !imported {
                            cancelled()
                        }
                    }
                }
            }) != nil else { cancelled?(); return }
        }
    }
}
