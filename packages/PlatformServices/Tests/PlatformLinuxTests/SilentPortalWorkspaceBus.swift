import PlatformLinux

class SilentPortalWorkspaceBus: PortalWorkspaceBus {
    func openURI(_ uri: String) -> Bool { false }
    func openFile(_ path: String) -> Bool { false }
    func showItems(_ uris: [String]) -> Bool { false }
    func openDirectory(containing path: String) {}
}
