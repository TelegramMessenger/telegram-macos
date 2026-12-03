import Cocoa
import AppAnalytics
import ColorPalette
import CoreImage
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit

final class EditVideoToolsPreviewView: View {
    let imageView = ImageView()
    let control = EditVideoOriginalPreviewControl()
    var imageSize: NSSize = NSMakeSize(16, 9)
    var onWindowChange: ((Window?) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        imageView.contentGravity = .resizeAspect
        imageView.isAccessibilityDecorative = true
        addSubview(imageView)
        addSubview(control)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func set(_ image: CGImage) {
        imageSize = image.size
        imageView.image = image
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let fitted = imageSize.aspectFitted(NSMakeSize(max(1, frame.width), max(1, frame.height)))
        imageView.frame = NSMakeRect(floor((frame.width - fitted.width) / 2.0), floor((frame.height - fitted.height) / 2.0), fitted.width, fitted.height)
        control.frame = imageView.frame
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window as? Window)
    }
}

private final class EditVideoToolsPreviewControl: LoomNativeControl {
    private let preview: EditVideoToolsPreviewView
    private var showsOriginal = false

    var view: NSView { preview }

    init(preview: EditVideoToolsPreviewView, changed: @escaping (Value) -> Void) {
        self.preview = preview
        preview.control.set(handler: { _ in
            changed(.bool(true))
        }, for: .Down)
        preview.control.set(handler: { _ in
            changed(.bool(false))
        }, for: .Up)
        preview.control.accessibilityPress = { [weak self] in
            guard let self else { return }
            changed(.bool(!self.showsOriginal))
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        showsOriginal = element.style.image.hasSuffix(":original")
        preview.control.setAccessibilityLabel(showsOriginal ? L.editVideo.toolsControllerShowEdited : L.editVideo.toolsControllerShowOriginal)
    }
}

final class EditVideoToolsSession {
    let still: CGImage
    let spec: EditVideoRenderSpec
    private let enhance: [CIFilter]
    weak var preview: EditVideoToolsPreviewView?
    weak var modal: LoomModalController?
    private weak var attachedWindow: Window?
    private var resizeObserver: NSObjectProtocol?

    init(still: CGImage, spec: EditVideoRenderSpec) {
        self.still = EditVideoToolsSession.downscaled(still, maxSide: 1280)
        self.spec = spec
        self.enhance = CIImage(cgImage: self.still).autoAdjustmentFilters(options: [.redEye: false])
    }

    deinit {
        detach()
    }

    private static func downscaled(_ image: CGImage, maxSide: CGFloat) -> CGImage {
        let side = CGFloat(max(image.width, image.height))
        guard side > maxSide else {
            return image
        }
        let scale = maxSide / side
        let scaled = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return EditVideoRenderer.context.createCGImage(scaled, from: scaled.extent) ?? image
    }

    func makePreview() -> EditVideoToolsPreviewView {
        let preview = EditVideoToolsPreviewView(frame: .zero)
        preview.onWindowChange = { [weak self] window in
            self?.attach(window)
        }
        self.preview = preview
        render(tools: spec.tools, tint: spec.tint, original: false)
        return preview
    }

    func render(tools: [EditVideoTool: Int], tint: EditVideoTint, original: Bool) {
        var current = spec
        current.tools = original ? [:] : tools
        current.tint = original ? EditVideoTint() : tint
        let output = EditVideoRenderer.render(CIImage(cgImage: still), spec: current, enhance: enhance, outputSize: nil)
        if let image = EditVideoRenderer.context.createCGImage(output, from: output.extent) {
            preview?.set(image)
        }
    }

    private func attach(_ window: Window?) {
        if attachedWindow === window { return }
        detach()
        guard let window else { return }
        attachedWindow = window
        resize(window)
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self, weak window] _ in
            guard let self, let window else { return }
            self.resize(window)
        }
    }

    private func resize(_ window: Window) {
        guard let modal, let size = window.contentView?.frame.size, size.width > 80, size.height > 80 else { return }
        modal.modal?.resize(with: NSMakeSize(size.width - 80, size.height - 80), animated: false)
    }

    func detach() {
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        resizeObserver = nil
        attachedWindow = nil
    }
}

enum EditVideoToolsLoomLibrary {
    struct Screen {
        let state: [String: Value]
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        let meta: [String: Value]
        let onResult: (Value) -> Void
        let onClose: () -> Void
        let session: EditVideoToolsSession
    }

    static func hex(_ color: UInt32?) -> String {
        color.map { String(format: "%06x", $0) } ?? "none"
    }

    static func color(_ value: Value?) -> UInt32? {
        guard let text = value?.asString, text != "none" else { return nil }
        return UInt32(text, radix: 16)
    }

    static func tools(_ value: Value?) -> [EditVideoTool: Int] {
        guard case let .record(record)? = value else { return [:] }
        var result: [EditVideoTool: Int] = [:]
        for tool in EditVideoTool.allCases {
            if let amount = record[tool.rawValue]?.asInt {
                result[tool] = amount
            }
        }
        return result
    }

    static func tint(_ value: Value?) -> EditVideoTint {
        var tint = EditVideoTint()
        guard case let .record(record)? = value else { return tint }
        tint.shadowsColor = color(record["shadowsColor"])
        tint.shadowsIntensity = record["shadowsIntensity"]?.asInt ?? tint.shadowsIntensity
        tint.highlightsColor = color(record["highlightsColor"])
        tint.highlightsIntensity = record["highlightsIntensity"]?.asInt ?? tint.highlightsIntensity
        return tint
    }

    static func value(_ tools: [EditVideoTool: Int]) -> Value {
        .record(Dictionary(uniqueKeysWithValues: EditVideoTool.allCases.map { ($0.rawValue, Value.int(tools[$0] ?? 0)) }))
    }

    static func value(_ tint: EditVideoTint) -> Value {
        .record([
            "shadowsColor": .string(hex(tint.shadowsColor)),
            "shadowsIntensity": .int(tint.shadowsIntensity),
            "highlightsColor": .string(hex(tint.highlightsColor)),
            "highlightsIntensity": .int(tint.highlightsIntensity),
        ])
    }

    static func swatches(_ colors: [UInt32]) -> Value {
        .list([.record(["id": .string("none"), "color": .string("#00000000"), "label": .string(L.voiceOver.commonClear)])] + colors.map { color in
            .record([
                "id": .string(hex(color)),
                "color": .string("#" + hex(color)),
                "label": .string("\(L.voiceOver.commonColor) #\(String(format: "%06X", color))"),
            ])
        })
    }

    static func valueText(_ value: Int, maximum: Int) -> String {
        guard value != 0 else { return "" }
        let normalized = Double(value) / Double(max(1, abs(maximum)))
        return String(format: normalized > 0 ? "+%0.2f" : "%0.2f", normalized)
    }

    static func make(still: CGImage, spec: EditVideoRenderSpec, analyticsContext: AnalyticsContext?, size: NSSize? = nil, completion: @escaping ([EditVideoTool: Int], EditVideoTint) -> Void) -> Screen {
        let session = EditVideoToolsSession(still: still, spec: spec)
        let libraries = LoomLibraries([LoomTelegramLibraries.videoTools])
        libraries.implement("videoTools.tools") { _ in
            .list(EditVideoTool.allCases.map { tool in
                .record(["id": .string(tool.rawValue), "title": .string(tool.title), "min": .int(tool.minimum), "max": .int(tool.maximum)])
            })
        }
        libraries.implement("videoTools.swatches") { args in
            swatches(args.first?.asString == "highlights" ? EditVideoTint.highlightsColors : EditVideoTint.shadowsColors)
        }
        libraries.implement("videoTools.valueText") { args in
            .string(valueText(args.first?.asInt ?? 0, maximum: args.count > 1 ? args[1].asInt ?? 100 : 100))
        }
        libraries.implementAction("videoTools.render") { args, _ in
            guard args.count >= 3 else { return }
            session.render(tools: tools(args[0]), tint: tint(args[1]), original: args[2].isTruthy)
        }

        let media: LoomNativeControlFactory = { element, changed in
            if element.style.image.hasPrefix("videoTools:preview") {
                return EditVideoToolsPreviewControl(preview: session.makePreview(), changed: changed)
            }
            return nil
        }

        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, modalSize in
            let modal = LoomModalController(screen, modalInteractions: interactions, size: modalSize)
            screen.analyticsContext = analyticsContext
            modal.analyticsContext = analyticsContext
            session.modal = modal
            return modal
        }

        let modalSize = size ?? EditVideoCropLoomLibrary.initialModalSize()
        return Screen(
            state: [
                "tools": value(spec.tools),
                "tint": value(spec.tint),
                "initialTools": value(spec.tools),
                "initialTint": value(spec.tint),
            ],
            libraries: libraries,
            media: media,
            modal: modal,
            meta: [
                "width": .double(Double(modalSize.width)),
                "height": .double(Double(modalSize.height)),
            ],
            onResult: { result in
                guard case let .record(r) = result else { return }
                completion(tools(r["tools"]).filter { $0.value != 0 }, tint(r["tint"]))
            },
            onClose: {
                session.detach()
            },
            session: session
        )
    }
}
