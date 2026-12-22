import Foundation

@inline(__always)
func diamondFrameTime() -> TimeInterval {
    return ProcessInfo.processInfo.systemUptime
}

@inline(__always)
func diamondRandom(in range: Range<Float>) -> Float {
    return Float.random(in: range)
}

