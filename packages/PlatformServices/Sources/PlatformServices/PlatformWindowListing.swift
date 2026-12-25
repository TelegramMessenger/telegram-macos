import Foundation

public protocol PlatformWindowListing: AnyObject {
    var windows: [AnyObject] { get }
    var hasModalWindow: Bool { get }
    func window(number: Int) -> PlatformWindow?
    func windowNumber(at screenPoint: CGPoint, below number: Int) -> Int
    func windows(above window: PlatformWindow) -> [PlatformWindow]
    func receiver(at screenPoint: CGPoint, below window: PlatformWindow) -> PlatformWindow?
}

public protocol PlatformWindowStacking: AnyObject {
    func windowNumber(at screenPoint: CGPoint, below number: Int) -> Int
}

public extension PlatformScreens {
    func windowNumber(at screenPoint: CGPoint, below number: Int) -> Int {
        (self as? PlatformWindowStacking)?.windowNumber(at: screenPoint, below: number) ?? 0
    }
}

public extension PlatformApplication {
    private var listing: PlatformWindowListing? { self as? PlatformWindowListing }
    var openWindows: [AnyObject] { listing?.windows ?? [] }
    var hasModalWindow: Bool { listing?.hasModalWindow ?? false }
    func window(number: Int) -> PlatformWindow? { listing?.window(number: number) }
    func windowNumber(at screenPoint: CGPoint, below number: Int) -> Int { listing?.windowNumber(at: screenPoint, below: number) ?? 0 }
    func windows(above window: PlatformWindow) -> [PlatformWindow] { listing?.windows(above: window) ?? [] }
    func receiver(at screenPoint: CGPoint, below window: PlatformWindow) -> PlatformWindow? { listing?.receiver(at: screenPoint, below: window) }
}
