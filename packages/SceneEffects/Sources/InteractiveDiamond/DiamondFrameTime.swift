import Dispatch

@inline(__always)
func diamondFrameTime() -> Double {
    return Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
}

@inline(__always)
func diamondRandom(in range: Range<Float>) -> Float {
    return Float.random(in: range)
}

