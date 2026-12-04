import Cocoa
import TGUIKit
import ColorPalette
import Localization
import LoomCore
import LoomUI
import class SwiftSignalKit.MetaDisposable

enum EditImageCanvasGlyph {
    static func close(_ size: CGFloat = 16, color: NSColor = .white) -> CGImage {
        return generateImage(NSMakeSize(size, size), rotatedContext: { size, context in
            context.clear(size.bounds)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(2.0)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: 2, y: 2))
            context.addLine(to: CGPoint(x: size.width - 2, y: size.height - 2))
            context.move(to: CGPoint(x: size.width - 2, y: 2))
            context.addLine(to: CGPoint(x: 2, y: size.height - 2))
            context.strokePath()
        })!
    }

    static func check(_ size: CGFloat = 18, color: NSColor = .white) -> CGImage {
        return generateImage(NSMakeSize(size, size), rotatedContext: { size, context in
            context.clear(size.bounds)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(2.2)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.move(to: CGPoint(x: size.width * 0.15, y: size.height * 0.52))
            context.addLine(to: CGPoint(x: size.width * 0.4, y: size.height * 0.76))
            context.addLine(to: CGPoint(x: size.width * 0.86, y: size.height * 0.26))
            context.strokePath()
        })!
    }

    static func alignment(_ alignment: EditImageCanvasEntity.TextAlignment, color: NSColor = .white) -> CGImage {
        return generateImage(NSMakeSize(24, 24), rotatedContext: { size, context in
            context.clear(size.bounds)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(2.0)
            context.setLineCap(.round)
            let widths: [CGFloat] = [16, 10, 16, 10]
            for (i, width) in widths.enumerated() {
                let y = 6.0 + CGFloat(i) * 4.0
                let x: CGFloat
                switch alignment {
                case .left:
                    x = 4
                case .center:
                    x = (size.width - width) / 2.0
                case .right:
                    x = size.width - 4 - width
                }
                context.move(to: CGPoint(x: x, y: y))
                context.addLine(to: CGPoint(x: x + width, y: y))
            }
            context.strokePath()
        })!
    }

    static func vector(_ type: EditImageCanvasEntity.VectorType, color: NSColor = .white) -> CGImage {
        return generateImage(NSMakeSize(24, 24), rotatedContext: { size, context in
            context.clear(size.bounds)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(2.0)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.move(to: CGPoint(x: 4, y: 12))
            context.addLine(to: CGPoint(x: 20, y: 12))
            if type != .line {
                context.move(to: CGPoint(x: 15, y: 7))
                context.addLine(to: CGPoint(x: 20, y: 12))
                context.addLine(to: CGPoint(x: 15, y: 17))
            }
            if type == .twoSidedArrow {
                context.move(to: CGPoint(x: 9, y: 7))
                context.addLine(to: CGPoint(x: 4, y: 12))
                context.addLine(to: CGPoint(x: 9, y: 17))
            }
            context.strokePath()
        })!
    }
}

final class EditImageCanvasModeButton: ImageButton {
    private static let document = Document(
        state: [StateSlot(name: "caption", initial: .list([])), StateSlot(name: "smoothText", initial: .bool(false))],
        exprs: [Expr(code: [.slot(0)]), Expr(code: [.slot(1)])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)), Prop(.smoothFonts, .expr(1)),
            Prop(.accessibilityRole, .constant(.string("none")))
        ])],
        meta: LoomRecord(["background": .string("clear"), "acceptsFocus": .bool(false), "structuralAnimation": .int(0)])
    )

    private let registry = LoomHostText(limit: 1)
    private let presentationDisposable = MetaDisposable()
    private let caption: LoomView
    private var title = ""
    private let titleFont = NSFont.medium(.text)
    var isChosen = false

    convenience init(title: String) {
        self.init(frame: .zero)
        self.title = title
        updateCaption()
    }

    required init(frame frameRect: NSRect) {
        caption = LoomView(document: Self.document, frame: .zero, trust: .app, rendersInitially: false, hostTextRegistry: registry)
        super.init(frame: frameRect)
        autohighlight = false
        disableActions()
        caption.backgroundToken = "clear"
        caption.acceptsFocus = false
        caption.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            caption.clipsToBounds = false
        }
        addSubview(caption)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        presentationDisposable.dispose()
    }

    override var isEnabled: Bool {
        didSet {
            if isEnabled != oldValue {
                updateCaption()
            }
        }
    }

    override var accessibilityDefaultLabel: String? {
        title.isEmpty ? super.accessibilityDefaultLabel : title
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return isAccessibilityElement() ? .radioButton : super.accessibilityRole()
    }

    override func accessibilityValue() -> Any? {
        return isAccessibilityElement() ? NSNumber(value: isChosen) : super.accessibilityValue()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === caption || hit.isDescendant(of: caption) ? self : hit
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            presentationDisposable.set(presentationThemeSignal.start(next: { [weak self] theme in
                self?.updatePresentation(theme.contentFilter)
            }))
        } else {
            presentationDisposable.set(nil)
        }
        updatePresentation()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updatePresentation()
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        let captionSize = caption.frame.size
        let origin = CGPoint(x: round((size.width - captionSize.width) / 2), y: floor((size.height - captionSize.height) / 2))
        transition.updateFrame(view: caption, frame: CGRect(origin: origin, size: captionSize))
    }

    private func updateCaption() {
        let color = NSColor.white.withAlphaComponent(isEnabled ? 1 : 0.5)
        let attributed = NSAttributedString.initialize(string: title, color: color, font: titleFont)
        let layout = TextSystem.shapeAttributedText(attributed, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1)
        let spans: [LoomCore.Value]
        if let layout {
            let generation = registry.register("caption", layout.withFixedColors())
            spans = [.record(["text": .string(title), "host": "caption", "gen": .int(Int(generation))])]
        } else {
            registry.unregister("caption")
            spans = []
        }
        caption.performPresentationUpdate {
            caption.setFrameSize(layout?.size ?? .zero)
            caption.runtime.set("caption", .list(spans))
            updatePresentation()
        }
        updateLayout()
    }

    private func updatePresentation(_ filter: ContentFilter = presentation.contentFilter) {
        let filterID = filter.isIdentity ? nil : AnyHashable(filter)
        if caption.theme.hostTextContentFilter?.id != filterID {
            caption.theme.hostTextContentFilter = filterID.map {
                LoomHostTextContentFilter(id: $0, applyBGRA: filter.applyBGRA)
            }
        }
        caption.runtime.set("smoothText", .bool(backingScaleFactor == 1))
        caption.updateNow()
    }
}

func editImageCanvasColorName(_ color: EditImageCanvasColor) -> String {
    return localizedString(color.accessibilityHueKey)
}

extension EditImageCanvasColor {
    var accessibilityHueKey: String {
        withAlpha(1.0).nsColor.accessibilityHueKey
    }
}

func applyGlass(_ button: ImageButton, tintColor: NSColor? = nil) {
    button.scaleOnClick = true
    button.autohighlight = false
    button.animates = false
    button.disableActions()
    button.setGlassEffect(tintColor: tintColor, forceAppearance: .forceDark)
}

final class EditImageCanvasSizeSlider: View {
    var value: CGFloat = 0.5 {
        didSet {
            needsDisplay = true
        }
    }
    var onChange: ((CGFloat, Bool) -> Void)?
    var onPreview: ((CGFloat?) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var trackRect: CGRect {
        return NSMakeRect(0, 12, frame.width, frame.height - 24)
    }

    override func draw(_ layer: CALayer, in ctx: CGContext) {
        super.draw(layer, in: ctx)
        let track = trackRect
        let path = CGMutablePath()
        path.move(to: CGPoint(x: track.midX - 9, y: track.minY))
        path.addLine(to: CGPoint(x: track.midX + 9, y: track.minY))
        path.addLine(to: CGPoint(x: track.midX + 2, y: track.maxY))
        path.addLine(to: CGPoint(x: track.midX - 2, y: track.maxY))
        path.closeSubpath()
        ctx.addPath(path)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.35).cgColor)
        ctx.fillPath()

        let knobSize: CGFloat = 24
        let y = track.minY + (1 - value) * track.height
        let knob = NSMakeRect(track.midX - knobSize / 2, y - knobSize / 2, knobSize, knobSize)
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: NSColor.black.withAlphaComponent(0.3).cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: knob)
    }

    private func updateValue(with event: NSEvent, final: Bool) {
        let point = convert(event.locationInWindow, from: nil)
        let track = trackRect
        let updated = 1.0 - max(0, min(1, (point.y - track.minY) / track.height))
        value = updated
        onChange?(updated, final)
        onPreview?(final ? nil : updated)
    }

    override func mouseDown(with event: NSEvent) {
        updateValue(with: event, final: false)
    }

    override func mouseDragged(with event: NSEvent) {
        updateValue(with: event, final: false)
    }

    override func mouseUp(with event: NSEvent) {
        updateValue(with: event, final: true)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY / (event.hasPreciseScrollingDeltas ? 300.0 : 30.0)
        value = max(0, min(1, value + delta))
        onChange?(value, true)
    }

    override func isAccessibilityElement() -> Bool {
        return TGUIKitAccessibility.isEnabled && !TGUIKitAccessibility.isVisuallyHidden(self)
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .slider
    }

    override func accessibilityLabel() -> String? {
        return L.voiceOver.imageEditorBrushSize
    }

    override func accessibilityValue() -> Any? {
        return "\(Int((value * 100).rounded()))%"
    }

    override func accessibilityPerformIncrement() -> Bool {
        return adjustAccessibilityValue(by: 0.1)
    }

    override func accessibilityPerformDecrement() -> Bool {
        return adjustAccessibilityValue(by: -0.1)
    }

    private func adjustAccessibilityValue(by delta: CGFloat) -> Bool {
        let updated = max(0, min(1, value + delta))
        guard updated != value else {
            return false
        }
        value = updated
        onChange?(updated, true)
        NSAccessibility.post(element: self, notification: .valueChanged)
        return true
    }
}

final class EditImageCanvasDelayTimer {
    private var timer: Timer?
    private let timeout: Double
    private let action: () -> Void

    init(timeout: Double, action: @escaping () -> Void) {
        self.timeout = timeout
        self.action = action
    }

    func start() {
        let action = self.action
        let timer = Timer(timeInterval: timeout, repeats: false, block: { _ in
            action()
        })
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
    }

    deinit {
        timer?.invalidate()
    }
}
