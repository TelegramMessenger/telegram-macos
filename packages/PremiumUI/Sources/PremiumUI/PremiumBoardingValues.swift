import Foundation
import InputDataUI
import PlatformServices
import Postbox
import TelegramCore
import LoomCore
import LoomUI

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
