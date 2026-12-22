public enum DataRain {
    public static func frame(width: Double, height: Double, scale: Double, elapsed: Double, reduceMotion: Bool)
        -> (width: UInt32, height: UInt32, time: Float)? {
        guard scale.isFinite, scale > 0, elapsed.isFinite else { return nil }
        let x = (width * scale).rounded()
        let y = (height * scale).rounded()
        guard x > 0, y > 0, x <= 8192, y <= 8192, x * y <= 16_777_216 else { return nil }
        let time = reduceMotion ? 0 : Float(max(0, elapsed)) * 0.75
        guard time.isFinite else { return nil }
        return (UInt32(x), UInt32(y), time)
    }
}
