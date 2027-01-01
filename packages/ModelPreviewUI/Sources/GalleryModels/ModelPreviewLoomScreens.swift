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
    private var task: Progress?, model: ModelPreviewModel?, smartTap: PlatformObservation?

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
    }

    deinit {
        task?.cancel()
        smartTap?.cancel()
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("modelViewer") { self }
        smartTap = Platform.current.input.monitorLocal(mask: 1 << 32) { [weak screen] event in
            screen?.handle("smartTap")
            return event
        }
        task = ModelPreviewStore.shared.loadModel(source) { [weak self, weak screen] model in
            guard let self, let screen else { return }
            self.model = model
            guard let model else { return screen.set("status", "failed") }
            let stats = model.summary, size = model.dimensions
            let d = NumberFormatter(); d.numberStyle = .decimal; d.maximumSignificantDigits = 4; d.usesSignificantDigits = true
            let dimensions = [size.x, size.y, size.z].map { Value.string(d.string(from: NSNumber(value: Float($0))) ?? "\(Float($0))") }
            screen.set("stats", ["vertices": .int(stats.vertices), "triangles": .int(stats.triangles), "meshes": .int(stats.meshes), "dimensions": .list(dimensions)])
            screen.set("model", (model.content as? ModelPreviewScene)?.opened(radius: model.radius) ?? .null)
            screen.set("status", "loaded")
        }
    }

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
        LoomScreens.present("model.viewer", environment: environment, for: window, state: ["scale": .double(Double(window.backingScaleFactor))], native: ["request": ModelViewerTarget(request)])
    }
}
