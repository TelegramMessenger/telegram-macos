import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge
import Strings
import InputDataUI

extension HandlerWindow {
    func setGalleryKeyHandler(_ handler: @escaping (PlatformInputEvent) -> KeyHandlerResult, with object: AnyObject, for key: KeyboardKey, priority: HandlerPriority = .low, modifierFlags: PlatformModifierFlags? = nil) {
        let guarded: (PlatformInputEvent) -> KeyHandlerResult = { [weak self] event in
            guard let self, !LoomModals.has(in: self) else { return .rejected }
            return handler(event)
        }
        set(key, modifierFlags, with: object, priority: priority, guarded)
        if key == .Escape, modifierFlags == nil {
            router.setKey(LoomKeyNames.pointerBack, with: object, priority: priority) { $0.platformEvent.map(guarded) ?? .rejected }
        }
    }
}
