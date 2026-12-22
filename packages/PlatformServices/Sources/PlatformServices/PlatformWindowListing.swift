public protocol PlatformWindowListing: AnyObject {
    var windows: [AnyObject] { get }
}

public extension PlatformApplication {
    var openWindows: [AnyObject] {
        (self as? PlatformWindowListing)?.windows ?? []
    }
}
