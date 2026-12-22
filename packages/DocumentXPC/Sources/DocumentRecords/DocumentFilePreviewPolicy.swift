import Foundation

public enum DocumentFilePreviewPolicy {
    public static let maximumImageSide: Double = 2048
    public static let imageScale: Double = 2

    public static func requiresIsolation(extension value: String) -> Bool {
        ["svg", "rtf", "rtfd", "md", "markdown"].contains(value.lowercased())
    }

    public static func format(extension value: String, mimeType: String? = nil) -> String? {
        let ext = value.lowercased()
        if requiresIsolation(extension: ext) { return ext }
        switch mimeType?.lowercased().split(separator: ";", maxSplits: 1).first?.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "image/svg+xml": return "svg"
        case "application/rtf", "text/rtf", "application/x-rtf": return "rtf"
        case "application/rtfd", "text/rtfd", "application/x-rtfd": return "rtfd"
        case "text/markdown", "text/x-markdown": return "md"
        default: return nil
        }
    }

    public static func isValidImageBounds(width: Double, height: Double) -> Bool {
        width.isFinite && height.isFinite && width >= 1 && height >= 1 && width <= maximumImageSide && height <= maximumImageSide
    }
}
