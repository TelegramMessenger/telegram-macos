import Foundation

enum LoomTelegramResources {
    static let bundle: Bundle = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("LoomTelegram_LoomTelegram.bundle")) } ?? Bundle.module
    static let layoutResources = Bundle.main.executableURL?.lastPathComponent == "loomc-telegram"
        ? ProcessInfo.processInfo.environment["LOOM_LAYOUT_RESOURCES"].map { URL(fileURLWithPath: $0) } : nil
    static let source = layoutResources ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Resources")
    static func candidates(_ name: String, _ ext: String, folder: String? = nil) -> [URL] {
        let bundled = bundle.url(forResource: name, withExtension: ext, subdirectory: folder).map { [$0] } ?? []
        #if !DEBUG
        if ["app", "appex"].contains(Bundle.main.bundleURL.pathExtension) { return bundled }
        #endif
        let written = [source.appendingPathComponent(folder ?? "").appendingPathComponent(name + "." + ext)]
        #if !DEBUG && !canImport(Darwin)
        if layoutResources == nil { return bundled + written }
        #endif
        return written + bundled
    }

    static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
    }

    static func markdown(_ name: String) -> String? {
        if let url = bundle.url(forResource: name, withExtension: "md"), let text = try? String(contentsOf: url, encoding: .utf8) { return normalized(text) }
        return (try? String(contentsOf: source.appendingPathComponent(name + ".md"), encoding: .utf8)).map(normalized)
    }
}
