import TGUIKit

public enum LockdownConfirmationEntry {
    public static var handler: ((Window, String, String, String, Bool, @escaping (Bool) -> Void) -> Void)?
}

public func confirmLockdownAction(for window: Window, title: String, information: String, action: String, useLoomCaption: Bool = true, completion: @escaping (Bool) -> Void) {
    guard let handler = LockdownConfirmationEntry.handler else {
        completion(false)
        return
    }
    handler(window, title, information, action, useLoomCaption, completion)
}
