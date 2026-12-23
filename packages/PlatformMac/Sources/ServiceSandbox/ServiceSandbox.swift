import Foundation
import Security

public enum ServiceSandbox {
    public static let isActive = isConfined(
        entitled: isEntitled,
        container: ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"],
        home: accountHome
    )

    static func isConfined(entitled: Bool, container: String?, home: String?) -> Bool {
        guard entitled, let container, !container.isEmpty, let home else { return false }
        guard let directory = opendir(home) else { return errno == EACCES || errno == EPERM }
        closedir(directory)
        return false
    }

    private static var isEntitled: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) as? Bool == true
    }

    private static var accountHome: String? {
        guard let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else { return nil }
        return String(cString: home)
    }
}
