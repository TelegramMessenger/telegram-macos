public enum DataRain {
    public static func frame(width: Double, height: Double, scale: Double, elapsed: Double, reduceMotion: Bool)
        -> (width: UInt32, height: UInt32, time: Float)? {
        guard elapsed.isFinite, let size = EffectPixelSize(width, height, scale: scale, rounding: .toNearestOrAwayFromZero) else { return nil }
        let time = reduceMotion ? 0 : Float(max(0, elapsed)) * 0.75
        guard time.isFinite else { return nil }
        return (UInt32(size.width), UInt32(size.height), time)
    }
}
