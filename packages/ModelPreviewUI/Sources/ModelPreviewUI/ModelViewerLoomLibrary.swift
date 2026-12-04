import Cocoa
import LoomCore
import LoomTelegram
import LoomUI
import ModelPreviewCore

enum ModelViewerLoomLibrary {
    static func make(_ request: ModelViewerRequest) -> (libraries: LoomLibraries, media: LoomNativeControlFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.modelViewer])
        let source = ModelPreviewSource(path: request.path, fileName: request.fileName, mimeType: request.mimeType)

        libraries.implement("modelViewer.info") { args in
            info(request, stats: args.first ?? .null)
        }
        libraries.implementAction("modelViewer.open") { _, _ in
            guard request.canOpenExternally else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                guard let url = ModelPreviewStore.shared.preparedURL(for: source) else { return }
                DispatchQueue.main.async {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        libraries.implementAction("modelViewer.showInFinder") { _, _ in
            request.showInFinder?()
        }
        libraries.implementAction("modelViewer.saveAs") { _, _ in
            request.saveAs?()
        }

        let media: LoomNativeControlFactory = { element, changed in
            guard element.style.image.hasPrefix("modelViewer:") else { return nil }
            return ModelViewerSceneControl(source: source, changed: changed)
        }
        return (libraries, media)
    }

    private static func info(_ request: ModelViewerRequest, stats: Value) -> Value {
        var fields: [String: Value] = [
            "size": .string(ByteCountFormatter.string(fromByteCount: request.fileSize, countStyle: .file)),
        ]
        if let ext = ModelPreviewFormat.fileExtension(fileName: request.fileName, mimeType: request.mimeType) {
            fields["format"] = .string(ext)
        }
        guard case let .record(stats) = stats else { return .record(fields) }
        let dimension = NumberFormatter()
        dimension.numberStyle = .decimal
        dimension.maximumSignificantDigits = 4
        dimension.usesSignificantDigits = true
        fields["dimensions"] = .list(["x", "y", "z"].map { key in
            let value = Float(stats[key]?.asDouble ?? 0)
            return .string(dimension.string(from: NSNumber(value: value)) ?? "\(value)")
        })
        return .record(fields)
    }
}

private final class ModelViewerSceneControl: LoomNativeControl {
    private let sceneView = ModelPreviewSceneView(frame: .zero)
    private var task: ModelPreviewTask?
    private var model: ModelPreviewModel?
    private var lighting: ModelPreviewLighting = .studio
    private var isDark = false
    private var resets: String?

    var view: NSView { sceneView }

    init(source: ModelPreviewSource, changed: @escaping (Value) -> Void) {
        sceneView.scrollZooms = true
        sceneView.rightDragPans = true
        sceneView.doubleClickResets = true
        task = ModelPreviewStore.shared.loadModel(source, completion: { [weak self] model in
            guard let self else { return }
            self.task = nil
            self.model = model
            if let model {
                self.sceneView.set(model: model, orbit: nil, lighting: self.lighting, isDark: self.isDark)
                let stats = model.statistics
                let dimensions = stats.dimensions
                changed(.record([
                    "status": .string("loaded"),
                    "stats": .record([
                        "vertices": .int(stats.vertexCount),
                        "triangles": .int(stats.triangleCount),
                        "meshes": .int(stats.meshCount),
                        "x": .double(Double(dimensions.x)),
                        "y": .double(Double(dimensions.y)),
                        "z": .double(Double(dimensions.z))
                    ])
                ]))
            } else {
                changed(.record(["status": .string("failed"), "stats": .null]))
            }
        })
    }

    deinit {
        task?.cancel()
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let parts = element.style.image.split(separator: ":").map(String.init)
        guard parts.count >= 6 else { return }
        let wireframe = parts[1] == "1"
        if sceneView.isWireframe != wireframe { sceneView.isWireframe = wireframe }
        let rotate = parts[2] == "1"
        if sceneView.isAutoRotating != rotate { sceneView.isAutoRotating = rotate }
        let lighting: ModelPreviewLighting = parts[3] == "soft" ? .soft : parts[3] == "dramatic" ? .dramatic : .studio
        let background: NSColor
        let isDark: Bool
        switch parts[4] {
        case "light":
            background = NSColor(white: 0.94, alpha: 1)
            isDark = false
        case "dark":
            background = NSColor(white: 0.1, alpha: 1)
            isDark = true
        default:
            background = NSColor(cgColor: theme.color(nil, default: "background")) ?? .clear
            isDark = theme.isDark
        }
        if sceneView.backgroundColor != background { sceneView.backgroundColor = background }
        if lighting != self.lighting || isDark != self.isDark || sceneView.lighting != lighting || sceneView.isDark != isDark {
            self.lighting = lighting
            self.isDark = isDark
            sceneView.update(lighting: lighting, isDark: isDark)
        }
        if let previous = resets, previous != parts[5] {
            sceneView.resetCamera()
        }
        resets = parts[5]
    }
}
