import Foundation

public protocol LinuxBrowserBus: PortalWorkspaceBus {
    func defaultDesktopID(for contentType: String) -> String?
    func openBrowser(_ desktopID: String, uris: [String])
}

extension LinuxBrowserBus {
    func browserID(_ scheme: String) -> String? {
        guard let id = defaultDesktopID(for: "x-scheme-handler/" + scheme),
              id.utf8.count <= 255, id.hasSuffix(".desktop"), id.first?.isLetter == true,
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-._".contains($0)) }) else { return nil }
        return id
    }
}
