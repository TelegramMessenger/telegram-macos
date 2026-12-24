import PlatformServices

public struct WidgetColorMatrix: Equatable {
    public let rows: PlatformColorMatrix

    public init?(_ values: [Double]?) {
        guard let values, values.count == 9, values.allSatisfy({ $0.isFinite && abs($0) <= 4 }) else { return nil }
        rows = PlatformColorMatrix(rows: stride(from: 0, to: 9, by: 3).map { Array(values[$0 ..< $0 + 3]) })
    }
}
