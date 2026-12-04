import Cocoa

public struct WindowAttachment {
    public private(set) weak var window: NSWindow?

    public init(window: NSWindow? = nil) {
        self.window = window
    }

    public mutating func update(_ window: NSWindow?) -> Bool {
        guard window !== self.window else {
            return false
        }
        self.window = window
        return true
    }
}
