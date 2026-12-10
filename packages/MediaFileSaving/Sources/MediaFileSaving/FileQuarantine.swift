import TelegramMediaImages
import Foundation
import CoreServices

public enum FileQuarantine {
    public static func mark(_ path: String, origin: URL? = nil) {
        var url = URL(fileURLWithPath: path)
        var properties: [String: Any] = [
            kLSQuarantineAgentNameKey as String: "Telegram",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
            kLSQuarantineTimeStampKey as String: Date()
        ]
        if let bundle = Bundle.main.bundleIdentifier {
            properties[kLSQuarantineAgentBundleIdentifierKey as String] = bundle
        }
        if let origin {
            properties[kLSQuarantineDataURLKey as String] = origin
        }
        var values = URLResourceValues()
        values.quarantineProperties = properties
        try? url.setResourceValues(values)
    }

    public static func isMarked(_ path: String) -> Bool {
        return getxattr(path, "com.apple.quarantine", nil, 0, 0, 0) > 0
    }
}
