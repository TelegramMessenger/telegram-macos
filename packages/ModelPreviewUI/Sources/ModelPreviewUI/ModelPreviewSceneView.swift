import ModelPreviewCore
import PlatformServices

extension PlatformModelPreviewView {
    func set(model: ModelPreviewModel?, orbit: PlatformModelCameraState?, lighting: PlatformModelLighting = .studio, isDark: Bool, onFirstRender: (() -> Void)? = nil) {
        set(content: model?.content, orbit: orbit ?? model.map { PlatformModelCameraState(radius: $0.radius) }, lighting: lighting, isDark: isDark, onFirstRender: onFirstRender)
    }
}
