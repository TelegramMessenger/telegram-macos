import QuartzCore

@inline(__always)
func diamondFrameTime() -> CFTimeInterval {
    return CACurrentMediaTime()
}

@inline(__always)
func diamondRandom(in range: Range<Float>) -> Float {
    return Float.random(in: range)
}

