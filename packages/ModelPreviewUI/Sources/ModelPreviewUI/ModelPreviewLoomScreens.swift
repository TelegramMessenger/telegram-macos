import Cocoa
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

private final class ModelViewerSceneControl: LoomNativeControl {
    private let sceneView = ModelPreviewSceneView(frame: .zero)
    private var task: ModelPreviewTask?, resets: String?
    var view: NSView { sceneView }

    init(source: ModelPreviewSource, changed: @escaping (Value) -> Void) {
        sceneView.scrollZooms = true; sceneView.rightDragPans = true; sceneView.doubleClickResets = true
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
        let parts = element.style.image.split(separator: ":").map(String.init)
        guard parts.count >= 6 else { return }
        let wireframe = parts[1] == "1", rotate = parts[2] == "1"
        if sceneView.isWireframe != wireframe { sceneView.isWireframe = wireframe }
        if sceneView.isAutoRotating != rotate { sceneView.isAutoRotating = rotate }
        let lighting: ModelPreviewLighting = parts[3] == "soft" ? .soft : parts[3] == "dramatic" ? .dramatic : .studio
        let (background, isDark): (CGColor, Bool) = parts[4] == "light" ? (Self.gray(0.94), false) : parts[4] == "dark" ? (Self.gray(0.1), true) : (theme.color(nil, default: "background"), theme.isDark)
        sceneView.backgroundTint = background
        if sceneView.lighting != lighting || sceneView.isDark != isDark { sceneView.update(lighting: lighting, isDark: isDark) }
        if let previous = resets, previous != parts[5] { sceneView.resetCamera() }
        resets = parts[5]
    }
}
