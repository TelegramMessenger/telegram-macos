public struct LottieRenderOptions: Codable, Hashable {
    public var fitzModifier: Int32?
    public var color: [Double]?
    public var maximumOutputSize: Int

    public init(fitzModifier: Int32? = nil, color: [Double]? = nil, maximumOutputSize: Int = 8 * 1024 * 1024) {
        self.fitzModifier = fitzModifier
        self.color = color
        self.maximumOutputSize = maximumOutputSize
    }

    public var isValid: Bool {
        if let fitzModifier, !(0 ... 4).contains(fitzModifier) { return false }
        if let color, color.count != 3 || !color.allSatisfy({ $0.isFinite && (0 ... 1).contains($0) }) { return false }
        return maximumOutputSize > 0 && maximumOutputSize <= LottieRenderLimits.maximumJSONSize
    }
}
