public struct EffectPixelSize {
    public let width: Int
    public let height: Int

    public init?(_ width: Double, _ height: Double, scale: Double, rounding: FloatingPointRoundingRule, inset: Int = 0) {
        guard scale > 0, inset >= 0 else { return nil }
        let x = (width * scale).rounded(rounding)
        let y = (height * scale).rounded(rounding)
        let paddedWidth = x + 2 * Double(inset), paddedHeight = y + 2 * Double(inset)
        guard x > 0, y > 0, paddedWidth <= 8192, paddedHeight <= 8192, paddedWidth * paddedHeight <= 16_777_216 else { return nil }
        self.width = Int(x)
        self.height = Int(y)
    }
}
