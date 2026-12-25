import Foundation
import InAppSettings
import InputDataUI
import PlatformServices
import Postbox
import TelegramCore
import LoomCore
import LoomUI

extension PremiumValue {
    public var isBusiness: Bool {
        switch self {
        case .business_location, .business_hours, .quick_replies, .greeting_message,
             .away_message, .business_bots, .business_intro, .business_links: return true
        default: return false
        }
    }
}

public enum PremiumBoardingEntryTag {
    case toggleAds
}

public func findPremiumBoarding(in window: PlatformWindow?, isAboveTo modal: ModalPresentable? = nil) -> LoomScreenModal? {
    for window in window.map({ [$0] }) ?? Platform.current.application.openWindows.compactMap({ $0 as? PlatformWindow }) {
        let controllers = LoomModals.controllers(in: window)
        let start = modal.flatMap { m in controllers.firstIndex { $0 === m }.map { $0 + 1 } } ?? 0
        if let found = controllers.dropFirst(start).compactMap({ $0 as? LoomScreenModal }).first(where: { $0.screen.screenId == "premium.boarding" }) {
            return found
        }
    }
    return nil
}
