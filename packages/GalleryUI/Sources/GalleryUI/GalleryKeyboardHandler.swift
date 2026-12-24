import Foundation
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge
import Strings
import InputDataUI

extension HandlerWindow {
    func setGalleryKeyHandler(_ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult, with object: AnyObject, for key: KeyboardKey, priority: HandlerPriority = .low, modifierFlags: PlatformModifierFlags? = nil) {
        set(key, modifierFlags, with: object, priority: priority) { [weak self] event in
            guard let self, !LoomModals.has(in: self) else {
                return .rejected
            }
            return handler(event)
        }
    }
}
