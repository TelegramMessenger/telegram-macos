import PlatformServices
@_spi(WidgetRenderCore) import WidgetRenderContract

public struct WidgetColorMatrix: Equatable {
    public let rows: PlatformColorMatrix

    public init?(_ values: [Double]?) {
        guard let values, values.count == 9, WidgetRustRule.ok(.validColorMatrix, values.map(\.bitPattern)) else { return nil }
        rows = PlatformColorMatrix(rows: stride(from: 0, to: 9, by: 3).map { Array(values[$0 ..< $0 + 3]) })
    }
}
