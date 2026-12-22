import AppKit
import PlatformServices

extension MacApplication: PlatformWindowListing {
    var windows: [AnyObject] { NSApp?.windows ?? [] }
}
