import Foundation

public enum FileQuarantine {
    public static func mark(_ path: String, origin: URL? = nil) {
        var url = URL(fileURLWithPath: path)
        var properties: [String: Any] = [
            "LSQuarantineAgentName": "Telegram",
            "LSQuarantineType": "LSQuarantineTypeOtherDownload",
            "LSQuarantineTimeStamp": Date()
        ]
        if let bundle = Bundle.main.bundleIdentifier {
            properties["LSQuarantineAgentBundleIdentifier"] = bundle
        }
        if let origin {
            properties["LSQuarantineDataURL"] = origin
        }
        var values = URLResourceValues()
        values.quarantineProperties = properties
        try? url.setResourceValues(values)
    }
}
