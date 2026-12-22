import QuartzCore

@inline(__always)
func diamondFrameTime() -> CFTimeInterval {
    return CACurrentMediaTime()
}
