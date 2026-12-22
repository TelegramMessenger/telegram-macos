import Foundation

public protocol LinuxBrowserBus: PortalWorkspaceBus {
    func defaultDesktopID(forURLScheme scheme: String) -> String?
    func openBrowserItems(_ uris: [String], desktopID: String)
}

struct LinuxBrowser {
    static let scheme = "linux-browser"
    let application: URL
    let desktopID: String

    init?(webScheme: String, bus: LinuxBrowserBus) {
        guard webScheme == "http" || webScheme == "https",
              let id = bus.defaultDesktopID(forURLScheme: webScheme),
              Self.validDesktopID(id),
              let url = URL(string: "\(Self.scheme)://\(webScheme)/\(id)") else { return nil }
        application = url
        desktopID = id
    }

    init?(application: URL, bus: LinuxBrowserBus) {
        guard application.scheme?.lowercased() == Self.scheme, let webScheme = application.host else { return nil }
        self.init(webScheme: webScheme, bus: bus)
        guard self.application == application else { return nil }
    }

    static func validDesktopID(_ id: String) -> Bool {
        guard !id.isEmpty, id.utf8.count <= 255, id.first != ".", id.last != "." else { return false }
        return id.allSatisfy { character in
            character.isASCII && (character.isLetter || character.isNumber || "._-".contains(character))
        }
    }

    static func webURI(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        let string = url.absoluteString
        guard !string.utf8.contains(where: { $0 < 32 || $0 == 127 }), !string.contains(where: \.isWhitespace) else { return nil }
        return string
    }

    static func fileURI(_ url: URL) -> String? {
        guard url.isFileURL, !url.hasDirectoryPath, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              url.path.hasPrefix("/"), !url.absoluteString.contains("%00"),
              let type = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)[.type] as? FileAttributeType,
              type == .typeRegular else { return nil }
        return URL(fileURLWithPath: url.path).absoluteString
    }
}
