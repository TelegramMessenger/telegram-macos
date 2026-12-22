import Foundation

@inline(__always)
func diamondFrameTime() -> CFTimeInterval {
    return ProcessInfo.processInfo.systemUptime
}
