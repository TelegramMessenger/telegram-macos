import Foundation

public protocol PlatformDisplayClock: AnyObject {
    func start() -> Bool
    func stop()
}
