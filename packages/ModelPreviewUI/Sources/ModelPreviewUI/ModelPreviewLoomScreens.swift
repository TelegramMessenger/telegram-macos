import Foundation
import LoomAppKit
import InputDataUI
import LoomCore
import LoomUI
import ModelPreviewCore
import PlatformServices
import TelegramTheme

private final class ModelViewerTarget: LoomScreenLibrary {
    let request: ModelViewerRequest, source: ModelPreviewSource
    init(_ request: ModelViewerRequest) {
        self.request = request
        source = ModelPreviewSource(path: request.path, fileName: request.fileName, mimeType: request.mimeType)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state = [
            "sizeText": .string(ByteCountFormatter.string(fromByteCount: request.fileSize, countStyle: .file)),
            "format": ModelPreviewFormat.fileExtension(fileName: request.fileName, mimeType: request.mimeType).map(Value.string) ?? .null,
            "canOpen": .bool(request.canOpenExternally),
            "canFinder": .bool(request.showInFinder != nil),
            "canSave": .bool(request.saveAs != nil),
        ]
        screen.state["title"] = request.fileName.map(Value.string)
        screen.media = { [source] element, changed in element.style.image.hasPrefix("modelViewer:") ? ModelViewerSceneControl(source: source, changed: changed) : nil }
    }
}

public enum ModelPreviewLoomScreens {
    public static func perform(call: LoomCall, action: String) {
        guard let target: ModelViewerTarget = call.host() else { return }
        switch action {
        case "modelViewer.open":
            guard target.request.canOpenExternally else { return }
            let source = target.source
            DispatchQueue.global(qos: .userInitiated).async {
                guard let url = ModelPreviewStore.shared.preparedURL(for: source) else { return }
                DispatchQueue.main.async { Platform.current.workspace.open(url) }
            }
        case "modelViewer.showInFinder": target.request.showInFinder?()
        case "modelViewer.saveAs": target.request.saveAs?()
        default: break
        }
    }

    public static func register() {
        LoomNativeSlots.register("model.preview.bubble") { (_: Void) in
            let bubble = ModelPreviewBubbleView()
            return LoomViewSlot(bubble.view, owner: bubble)
        }
    }

    public static func open(_ request: ModelViewerRequest, for window: Window) {
        guard let environment = InputDataUIHooks.shared.loomEnvironment(theme) else { return }
        LoomScreens.present("model.viewer", environment: environment, for: window, native: ["request": ModelViewerTarget(request)])
    }
}

private final class ModelViewerSceneControl: LoomHostProvider {
    private let sceneView: ModelPreviewSceneView
    private var task: ModelPreviewTask?, resets: String?
    let nativeHost: LoomHost

    init?(source: ModelPreviewSource, changed: @escaping (Value) -> Void) {
        guard let view = Platform.current.modelPreview?.makeInteractiveView(), let host = view.host as? LoomHost else { return nil }
        sceneView = view
        nativeHost = host
        sceneView.isViewer = true
        task = ModelPreviewStore.shared.loadModel(source, completion: { [weak self] model in
            guard let self else { return }
            self.task = nil
            guard let model else { return changed(["status": "failed", "stats": .null]) }
            self.sceneView.set(model: model, orbit: nil, lighting: self.sceneView.lighting, isDark: self.sceneView.isDark)
            let stats = model.statistics
            let d = NumberFormatter(); d.numberStyle = .decimal; d.maximumSignificantDigits = 4; d.usesSignificantDigits = true
            let dimensions = [stats.dimensions.x, stats.dimensions.y, stats.dimensions.z].map { Value.string(d.string(from: NSNumber(value: Float($0))) ?? "\(Float($0))") }
            changed(["status": "loaded", "stats": ["vertices": .int(stats.vertexCount), "triangles": .int(stats.triangleCount), "meshes": .int(stats.meshCount), "dimensions": .list(dimensions)]])
        })
    }

    deinit { task?.cancel() }

    private static func gray(_ white: CGFloat) -> CGColor {
        CGColorSpace(name: CGColorSpace.genericGrayGamma2_2).flatMap { CGColor(colorSpace: $0, components: [white, 1]) } ?? CGColor(gray: white, alpha: 1)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let state = ModelViewerSceneState.parse(element.style.image) else { return }
        if sceneView.isWireframe != state.wireframe { sceneView.isWireframe = state.wireframe }
        if sceneView.isAutoRotating != state.autoRotating { sceneView.isAutoRotating = state.autoRotating }
        let lighting: ModelPreviewLighting = switch state.lighting {
        case .soft: .soft
        case .dramatic: .dramatic
        case .studio: .studio
        }
        let (background, isDark): (CGColor, Bool) = switch state.background {
        case .light: (Self.gray(0.94), false)
        case .dark: (Self.gray(0.1), true)
        case .theme: (theme.color(nil, default: "background"), theme.isDark)
        }
        sceneView.backgroundTint = background
        if sceneView.lighting != lighting || sceneView.isDark != isDark { sceneView.update(lighting: lighting, isDark: isDark) }
        if let previous = resets, previous != state.resetToken { sceneView.resetCamera() }
        resets = state.resetToken
    }
}
