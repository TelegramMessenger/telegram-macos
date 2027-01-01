import Colors
import Foundation
import LoomApp; import LoomCore
import LoomUI
import PlatformServices

final class PortableTextEditors: PlatformTextEditors {
    func makeEditor(size: CGSize, attributes: [NSAttributedString.Key: Any], rules: PlatformTextLineRules) -> PlatformTextEditor {
        PortableTextEditor(size: size, attributes: attributes, rules: rules)
    }

    func makeLayout(size: CGSize, rules: PlatformTextLineRules) -> PlatformTextLayout {
        PortableTextLayout(LoomEditorText(width: size.width), size: size, rules: rules)
    }

    func makeFlow(_ text: NSAttributedString, width: CGFloat) -> PlatformTextFlow? { LoomFormattedText(text, width: width) }
}

private protocol LineRules {
    init?(block: NSAttributedString.Key, plain: PlatformTextLineRules.Room, first: PlatformTextLineRules.Room, following: PlatformTextLineRules.Room)
    init(line: @escaping (CGRect, Int) -> CGRect, before: @escaping (Int) -> CGFloat, after: @escaping (Int) -> CGFloat)
}

private extension LineRules {
    init?(block: NSAttributedString.Key, plain: PlatformTextLineRules.Room, first: PlatformTextLineRules.Room, following: PlatformTextLineRules.Room) {
        return nil
    }

    init(line: @escaping (CGRect, Int) -> CGRect, before: @escaping (Int) -> CGFloat, after: @escaping (Int) -> CGFloat) {
        preconditionFailure("The rules of lines are data")
    }

    static func make(_ rules: PlatformTextLineRules, in lines: LoomEditorText) -> Self {
        func room(_ index: Int, _ opening: Bool, _ lines: LoomEditorText?) -> PlatformTextLineRules.Room {
            lines.map { rules.room(at: index, opening: opening, in: $0.text) } ?? (0, 0, 0, 0)
        }
        return Self(block: rules.block, plain: rules.plain, first: rules.first, following: rules.following) ?? Self(line: { [weak lines] full, index in
            let room = room(index, true, lines)
            return CGRect(x: full.minX + room.x, y: full.minY, width: full.width + room.width, height: full.height)
        }, before: { [weak lines] in room($0, true, lines).before }, after: { [weak lines] in room($0, false, lines).after })
    }
}

extension LoomEditorLineRules: LineRules {}

final class PortableTextLayout: PlatformTextLayout {
    private let lines: LoomEditorText
    private var height: CGFloat
    var lineLimit = 0
    var truncatesTail = false
    var onInvalidate: (() -> Void)?

    init(_ lines: LoomEditorText, size: CGSize, rules: PlatformTextLineRules) {
        (self.lines, height) = (lines, size.height)
        lines.width = size.width
        lines.padding = 5
        lines.rules = LoomEditorLineRules.make(rules, in: lines)
    }

    var text: NSMutableAttributedString { lines.text }
    var size: CGSize {
        get { CGSize(width: lines.width, height: height) }
        set {
            let wraps = lines.width != newValue.width
            (lines.width, height) = (newValue.width, newValue.height)
            if wraps { onInvalidate?() }
        }
    }
    var linePadding: CGFloat {
        get { lines.padding }
        set { lines.padding = newValue }
    }
    var lineFragments: [(frame: CGRect, text: String)] {
        let text = text.string as NSString
        return lines.lines.map { ($0.used, text.substring(with: $0.range)) }
    }
    var usedRect: CGRect { lines.usedRect }
    var firstBaseline: CGPoint? { lines.firstBaseline }
    var lineCount: Int { lines.lines.count }
    var isComplete: Bool { true }
    var canMeasureInPlace: Bool { true }
    func invalidate() {
        lines.invalidate()
        onInvalidate?()
    }
    func complete() {}
    func covers(_ range: NSRange) -> Bool { range.length > 0 && NSMaxRange(range) <= text.length }
    func rect(of range: NSRange) -> CGRect { lines.segments(of: range).reduce(CGRect?.none) { $0?.union($1.bounds) ?? $1.bounds } ?? .zero }
    func lines(in range: NSRange) -> [PlatformTextFragment] { lines.segments(of: range).map { PlatformTextFragment(range: $0.range, rect: $0.bounds) } }
    func highlights(of range: NSRange) -> [CGRect] { lines.boxes(of: range) }
    func range(in rect: CGRect) -> NSRange { lines.range(in: rect) }
    func index(at point: CGPoint) -> Int { lines.index(at: point) }
    func setInk(_ color: PlatformColor?, in range: NSRange) { lines.setInk(color?.cgColor, in: range) }
    func draw(_ range: NSRange, at origin: CGPoint) { lines.draw(range, at: origin) }

    func lineBounds(of range: NSRange) -> CGRect {
        lines.lines.filter { NSIntersectionRange($0.range, range).length > 0 }.reduce(CGRect?.none) { $0?.union($1.used) ?? $1.used } ?? .zero
    }
}

final class PortableTextEditor: HostedTextEditor, PlatformTextEditor {
    private let editor: LoomTypesetEditor
    private let textLayout: PortableTextLayout
    private var activation: PlatformObservation?
    private var clicks = 0

    init(size: CGSize, attributes: [NSAttributedString.Key: Any], rules: PlatformTextLineRules) {
        editor = LoomTypesetEditor(attributes: [NSAttributedString.Key.foregroundColor: PlatformColor.black.ink].merging(attributes) { $1 })
        textLayout = PortableTextLayout(editor.editedText, size: size, rules: rules)
        super.init(editor, contents: textLayout.text, view: LoomView(document: Document(nodes: [Node(kind: .spacer)]), trust: .app))
        editor.attach(to: view)
        installHooks()
    }

    private func installHooks() {
        editor.pressHandler = { [weak self] event, native in
            guard let host = self?.host else { return native() }
            host.handleEditorPress(PortableEvent(event), native: native)
        }
        editor.keyHandler = { [weak self] event in
            if event.keyCode == LoomKeyNames.code(of: "tab"), event.eventModifiers.isDisjoint(with: [.control, .option, .command]),
               self?.tabFromField(forward: !event.eventModifiers.contains(.shift)) == true { return true }
            return self?.host?.handleEditorKey(PortableEvent(event)) { self?.editor.insert("\n", replacing: NSRange(location: NSNotFound, length: 0)) } ?? false
        }
        editor.commandHandler = { [weak self] name, native in
            guard let self, let host else { return false }
            guard name == "paste:" || name == "pasteAsPlainText:" else { return routeCommand(name, native: native) }
            guard editor.isEditable else { return true }
            if name == "paste:", (view.window as? HandlerWindow)?.pastehandler?() == true { return true }
            host.pasteSelection {
                let board = Platform.current.pasteboard
                if host.readEditorSelection(from: board) != true, let text = board.string(forType: .string) { self.editor.paste(text) }
            }
            return true
        }
        view.onHostSecondaryPointer = { [weak self] event, point in self?.showMenu(event, at: point) ?? false }
        textLayout.onInvalidate = { [weak self] in self?.host?.editorLayoutInvalidated() }
        view.copyAttributedText = { [weak self] _ in
            guard let host = self?.host else { return false }
            var isCopied = true
            host.copySelection { isCopied = false }
            return isCopied
        }
        activation = NotificationCenter.default.observe([LoomPortableInput.didActivate]) { [weak self] in
            if let self, view.window?.focusTarget === view { readCaretSpeed() }
        }
        editor.onProcessEditing = { [weak self] in
            self?.host?.editorDidProcessEditing($0)
            self?.host?.editorLayoutInvalidated()
        }
    }

    private func tabFromField(forward: Bool) -> Bool {
        var parent = view.superview
        while let host = parent {
            parent = host.superview
            guard let document = host as? LoomView else { continue }
            guard let next = document.nextFocus(forward: forward, from: { field in
                guard field.kind == .textField, let mounted = document.nativeView(for: field) else { return false }
                return view.isDescendant(of: mounted)
            }) else { continue }
            guard let controls = document.surface.controls else { return document.focusField(id: next.style.id) }
            if next.kind != .textField && !next.kind.isFieldInput { view.window?.makeFirstResponder(document) }
            controls.focus(on: next)
            return true
        }
        return false
    }

    override func textDidChange() { host?.editorLayoutCompleted() }

    private func showMenu(_ event: LoomInputEvent, at point: CGPoint) -> Bool {
        guard event.eventKind == .secondaryDown, let host else { return false }
        view.window?.makeFirstResponder(view)
        let caret = editor.index(at: point), hasMarkedText = editor.markedRange.location != NSNotFound, isOnLastEmptyLine = caret == textStorage.length && editor.editedText.endsWithEmptyLine
        if !hasMarkedText, isOnLastEmptyLine || !NSLocationInRange(characterIndex(at: point), editor.selection) { editor.select(NSRange(location: caret, length: 0)) }
        let isEditable = editor.isEditable, selects = editor.selection.length > 0
        var commands: [PlatformTextCommand] = []
        func add(_ kind: PlatformTextCommand.Kind, _ name: String) {
            commands.append(PlatformTextCommand(kind) { [weak self] in _ = self?.editor.performCommand(name) })
        }
        if isEditable && selects { add(.cut, "cut:") }
        if selects { add(.copy, "copy:") }
        let board = Platform.current.pasteboard
        if isEditable, board.hasString || board.hasRichText || host.canPasteAttachment(from: board) { add(.paste, "paste:") }
        if !editor.string.isEmpty { add(.selectAll, "selectAll:") }
        if isEditable, LoomTypesetEditor.speller != nil {
            add(.checkSpelling(isOn: editor.isContinuousSpellCheckingEnabled), "toggleContinuousSpellChecking:")
            if editor.onTextCheckingSettingsChange != nil {
                add(.correctSpelling(isOn: editor.isAutomaticSpellingCorrectionEnabled), "toggleAutomaticSpellingCorrection:")
            }
        }
        var isShown = false
        clicks += 1
        editor.misspelling(at: point) { [weak self, clicks] word in
            guard let self, clicks == self.clicks else { return }
            isShown = self.host?.showEditorMenu(corrections(of: word) + commands, event: PortableEvent(event)) ?? false
        }
        return isShown
    }

    private func corrections(of word: LoomMisspelling?) -> [PlatformTextCommand] {
        guard let word, editor.isEditable, let speller = LoomTypesetEditor.speller else { return [] }
        return word.guesses.map { guess in PlatformTextCommand(.correction(guess)) { [weak self] in self?.editor.correct(word, with: guess) } }
            + [PlatformTextCommand(.ignoreSpelling) { speller.ignore(word.word) }, PlatformTextCommand(.learnSpelling) { speller.learn(word.word) }]
    }

    var surface: PlatformHost { view }
    var layout: PlatformTextLayout { textLayout }
    var isSettled: Bool { true }
    func performSelectionCommand(_ command: PlatformSelectionCommand) { _ = editor.performCommand(command.rawValue) }
    func redraw(afterEdit: Bool) { if !afterEdit { textLayout.invalidate() } }

    var isApplyingHistory: Bool { editor.isApplyingHistory }
    func clearHistory() { editor.clearHistory() }

    var showsFocusRing = false
    var appearance: PlatformAppearance?
    var isDark: Bool { appearance.map { $0 == .dark } ?? view.theme.isDark }
    var backgroundColor = PlatformColor.clear
    var caretColor = PlatformColor.accent { didSet { if caretColor != oldValue { editor.caretColor = caretColor.cgColor } } }
    var selectionColor = PlatformColor.clear { didSet { if selectionColor != oldValue { editor.selectionColor = selectionColor.cgColor } } }
}

final class PortableTextStyles: PlatformTextStyles {
    private final class Shadow: LoomAttributeValue {
        let value: PlatformTextShadow
        init(_ value: PlatformTextShadow) { self.value = value }
        override func isEqual(_ object: Any?) -> Bool { (object as? Shadow)?.value == value }
        override var hash: Int { value.hashValue }
    }

    func native(_ image: PlatformImage) -> AnyObject? { image.cgImage }
    func ink(_ color: PlatformColor) -> AnyObject { color.cgColor }
    func color(of ink: Any?) -> PlatformColor? { LoomColor.attribute(ink).map { PlatformColor($0) } }
    func shadow(_ shadow: PlatformTextShadow) -> AnyObject { Shadow(shadow) }

    func paragraph(_ style: PlatformParagraph) -> AnyObject {
        var paragraph = LoomEditorParagraph()
        paragraph.alignment = switch style.alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        case .justified: .justified
        case .natural: .natural
        }
        (paragraph.firstIndent, paragraph.indent, paragraph.lineHeightMultiple) = (style.firstIndent, style.indent, style.lineHeightMultiple)
        (paragraph.spacingBefore, paragraph.spacingAfter) = (style.spacingBefore, style.spacingAfter)
        return paragraph.attribute
    }

    #if os(macOS)
    private let native = Platform.current.textStyles
    func font(_ font: AnyObject, bold: Bool?, italic: Bool?, weight: CGFloat?) -> AnyObject { native.font(font, bold: bold, italic: italic, weight: weight) }
    func isColorGlyphFont(_ font: AnyObject) -> Bool { native.isColorGlyphFont(font) }
    func metrics(of line: NSAttributedString) -> TextLineMetrics { native.metrics(of: line) }
    #else
    func font(_ font: AnyObject, bold: Bool?, italic: Bool?, weight: CGFloat?) -> AnyObject {
        guard let font = font as? LoomFont else { return font }
        var face = font.face
        if let bold { face.weight = bold ? .bold : .regular }
        if let italic { face.isItalic = italic }
        return LoomFont(face: face, size: font.pointSize)
    }

    func isColorGlyphFont(_ font: AnyObject) -> Bool { (font as? LoomFont)?.hasColorGlyphs == true }

    func metrics(of line: NSAttributedString) -> TextLineMetrics {
        let font = line.length > 0 ? LoomFont.attribute(line.attribute(.font, at: 0, effectiveRange: nil)) : nil, metrics = LoomCoreTextBackend.line(line.string, font: font).metrics
        return TextLineMetrics(width: metrics.width, ascent: metrics.ascent, descent: metrics.descent, leading: metrics.leading)
    }
    #endif

    func spacer(width: CGFloat, ascent: CGFloat, descent: CGFloat) -> AnyObject? { nil }
    func attachment(_ content: PlatformTextAttachment) -> AnyObject {
        let picture = content.attachmentImage.map { $0 as! LoomPixelImage }
        return LoomTextInlineAttachment(payload: content, picture: picture) { attributes in
            let bounds = content.attachmentBounds(for: attributes)
            guard picture == nil else { return bounds }
            let below = (-bounds.minY).rounded()
            return CGRect(x: bounds.minX, y: -below, width: bounds.width, height: bounds.maxY.rounded() + below)
        }
    }
    func attachment(in value: Any?) -> PlatformTextAttachment? { (value as? LoomTextInlineAttachment)?.payload as? PlatformTextAttachment }
}

extension LoomFormattedText: @retroactive PlatformTextFlow {
    public func didReplaceText() {}

    public func segments(in range: NSRange) -> [CGRect] {
        range.location >= 0 && range.length >= 0 && range.location <= text.length && range.length <= text.length - range.location ? segments(of: range) : []
    }

    public func paint(at origin: CGPoint) -> Any {
        var marks: [LoomContextPaint] = []
        text.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: text.length), options: []) { value, range, _ in
            guard let color = LoomColor.attribute(value) else { return }
            marks += segments(in: range).map { .fill(.rect($0.offsetBy(dx: origin.x, dy: origin.y)), .coreGraphics(color)) }
        }
        return LoomContextPaint.group(marks + [paint(at: origin) as LoomContextPaint])
    }

    public func visitLines(_ visit: (PlatformTextFlowLine) -> Bool) {
        visitLines { (line: Line) in
            visit(PlatformTextFlowLine(paragraphStart: line.paragraph, range: NSRange(location: line.range.location - line.paragraph, length: line.range.length),
                                       origin: .zero, bounds: line.frame, baseline: line.baseline) { [self] point in
                index(at: CGPoint(x: line.frame.minX + point.x, y: line.frame.minY + point.y)) - line.paragraph
            })
        }
    }
}
