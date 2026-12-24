import PlatformServices

public struct WidgetColorMatrix: Equatable, Sendable {
    public static let divisor: Int32 = 1024
    private let values: [Double]
    public let coefficients: [Int16]

    public init?(_ values: [Double]?) {
        guard let values, values.count == 9, values.allSatisfy({ $0.isFinite && abs($0) <= 4 }) else { return nil }
        self.values = values
        let channels = [2, 1, 0]
        var coefficients = [Int16](repeating: 0, count: 16)
        for source in 0 ..< 3 {
            for destination in 0 ..< 3 {
                let value = values[channels[destination] * 3 + channels[source]]
                coefficients[source * 4 + destination] = Int16((value * Double(Self.divisor)).rounded())
            }
        }
        coefficients[15] = Int16(Self.divisor)
        self.coefficients = coefficients
    }

    public var platformMatrix: PlatformColorMatrix {
        PlatformColorMatrix(rows: [Array(values[0 ..< 3]), Array(values[3 ..< 6]), Array(values[6 ..< 9])])
    }
}
