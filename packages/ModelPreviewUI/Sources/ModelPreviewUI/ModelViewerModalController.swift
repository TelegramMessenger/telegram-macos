import Localization
import Cocoa
import TGUIKit
import TelegramTheme
import ModelPreviewCore

public struct ModelViewerRequest {
    public let path: String
    public let fileName: String?
    public let mimeType: String?
    public let fileSize: Int64
    public let canOpenExternally: Bool
    public let showInFinder: (() -> Void)?
    public let saveAs: (() -> Void)?

    public init(path: String, fileName: String?, mimeType: String?, fileSize: Int64, canOpenExternally: Bool, showInFinder: (() -> Void)?, saveAs: (() -> Void)?) {
        self.path = path
        self.fileName = fileName
        self.mimeType = mimeType
        self.fileSize = fileSize
        self.canOpenExternally = canOpenExternally
        self.showInFinder = showInFinder
        self.saveAs = saveAs
    }
}

public func showModelViewer(_ request: ModelViewerRequest, for window: Window, morphSource: (() -> NSView?)? = nil) {
    showModal(with: ModelViewerModalController(request: request), for: window, morphSource: morphSource)
}

private enum ModelViewerBackground: Int, CaseIterable {
    case automatic
    case light
    case dark

    var next: ModelViewerBackground {
        let all = ModelViewerBackground.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    var color: NSColor {
        switch self {
        case .automatic:
            return theme.colors.listBackground
        case .light:
            return NSColor(white: 0.94, alpha: 1)
        case .dark:
            return NSColor(white: 0.1, alpha: 1)
        }
    }

    var isDark: Bool {
        switch self {
        case .automatic:
            return theme.colors.isDark
        case .light:
            return false
        case .dark:
            return true
        }
    }
}

private final class ModelViewerToolButton: TextButton {
    private let symbol: String
    private let fallbackTitle: String

    init(symbol: String, title: String, tooltip: String) {
        self.symbol = symbol
        self.fallbackTitle = title
        super.init(frame: NSMakeRect(0, 0, 36, 36))
        self.toolTip = tooltip
        self.autohighlight = false
        self.scaleOnClick = true
        self.layer?.cornerRadius = 10
        self.updateAppearance(isActive: false)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateAppearance(isActive: Bool) {
        let foreground = isActive ? theme.colors.accent : theme.colors.text
        let background = isActive ? theme.colors.accent.withAlphaComponent(0.15) : theme.colors.grayForeground.withAlphaComponent(0.35)
        set(background: background, for: .Normal)
        set(background: background.withAlphaComponent(min(1, background.alphaComponent + 0.15)), for: .Highlight)
        if let image = ModelPreviewIcons.image(symbol, color: foreground, pointSize: 15) {
            set(image: image, for: .Normal)
            set(text: "", for: .Normal)
            setFrameSize(NSMakeSize(36, 36))
        } else {
            set(font: .medium(.text), for: .Normal)
            set(color: foreground, for: .Normal)
            set(text: fallbackTitle, for: .Normal)
            sizeToFit(NSMakeSize(20, 0), NSMakeSize(0, 36), thatFit: false)
            setFrameSize(NSMakeSize(frame.width, 36))
        }
    }
}

private final class ModelViewerView: View {
    let sceneView = ModelPreviewSceneView(frame: .zero)
    let toolbar = View()
    let infoContainer = View()
    let infoText = TextView()
    let statusText = TextView()

    let resetButton = ModelViewerToolButton(symbol: "arrow.counterclockwise", title: strings().modelViewerModalControllerReset, tooltip: strings().modelViewerModalControllerResetCamera)
    let wireframeButton = ModelViewerToolButton(symbol: "squareshape.split.3x3", title: strings().modelViewerModalControllerWireframe, tooltip: strings().modelViewerModalControllerWireframe)
    let rotateButton = ModelViewerToolButton(symbol: "rotate.3d", title: strings().modelViewerModalControllerRotate, tooltip: strings().modelViewerModalControllerAutoRotate)
    let lightingButton = ModelViewerToolButton(symbol: "lightbulb", title: strings().modelViewerModalControllerLight, tooltip: strings().modelViewerModalControllerLighting)
    let backgroundButton = ModelViewerToolButton(symbol: "circle.lefthalf.fill", title: strings().modelViewerModalControllerBackground, tooltip: strings().modelViewerModalControllerBackground)
    let infoButton = ModelViewerToolButton(symbol: "info.circle", title: strings().modelViewerModalControllerInfo, tooltip: strings().modelViewerModalControllerModelInfo)
    let openButton = ModelViewerToolButton(symbol: "arrow.up.forward.app", title: strings().modelViewerModalControllerOpen, tooltip: strings().modelViewerModalControllerOpenInDefaultApp)
    let finderButton = ModelViewerToolButton(symbol: "folder", title: strings().modelViewerModalControllerFinder, tooltip: strings().modelViewerModalControllerShowInFinder)
    let saveButton = ModelViewerToolButton(symbol: "square.and.arrow.down", title: strings().modelViewerModalControllerSave, tooltip: strings().modelViewerModalControllerSaveAs)

    static let headerHeight: CGFloat = 56
    static let toolbarHeight: CGFloat = 60

    var leftButtons: [ModelViewerToolButton] {
        return [resetButton, wireframeButton, rotateButton, lightingButton, backgroundButton, infoButton]
    }

    var rightButtons: [ModelViewerToolButton] = []

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(sceneView)
        addSubview(toolbar)
        addSubview(infoContainer)
        addSubview(statusText)
        infoContainer.addSubview(infoText)
        infoContainer.layer?.cornerRadius = 10
        infoText.isSelectable = false
        statusText.isSelectable = false
        statusText.userInteractionEnabled = false
        for button in leftButtons + [openButton, finderButton, saveButton] {
            toolbar.addSubview(button)
        }
        sceneView.scrollZooms = true
        sceneView.rightDragPans = true
        sceneView.doubleClickResets = true
        toolbar.backgroundColor = .clear
        infoContainer.backgroundColor = theme.colors.background.withAlphaComponent(0.85)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setStatus(_ text: String?) {
        if let text = text {
            let layout = TextViewLayout(.initialize(string: text, color: theme.colors.grayText, font: .normal(.text)), alignment: .center)
            layout.measure(width: max(100, frame.width - 60))
            statusText.update(layout)
            statusText.isHidden = false
        } else {
            statusText.isHidden = true
        }
        needsLayout = true
    }

    func setInfo(_ attributed: NSAttributedString?) {
        if let attributed = attributed {
            let layout = TextViewLayout(attributed, lineSpacing: 2)
            layout.measure(width: 260)
            infoText.update(layout)
        } else {
            infoText.update(nil)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let header = ModelViewerView.headerHeight
        let toolbarHeight = ModelViewerView.toolbarHeight
        sceneView.frame = NSMakeRect(0, header, frame.width, max(0, frame.height - header - toolbarHeight))
        toolbar.frame = NSMakeRect(0, frame.height - toolbarHeight, frame.width, toolbarHeight)

        var x: CGFloat = 16
        for button in leftButtons where !button.isHidden {
            button.setFrameOrigin(NSMakePoint(x, floor((toolbarHeight - button.frame.height) / 2)))
            x += button.frame.width + 8
        }
        var right = frame.width - 16
        for button in rightButtons.reversed() where !button.isHidden {
            right -= button.frame.width
            button.setFrameOrigin(NSMakePoint(right, floor((toolbarHeight - button.frame.height) / 2)))
            right -= 8
        }

        let infoSize = infoText.frame.size
        infoContainer.frame = NSMakeRect(16, header + 12, infoSize.width + 24, infoSize.height + 20)
        infoText.setFrameOrigin(NSMakePoint(12, 10))

        statusText.setFrameOrigin(NSMakePoint(floor((frame.width - statusText.frame.width) / 2), floor(header + (sceneView.frame.height - statusText.frame.height) / 2)))
    }
}

public final class ModelViewerModalController: ModalViewController {
    private let request: ModelViewerRequest
    private var lighting: ModelPreviewLighting = .studio
    private var backdrop: ModelViewerBackground = .automatic
    private var showsInfo: Bool = true
    private var task: ModelPreviewTask?
    private var model: ModelPreviewModel?

    private static let preferredSize = NSMakeSize(860, 640)

    public init(request: ModelViewerRequest) {
        self.request = request
        super.init(frame: NSMakeRect(0, 0, ModelViewerModalController.preferredSize.width, ModelViewerModalController.preferredSize.height))
        bar = .init(height: 0)
    }

    deinit {
        task?.cancel()
    }

    private var genericView: ModelViewerView {
        return view as! ModelViewerView
    }

    public override func viewClass() -> AnyClass {
        return ModelViewerView.self
    }

    public override var modalTheme: ModalViewController.Theme {
        return .init(border: .clear)
    }

    public override var containerBackground: NSColor {
        return theme.colors.listBackground
    }

    public override var dynamicSize: Bool {
        return true
    }

    public override func measure(size: NSSize) {
        modal?.resize(with: fittingSize(for: size), animated: false)
    }

    private func fittingSize(for windowSize: NSSize) -> NSSize {
        let preferred = ModelViewerModalController.preferredSize
        let width = max(420, min(preferred.width, windowSize.width - 80))
        let height = max(360, min(preferred.height, windowSize.height - 80))
        return NSMakeSize(width, height)
    }

    public override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        let left = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak self] in
            self?.close()
        })
        return (left, ModalHeaderData(title: request.fileName ?? strings().modelViewerModalControllerModel), nil)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        let view = genericView

        view.rightButtons = [view.openButton, view.finderButton, view.saveButton]
        view.openButton.isHidden = !request.canOpenExternally
        view.finderButton.isHidden = request.showInFinder == nil
        view.saveButton.isHidden = request.saveAs == nil

        view.resetButton.set(handler: { [weak self] _ in
            self?.genericView.sceneView.resetCamera()
        }, for: .Click)
        view.wireframeButton.set(handler: { [weak self] _ in
            guard let self = self else { return }
            let sceneView = self.genericView.sceneView
            sceneView.isWireframe = !sceneView.isWireframe
            self.updateButtons()
        }, for: .Click)
        view.rotateButton.set(handler: { [weak self] _ in
            guard let self = self else { return }
            let sceneView = self.genericView.sceneView
            sceneView.isAutoRotating = !sceneView.isAutoRotating
            self.updateButtons()
        }, for: .Click)
        view.lightingButton.set(handler: { [weak self] _ in
            guard let self = self else { return }
            self.lighting = self.lighting.next
            self.applyAppearance()
        }, for: .Click)
        view.backgroundButton.set(handler: { [weak self] _ in
            guard let self = self else { return }
            self.backdrop = self.backdrop.next
            self.applyAppearance()
        }, for: .Click)
        view.infoButton.set(handler: { [weak self] _ in
            guard let self = self else { return }
            self.showsInfo = !self.showsInfo
            self.updateButtons()
        }, for: .Click)
        view.openButton.set(handler: { [weak self] _ in
            self?.openExternally()
        }, for: .Click)
        view.finderButton.set(handler: { [weak self] _ in
            self?.request.showInFinder?()
        }, for: .Click)
        view.saveButton.set(handler: { [weak self] _ in
            self?.request.saveAs?()
        }, for: .Click)

        applyAppearance()
        updateButtons()
        updateInfo()
        view.setStatus(strings().modelViewerModalControllerLoading)

        let source = ModelPreviewSource(path: request.path, fileName: request.fileName, mimeType: request.mimeType)
        task = ModelPreviewStore.shared.loadModel(source, completion: { [weak self] model in
            guard let self = self else { return }
            self.task = nil
            self.model = model
            if let model = model {
                self.genericView.setStatus(nil)
                self.genericView.sceneView.set(model: model, orbit: nil, lighting: self.lighting, isDark: self.backdrop.isDark)
            } else {
                self.genericView.setStatus(strings().modelViewerModalControllerDisplayFailed)
            }
            self.updateInfo()
            self.updateButtons()
        })
        readyOnce()
    }

    private func applyAppearance() {
        let sceneView = genericView.sceneView
        sceneView.backgroundColor = backdrop.color
        sceneView.update(lighting: lighting, isDark: backdrop.isDark)
        genericView.lightingButton.toolTip = lightingTitle(lighting)
        updateButtons()
    }

    private func lightingTitle(_ lighting: ModelPreviewLighting) -> String {
        switch lighting {
        case .studio:
            return strings().modelViewerModalControllerLightingStudio
        case .soft:
            return strings().modelViewerModalControllerLightingSoft
        case .dramatic:
            return strings().modelViewerModalControllerLightingDramatic
        }
    }

    private func updateButtons() {
        let view = genericView
        let loaded = model != nil
        view.wireframeButton.updateAppearance(isActive: view.sceneView.isWireframe)
        view.rotateButton.updateAppearance(isActive: view.sceneView.isAutoRotating)
        view.lightingButton.updateAppearance(isActive: lighting != .studio)
        view.backgroundButton.updateAppearance(isActive: backdrop != .automatic)
        view.infoButton.updateAppearance(isActive: showsInfo)
        view.resetButton.updateAppearance(isActive: false)
        view.openButton.updateAppearance(isActive: false)
        view.finderButton.updateAppearance(isActive: false)
        view.saveButton.updateAppearance(isActive: false)
        for button in [view.resetButton, view.wireframeButton, view.rotateButton, view.lightingButton, view.backgroundButton] {
            button.isEnabled = loaded
        }
        view.infoContainer.isHidden = !showsInfo
        view.needsLayout = true
    }

    private func updateInfo() {
        let attr = NSMutableAttributedString()
        let text = theme.colors.text
        let gray = theme.colors.grayText
        attr.append(string: request.fileName ?? strings().modelViewerModalControllerModel, color: text, font: .medium(.text))

        var lines: [(String, String)] = []
        lines.append((strings().modelViewerModalControllerSize, ByteCountFormatter.string(fromByteCount: request.fileSize, countStyle: .file)))
        if let ext = ModelPreviewFormat.fileExtension(fileName: request.fileName, mimeType: request.mimeType) {
            lines.append((strings().modelViewerModalControllerFormat, ext.uppercased()))
        }
        if let stats = model?.statistics {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            let format: (Int) -> String = { formatter.string(from: NSNumber(value: $0)) ?? "\($0)" }
            lines.append((strings().modelViewerModalControllerVertices, format(stats.vertexCount)))
            lines.append((strings().modelViewerModalControllerTriangles, format(stats.triangleCount)))
            lines.append((strings().modelViewerModalControllerMeshes, format(stats.meshCount)))
            let d = stats.dimensions
            lines.append((strings().modelViewerModalControllerDimensions, "\(formatDimension(d.x)) × \(formatDimension(d.y)) × \(formatDimension(d.z))"))
        }
        for (title, value) in lines {
            attr.append(string: "\n\(title): ", color: gray, font: .normal(.short))
            attr.append(string: value, color: text, font: .normal(.short))
        }
        genericView.setInfo(attr)
    }

    private func formatDimension(_ value: Float) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumSignificantDigits = 4
        formatter.usesSignificantDigits = true
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private func openExternally() {
        let source = ModelPreviewSource(path: request.path, fileName: request.fileName, mimeType: request.mimeType)
        DispatchQueue.global(qos: .userInitiated).async {
            guard let url = ModelPreviewStore.shared.preparedURL(for: source) else {
                return
            }
            DispatchQueue.main.async {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
