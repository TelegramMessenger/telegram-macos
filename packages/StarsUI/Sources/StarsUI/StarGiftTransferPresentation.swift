import LoomUI
import PlatformServices
import InputDataUI
import AppAnalytics
import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramUtils

func startStarGiftTransfer(_ transfer: Signal<Never, TransferStarGiftError>, analytics: AnalyticsContext? = nil, window: @escaping () -> PlatformWindow) {
    let outcome = starGiftTransferOutcome(transfer)
    _ = (analytics?.preservingPresentation(outcome) ?? outcome).startStandalone(next: { outcome in
        switch outcome {
        case .transferred:
            let presentation = analytics?.beginPresentation()
            LoomAppUI.success(for: window(), seconds: 1.5)
            delay(1.5) { presentation?.end() }
        case .failed(.disallowedStarGift): LoomAppUI.info(L.gift.sendDisallowError, for: window())
        case .failed(.generic): LoomAppUI.info(L.unscoped.unknownError, for: window())
        }
    })
}
