import Foundation
import LoomAppKit
import Strings
import InputDataUI

extension Window {
    func setGalleryKeyHandler(_ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult, with object: AnyObject, for key: KeyboardKey, priority: HandlerPriority = .low, modifierFlags: PlatformModifierFlags? = nil) {
        self.set(handler: { [weak self] event in
            guard let self, !LoomModals.has(in: self) else {
                return .rejected
            }
            return handler(event)
        }, with: object, for: key, priority: priority, modifierFlags: modifierFlags)
    }
}
