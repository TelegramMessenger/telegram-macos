import Cocoa

public struct WindowAttachment {
    public private(set) weak var window: NSWindow?

    public init(window: NSWindow? = nil) {
        self.window = window
    }
}
