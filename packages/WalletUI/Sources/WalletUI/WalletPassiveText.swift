import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TGUIKit

extension LoomHostText {
    func registerWalletSpans(_ layout: LoomHostTextLayout, id: String) -> Value {
        let generation = register(id, layout.withFixedColors())
        return .list([.record([
            "text": .string(layout.string as String), "host": .string(id), "gen": .int(Int(generation)),
        ])])
    }
}

struct WalletPassiveText {
    let attributedString: NSAttributedString
    private let maximumNumberOfLines: Int?
    private let alignment: TextSystem.AttributedTextAlignment
    private var constrainedWidth: CGFloat = 0
    private(set) var layout: LoomHostTextLayout?

    var layoutSize: CGSize { layout?.size ?? .zero }
    var firstBaseline: CGFloat? { layout?.origins.first?.y }

    init(_ text: NSAttributedString, maximumNumberOfLines: Int?, alignment: TextSystem.AttributedTextAlignment = .natural) {
        attributedString = text
        self.maximumNumberOfLines = maximumNumberOfLines
        self.alignment = alignment
    }

    mutating func measure(width: CGFloat) {
        if width != 0 {
            constrainedWidth = width
        }
        let shapingWidth = max(CGFloat.leastNonzeroMagnitude, min(constrainedWidth, .greatestFiniteMagnitude))
        layout = TextSystem.shapeAttributedText(attributedString, maxWidth: shapingWidth, alignment: alignment, lineLimit: maximumNumberOfLines)
    }
}

class WalletPassiveTextView: Control {
    private static let document = try? LoomScreenSource.bundled(id: "wallet.passive-text", bundle: .module).bundledDocument()

    static let fallbackDocument = Document(
        state: [StateSlot(name: "content", initial: .list([])), StateSlot(name: "smoothText", initial: .bool(false))],
        exprs: [Expr(code: [.slot(0)]), Expr(code: [.slot(1)])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)), Prop(.smoothFonts, .expr(1)),
            Prop(.accessibilityRole, .constant(.string("none")))
        ])],
        meta: LoomRecord(["background": .string("clear"), "acceptsFocus": .bool(false), "structuralAnimation": .int(0)])
    )

    private let hostText: LoomHostText
    private let loom: LoomView?
    private let appliesContentFilter: Bool
    private var spokenText: String?

    required convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, fallbackDocument: nil)
    }

    init(frame frameRect: NSRect, fallbackDocument: Document?, appliesContentFilter: Bool = false) {
        let hostText = LoomHostText(limit: 1, keepsTextForRegistration: true)
        self.hostText = hostText
        self.appliesContentFilter = appliesContentFilter
        loom = (Self.document ?? fallbackDocument).map { LoomView(document: $0, trust: .app, rendersInitially: false, hostTextRegistry: hostText) }
        super.init(frame: frameRect)
        userInteractionEnabled = false
        clipsToBounds = false
        if let loom {
            loom.backgroundToken = "clear"
            loom.acceptsFocus = false
            loom.clipsToBounds = false
            addSubview(loom)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard let loom, hit === loom else { return hit }
        return isEventLess ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    func setRenderedTextOpacity(_ opacity: Float) {
        loom?.layer?.opacity = opacity
    }

    func refreshContentFilter() {
        guard let loom, updateContentFilter(in: loom) else { return }
        loom.updateNow()
    }

    func update(_ text: WalletPassiveText) {
        update(text.layout, attributedString: text.attributedString)
    }

    func update(_ layout: LoomHostTextLayout?, attributedString: NSAttributedString) {
        let value = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(attributedString))
        spokenText = value.isEmpty ? nil : value
        setFrameSize(layout?.size ?? .zero)
        guard let loom else { return }
        let spans: [Value]
        if let layout {
            let generation = hostText.register("label", layout.withPaletteIdentity(loom.theme.identity))
            spans = [.record(["text": .string(attributedString.string), "host": .string("label"), "gen": .int(Int(generation))])]
        } else {
            hostText.unregister("label")
            spans = []
        }
        loom.performPresentationUpdate {
            updateContentFilter(in: loom)
            loom.frame = bounds
            loom.runtime.set("smoothText", .bool(backingScaleFactor == 1))
            loom.runtime.set("content", .list(spans))
        }
        loom.updateNow()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            updateTextSmoothing()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateTextSmoothing(refreshesContentFilter: true)
    }

    @discardableResult
    private func updateContentFilter(in loom: LoomView) -> Bool {
        guard appliesContentFilter else { return false }
        let filter = presentation.contentFilter
        let filterID = filter.isIdentity ? nil : AnyHashable(filter)
        guard loom.theme.hostTextContentFilter?.id != filterID else { return false }
        loom.theme.hostTextContentFilter = filterID.map {
            LoomHostTextContentFilter(id: $0, applyBGRA: filter.applyBGRA)
        }
        return true
    }

    private func updateTextSmoothing(refreshesContentFilter: Bool = false) {
        guard let loom else { return }
        let filterChanged = refreshesContentFilter && updateContentFilter(in: loom)
        let smoothing = Value.bool(backingScaleFactor == 1)
        let smoothingChanged = loom.runtime.value(of: "smoothText") != smoothing
        guard smoothingChanged || filterChanged else { return }
        if smoothingChanged {
            loom.runtime.set("smoothText", smoothing)
        }
        loom.updateNow()
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }
    override func accessibilityValue() -> Any? { spokenText }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) {
            return !TGUIKitAccessibility.isEnabled || userInteractionEnabled
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}
