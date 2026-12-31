import Foundation
import PlatformServices

public final class ModelPreviewModel {
    public let statistics: ModelPreviewStatistics
    public let byteCost: Int
    let preview: PlatformModelPreview?
    public let content: AnyObject?

    public init(data: Data, limits: ModelPreviewLimits = .standard, preview: PlatformModelPreview? = Platform.current.modelPreview) throws {
        statistics = try ModelPreviewStatistics(ModelPreviewSummary(data, limits: limits))
        byteCost = max(1, data.count)
        self.preview = preview
        content = preview?.makeModel(data)
    }

    public var radius: Float {
        let radius = statistics.radius
        return radius.isFinite && radius > 0 ? radius : 1
    }
}
