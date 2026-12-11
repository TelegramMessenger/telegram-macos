import AppKit

public protocol AIAssistantActivityView: NSView {
    var color: NSColor { get set }
}

public enum AIAssistantActivityHooks {
    public static var makeView: (NSRect) -> (any AIAssistantActivityView)? = { _ in nil }
}
