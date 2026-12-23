import ModelPreviewCore
import PlatformServices

typealias ModelPreviewSceneView = PlatformModelPreviewView

extension ModelPreviewSceneView {
    func set(model: ModelPreviewModel?, orbit: ModelPreviewOrbit?, lighting: ModelPreviewLighting = .studio, isDark: Bool, onFirstRender: (() -> Void)? = nil) {
        set(content: model?.content, orbit: orbit ?? model.map { ModelPreviewOrbit(radius: $0.radius) }, lighting: lighting, isDark: isDark, onFirstRender: onFirstRender)
    }
}
