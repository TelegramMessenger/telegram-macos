import PlatformServices

public struct WindowAttachment {
    public private(set) weak var window: PlatformWindow?

    public init(window: PlatformWindow? = nil) { self.window = window }
}
