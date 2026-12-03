import Cocoa
import CoreText
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import TGUIKit

struct ChatListPassiveTextLayout {
    let text: String
    let size: CGSize
    let host: LoomHostTextLayout?

    init(_ host: LoomHostTextLayout) {
        text = host.string as String
        size = host.size
        self.host = host
    }

    init(_ value: NSAttributedString, width: CGFloat, lineLimit: Int? = nil,
         attachments: [(range: NSRange, id: String)] = []) {
        let painted: NSAttributedString
        if attachments.isEmpty {
            painted = value
        } else {
            let marked = NSMutableAttributedString(attributedString: value)
            for attachment in attachments {
                marked.removeAttribute(TextInputAttributes.embedded, range: attachment.range)
                marked.addAttribute(.foregroundColor, value: NSColor.clear, range: attachment.range)
            }
            painted = marked
        }
        let defaultFont: NSFont? = attachments.isEmpty ? nil : .normal(.text)
        let shape = TextSystem.shapeAttributedParagraph(painted, width: width, lineLimit: lineLimit, defaultFont: defaultFont)
        text = value.string
        size = shape.size
        let lines = shape.lines.map(\.line)
        let origins = shape.lines.map { line in
            let offset = CTLineGetPenOffsetForFlush(line.line, line.flush, Double(shape.size.width))
            return CGPoint(x: line.frame.minX + offset, y: line.frame.minY)
        }
        let base = LoomHostTextLayout(lines: lines, origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                      string: painted, paletteIdentity: 0, supported: true)
        guard let base, !attachments.isEmpty else {
            host = base
            return
        }
        let boxes = attachments.compactMap { attachment -> (range: NSRange, id: String, rect: CGRect)? in
            guard let rect = base.embeddedRect(for: attachment.range), rect.width > 10 else { return nil }
            return (attachment.range, attachment.id, rect)
        }
        host = LoomHostTextLayout(lines: lines, origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                  string: painted, paletteIdentity: 0, supported: true, emojis: boxes)
    }
}

final class ChatListPassiveTextView: View {
    private static let inkInset = CGSize(width: 2, height: 3)
    private static let document = Document(
        state: [StateSlot(name: "content", initial: .list([])), StateSlot(name: "smoothText", initial: .bool(false)),
                StateSlot(name: "accessibilityRole", initial: .string("none"))],
        exprs: [Expr(code: [.slot(0)]), Expr(code: [.slot(1)]), Expr(code: [.slot(2)]), Expr(code: [.local(0)])],
        actions: [Action(ops: [.emit(name: "link", args: [3])])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)),
            Prop(.smoothFonts, .expr(1)),
            Prop(.paddingH, .constant(.double(Double(inkInset.width)))),
            Prop(.paddingV, .constant(.double(Double(inkInset.height)))),
            Prop(.accessibilityRole, .expr(2)),
            Prop(.onLink, .action(0)),
        ])],
        meta: LoomRecord(["background": .string("clear"), "acceptsFocus": .bool(false), "accessibilityLinkFrames": .bool(true)])
    )
    private let hostText = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private let themeDisposable = MetaDisposable()
    private lazy var loom = LoomView(document: Self.document, trust: .app, rendersInitially: false, hostTextRegistry: hostText)
    private var hasLinks = false
    var onLink: ((String) -> Void)?

    var images: LoomImageSource? {
        get { loom.images }
        set { loom.images = newValue }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        if #available(macOS 14.0, *) {
            clipsToBounds = false
        }
        layer?.masksToBounds = false
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
        loom.onEmit = { [weak self] event, arguments in
            guard event == "link", let target = arguments.first?.asString else { return }
            self?.onLink?(target)
        }
        addSubview(loom)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard loom.textMenu != nil || (hasLinks && onLink != nil),
              bounds.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }

    deinit {
        themeDisposable.dispose()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            themeDisposable.set((themeSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
                self?.refreshAppearance()
            }))
        } else {
            themeDisposable.set(nil)
        }
        refreshAppearance()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func update(_ layout: LoomHostTextLayout?, exposesAccessibility: Bool = false) {
        let key = "title"
        hasLinks = layout?.links.isEmpty == false
        let spans: [Value]
        if let layout {
            let generation = hostText.register(key, layout.withFixedColors())
            spans = [LoomHostText.span(id: key, generation: generation, text: layout.string as String)]
        } else {
            hostText.unregister(key)
            spans = []
        }
        setFrameSize(layout?.size ?? .zero)
        loom.performPresentationUpdate {
            loom.frame = layout == nil ? .zero : bounds.insetBy(dx: -Self.inkInset.width, dy: -Self.inkInset.height)
            loom.runtime.set("content", .list(spans))
            loom.runtime.set("accessibilityRole", .string(exposesAccessibility ? "" : "none"))
        }
        refreshAppearance()
    }

    private func refreshAppearance() {
        let filter = presentation.contentFilter
        let identity = filter.isIdentity ? nil : AnyHashable(filter)
        if loom.theme.hostTextContentFilter?.id != identity {
            loom.theme.hostTextContentFilter = identity.map { LoomHostTextContentFilter(id: $0, applyBGRA: filter.applyBGRA) }
        }
        loom.runtime.set("smoothText", .bool(backingScaleFactor == 1))
        loom.updateNow()
    }
}
