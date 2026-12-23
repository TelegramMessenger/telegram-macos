import Foundation

@inline(__always)
func diamondFrameTime() -> TimeInterval {
    return ProcessInfo.processInfo.systemUptime
}
