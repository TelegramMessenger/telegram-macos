import AppAnalytics
import Foundation
import InputDataUI
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import LoomUI

private final class PremiumStoreOperation {
    private static let lock = NSLock()
    private static var activeManagers: Set<ObjectIdentifier> = []
    private let managerId: ObjectIdentifier
    private let context: AnalyticsContext
    private var presentation: AnalyticsPresentation?
    var isActive: Bool { presentation != nil }

    static func begin(manager: any InAppPurchaseManagerProtocol, context: AnalyticsContext) -> PremiumStoreOperation? {
        precondition(Thread.isMainThread)
        let id = ObjectIdentifier(manager)
        lock.lock()
        let inserted = activeManagers.insert(id).inserted
        lock.unlock()
        return inserted ? PremiumStoreOperation(managerId: id, context: context) : nil
    }

    private static func remove(_ id: ObjectIdentifier) {
        lock.lock()
        activeManagers.remove(id)
        lock.unlock()
    }

    private init(managerId: ObjectIdentifier, context: AnalyticsContext) {
        self.managerId = managerId; self.context = context; self.presentation = context.beginPresentation()
    }

    func finish(_ action: () -> Void) {
        precondition(Thread.isMainThread)
        guard let presentation else { return }
        let delivery = context.beginPresentation()
        self.presentation = nil
        Self.remove(managerId)
        defer { presentation.end(); delivery.end() }
        action()
    }

    deinit {
        if let presentation { Self.remove(managerId); presentation.end() }
    }
}

func premiumStorePurchase(context: any AccountContextProtocol, product: InAppPurchaseProduct, analyticsContext: AnalyticsContext, paid: @escaping () -> Void) {
    let manager = context.inAppPurchaseManager
    guard let operation = PremiumStoreOperation.begin(manager: manager, context: analyticsContext) else { return }
    let lockModal = LoomScreens.modal("premium.lock", context: context)
    lockModal?.analyticsContext = analyticsContext
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
        guard operation.isActive else { return }
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        if let lockModal { LoomScreens.present(lockModal, for: context.hostWindow) }
    }

    let closeLock = { operation.finish { lockModal?.close() } }
    var checkedEligibility = false
    let eligibility = context.engine.payments.canPurchasePremium(purpose: .subscription) |> take(1) |> deliverOnMainQueue
    _ = analyticsContext.preservingPresentation(eligibility).start(next: { available in
        checkedEligibility = true
        guard available else { closeLock(); return }
        let purchase = manager.buyProduct(product, purpose: .subscription) |> take(1) |> deliverOnMainQueue
        _ = analyticsContext.preservingPresentation(purchase).start(next: { _ in
            operation.finish {
                let feedback = analyticsContext.beginPresentation()
                manager.finishAllTransactions()
                lockModal?.close()
                paid()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    defer { feedback.end() }
                    PlayConfetti(for: context.hostWindow)
                    LoomAppUI.toast(L.premium.boardingAppStoreSuccess, for: context.hostWindow)
                    _ = updatePremiumPromoConfigurationOnce(account: context.account).start()
                }
            }
        }, error: { error in
            operation.finish {
                manager.finishAllTransactions()
                lockModal?.close()
                let text: String
                switch error {
                case .generic, .assignFailed: text = L.premium.purchaseErrorUnknown
                case .network: text = L.premium.purchaseErrorNetwork
                case .notAllowed: text = L.premium.purchaseErrorNotAllowed
                case .cantMakePayments: text = L.premium.purchaseErrorCantMakePayments
                case .cancelled: text = L.premium.boardingAppStoreCancelled
                }
                LoomAppUI.toast(text, for: context.hostWindow)
            }
        }, completed: closeLock)
    }, completed: {
        if !checkedEligibility { closeLock() }
    })
}

func premiumStoreRestore(context: any AccountContextProtocol, analyticsContext: AnalyticsContext) {
    guard let operation = PremiumStoreOperation.begin(manager: context.inAppPurchaseManager, context: analyticsContext) else { return }
    context.inAppPurchaseManager.restorePurchases { result in
        DispatchQueue.main.async {
            operation.finish {
                switch result {
                case let .succeed(value) where value: LoomAppUI.toast(L.premium.restoreSuccess, for: context.hostWindow)
                case .succeed: break
                case .failed: LoomAppUI.toast(L.premium.restoreErrorUnknown, for: context.hostWindow)
                }
            }
        }
    }
}
