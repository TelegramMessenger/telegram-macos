import WebKit

extension WKWebView {
    func setUnderPageBackground(_ color: CGColor) {
        if #available(macOS 12.0, *), let resolved = NSColor(cgColor: color) {
            underPageBackgroundColor = resolved
        }
    }
}
