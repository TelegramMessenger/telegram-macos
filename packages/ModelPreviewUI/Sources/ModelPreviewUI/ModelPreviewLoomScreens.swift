import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import ModelPreviewCore
import PlatformServices
import TelegramTheme

final class ModelViewerTarget: LoomAppDataHost, LoomScreenLibrary {
    let request: ModelViewerRequest, source: ModelPreviewSource
    init(_ request: ModelViewerRequest) {
        self.request = request
        source = ModelPreviewSource(path: request.path, fileName: request.fileName, mimeType: request.mimeType)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state = [
            "bytes": .int(Int(request.fileSize)),
            "format": ModelPreviewFormat.fileExtension(fileName: request.fileName, mimeType: request.mimeType).map(Value.string) ?? .null,
            "canOpen": .bool(request.canOpenExternally),
            "canFinder": .bool(request.showInFinder != nil),
            "canSave": .bool(request.saveAs != nil),
        ]
        screen.state["title"] = request.fileName.map(Value.string)
        screen.media = { [source] element, changed in element.style.image.hasPrefix("modelViewer:") ? ModelViewerSceneControl(source: source, changed: changed) : nil }
    }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("modelViewer") { self } }

    func perform(_ action: LoomActionRequest, call _: LoomCall) {
        switch action.fields {
        case .openModel:
            guard request.canOpenExternally else { return }
            let source = self.source
            DispatchQueue.global(qos: .userInitiated).async {
                guard let url = ModelPreviewStore.shared.preparedURL(for: source) else { return }
                DispatchQueue.main.async { Platform.current.workspace.open(url) }
            }
        case .showModelInFinder: request.showInFinder?()
        case .saveModelAs: request.saveAs?()
        default: break
        }
    }
}

public enum ModelPreviewLoomScreens {
    public static func register() {
        Platform.modelPreview = Platform.modelPreview ?? LoomModelPreview()
        LoomNativeSlots.register("model.preview.bubble") { (_: Void) in
            let bubble = ModelPreviewBubbleView()
            return LoomViewSlot(bubble.view, owner: bubble)
        }
    }

    public static func open(_ request: ModelViewerRequest, for window: PlatformWindow) {
        guard let environment = InputDataUIHooks.loomEnvironment(theme) else { return }
        LoomScreens.present("model.viewer", environment: environment, for: window, native: ["request": ModelViewerTarget(request)])
    }
}

final class ModelViewerSceneControl: LoomSlotControl {
    let sceneView: PlatformModelPreviewView
    private var task: Progress?, resets: String?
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
            let stats = model.summary, size = model.dimensions
            let d = NumberFormatter(); d.numberStyle = .decimal; d.maximumSignificantDigits = 4; d.usesSignificantDigits = true
            let dimensions = [size.x, size.y, size.z].map { Value.string(d.string(from: NSNumber(value: Float($0))) ?? "\(Float($0))") }
            changed(["status": "loaded", "stats": ["vertices": .int(stats.vertices), "triangles": .int(stats.triangles), "meshes": .int(stats.meshes), "dimensions": .list(dimensions)]])
        })
    }

    deinit { task?.cancel() }

    func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        let state = slot.image.split(separator: ":")
        guard state.count >= 6 else { return }
        if sceneView.isWireframe != (state[1] == "1") { sceneView.isWireframe.toggle() }
        if sceneView.isAutoRotating != (state[2] == "1") { sceneView.isAutoRotating.toggle() }
        let lighting: PlatformModelLighting = state[3] == "soft" ? .soft : state[3] == "dramatic" ? .dramatic : .studio
        let (background, isDark): (PlatformColor, Bool) = switch state[4] {
        case "light": (PlatformColor(red: 0.94, green: 0.94, blue: 0.94), false)
        case "dark": (PlatformColor(red: 0.1, green: 0.1, blue: 0.1), true)
        default: (PlatformColor(theme.color(nil, default: "background")), theme.isDark)
        }
        sceneView.backgroundTint = background
        if sceneView.lighting != lighting || sceneView.isDark != isDark { sceneView.update(lighting: lighting, isDark: isDark) }
        if let previous = resets, previous != state[5] { sceneView.resetCamera() }
        resets = String(state[5])
    }
}
