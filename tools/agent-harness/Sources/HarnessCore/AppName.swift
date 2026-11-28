import Foundation

public enum AppName {
    public static let product = "Dictator"

    public static func listed(_ bundleURL: URL = Bundle.main.bundleURL) -> String {
        guard bundleURL.pathExtension.lowercased() == "app" else {
            return product
        }
        var name = FileManager.default.displayName(atPath: bundleURL.path)
        if (name as NSString).pathExtension.lowercased() == "app" {
            name = (name as NSString).deletingPathExtension
        }
        return name.isEmpty ? product : name
    }
}
