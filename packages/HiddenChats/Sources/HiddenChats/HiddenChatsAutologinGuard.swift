import Foundation

public enum HiddenChatsAutologinGuard {
    public static func isProtected(_ visibility: HiddenChatsVisibility?) -> Bool {
        guard let visibility = visibility else {
            return true
        }
        return visibility.isPrivate || !visibility.hiddenPeerIds.isEmpty
    }

    public static func apply(to link: String, isProtected: () -> Bool, token: () -> String?, inject: (String, String) -> String?) -> String? {
        if isProtected() {
            return nil
        }
        guard let token = token() else {
            return nil
        }
        if isProtected() {
            return nil
        }
        return inject(link, token)
    }
}
