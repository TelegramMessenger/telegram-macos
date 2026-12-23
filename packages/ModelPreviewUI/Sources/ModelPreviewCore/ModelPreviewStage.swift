import Foundation
import PlatformServices

public typealias ModelPreviewSnapshot = PlatformModelSnapshot
public typealias ModelPreviewLighting = PlatformModelLighting

public final class ModelPreviewSnapshotRenderer {
    public init() {}
    public func render(model: ModelPreviewModel, size: CGSize, scale: CGFloat, isDark: Bool) -> ModelPreviewSnapshot? {
        guard size.width >= 1, size.height >= 1, let content = model.content else { return nil }
        let orbit = ModelPreviewOrbit(radius: model.radius, aspect: Float(size.width / size.height))
        return model.preview?.renderSnapshot(model: content, orbit: orbit, size: size, scale: scale, isDark: isDark)
    }
}
