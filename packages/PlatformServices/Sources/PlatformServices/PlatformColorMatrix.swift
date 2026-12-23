public struct PlatformColorMatrix: Hashable {
    public static let divisor: Int32 = 1024
    public let rows: [[Double]]

    public init(rows: [[Double]]) { self.rows = rows }

    public func coefficients(channels: [Int]) -> [Int16] {
        var coefficients = [Int16](repeating: 0, count: 16)
        for source in 0 ..< 3 {
            for destination in 0 ..< 3 {
                coefficients[source * 4 + destination] = Int16((rows[channels[destination]][channels[source]] * Double(PlatformColorMatrix.divisor)).rounded())
            }
        }
        coefficients[15] = Int16(PlatformColorMatrix.divisor)
        return coefficients
    }
}
