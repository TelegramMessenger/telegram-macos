import Foundation

@inline(__always)
public func diamondFrameTime() -> TimeInterval {
    return ProcessInfo.processInfo.systemUptime
}
