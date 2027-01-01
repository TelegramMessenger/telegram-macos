import Foundation
import PlatformServices

public final class ModelPreviewModel {
    public let summary: ModelPreviewSummary
    public let byteCost: Int
    private let preview: PlatformModelPreview?
    public let content: AnyObject?

    public init(data: Data, limits: ModelPreviewLimits = .standard, preview: PlatformModelPreview? = Platform.current.modelPreview) throws {
        summary = try ModelPreviewSummary(data, limits: limits)
        byteCost = max(1, data.count)
        self.preview = preview
        content = preview?.makeModel(data)
    }

    public var dimensions: SIMD3<Float> { summary.upper - summary.lower }

    public var radius: Float {
        let radius = (dimensions * dimensions).sum().squareRoot() / 2
        return radius.isFinite && radius > 0 ? radius : 1
    }

    public func snapshot(size: CGSize, scale: CGFloat, isDark: Bool) -> PlatformModelSnapshot? {
        guard size.width >= 1, size.height >= 1, let content else { return nil }
        let orbit = PlatformModelCameraState(radius: radius, aspect: Float(size.width / size.height))
        return preview?.renderSnapshot(model: content, orbit: orbit, size: size, scale: scale, isDark: isDark)
    }
}
