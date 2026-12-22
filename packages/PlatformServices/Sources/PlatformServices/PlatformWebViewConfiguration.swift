public protocol PlatformWebViewConfiguration: AnyObject {
    func enableLockdown(ephemeral: Bool)
}

public extension PlatformApplication {
    func restrictImageFormats(to types: [String]) -> Bool { false }
}
