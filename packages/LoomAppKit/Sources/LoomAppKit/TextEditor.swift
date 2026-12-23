import AppKit
import LoomUI
import PlatformMac

@objc(TGPlatformTextEditors)
final class MacTextEditors: NSObject, PlatformTextEditors {
    func makeEditor(size: CGSize, attributes: [NSAttributedString.Key: Any], rules: PlatformTextLineRules) -> PlatformTextEditor {
        let defaults: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.textColor, .paragraphStyle: NSParagraphStyle.default]
        return MacTextEditor(RuledTextContainer(size: size, rules: rules), attributes: defaults.merging(attributes) { $1 })
    }

    func makeLayout(size: CGSize, rules: PlatformTextLineRules) -> PlatformTextLayout {
        let storage = NSTextStorage(), manager = NSLayoutManager(), container = RuledTextContainer(size: size, rules: rules)
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        return MacTextLayout(storage: storage, manager: manager, container: container)
    }

    func makeFlow(_ text: NSAttributedString, width: CGFloat) -> PlatformTextFlow? {
        guard #available(macOS 12, *) else { return nil }
        return MacTextFlow(text, width: width)
    }

    func makeScroller() -> PlatformTextScroller { MacTextScroller() }
}

final class RuledTextContainer: NSTextContainer {
    fileprivate weak var rules: PlatformTextLineRules?

    override var isSimpleRectangularTextContainer: Bool { false }

    init(size: CGSize, rules: PlatformTextLineRules) {
        self.rules = rules
        super.init(size: size)
        widthTracksTextView = false
        heightTracksTextView = false
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func lineFragmentRect(forProposedRect proposedRect: CGRect, at characterIndex: Int, writingDirection baseWritingDirection: NSWritingDirection, remaining remainingRect: UnsafeMutablePointer<CGRect>?) -> CGRect {
        var result = super.lineFragmentRect(forProposedRect: proposedRect, at: characterIndex, writingDirection: baseWritingDirection, remaining: remainingRect)
        if let text = layoutManager?.textStorage { rules?.adjustLine(&result, at: characterIndex, in: text) }
        return result
    }
}

public final class MacTextLayout: NSObject, PlatformTextLayout, NSLayoutManagerDelegate {
    public let storage: NSTextStorage, manager: NSLayoutManager, container: NSTextContainer
    fileprivate weak var editor: MacTextEditor?

    init(storage: NSTextStorage, manager: NSLayoutManager, container: NSTextContainer) {
        (self.storage, self.manager, self.container) = (storage, manager, container)
        super.init()
        manager.delegate = self
    }

    public var text: NSMutableAttributedString { storage }
    public var size: CGSize {
        get { container.size }
        set { container.size = newValue }
    }
    public var lineLimit: Int {
        get { container.maximumNumberOfLines }
        set { container.maximumNumberOfLines = newValue }
    }
    public var truncatesTail: Bool {
        get { container.lineBreakMode == .byTruncatingTail }
        set { container.lineBreakMode = newValue ? .byTruncatingTail : .byWordWrapping }
    }
    public var linePadding: CGFloat { container.lineFragmentPadding }
    public var usedRect: CGRect { manager.usedRect(for: container) }
    public var firstBaseline: CGPoint? {
        guard manager.numberOfGlyphs > 0 else { return nil }
        let line = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil), glyph = manager.location(forGlyphAt: 0)
        return CGPoint(x: line.minX + glyph.x, y: line.minY + glyph.y)
    }
    public var lineCount: Int {
        var count = 0
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, _, _, _, _ in count += 1 }
        return count
    }
    public var isComplete: Bool { manager.firstUnlaidCharacterIndex() == storage.length }
    public var endsWithEmptyLine: Bool { manager.extraLineFragmentTextContainer != nil }
    public func invalidate() { manager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil) }
    public func complete() { manager.ensureLayout(for: container) }

    private func glyphs(_ range: NSRange) -> NSRange { manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil) }

    public func covers(_ range: NSRange) -> Bool {
        let glyphs = glyphs(range)
        return glyphs.length > 0 && manager.isValidGlyphIndex(glyphs.location) && manager.isValidGlyphIndex(NSMaxRange(glyphs) - 1)
    }

    public func rect(of range: NSRange) -> CGRect { manager.boundingRect(forGlyphRange: glyphs(range), in: container) }

    public func lines(in range: NSRange) -> [PlatformTextFragment] {
        lineParts(range).map { PlatformTextFragment(range: manager.characterRange(forGlyphRange: $0, actualGlyphRange: nil), rect: manager.boundingRect(forGlyphRange: $0, in: container)) }
    }

    private func lineParts(_ range: NSRange) -> [NSRange] {
        let glyphs = glyphs(range)
        var parts: [NSRange] = []
        manager.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, line, _ in
            let part = NSIntersectionRange(glyphs, line)
            if part.length > 0 { parts.append(part) }
        }
        return parts
    }

    public func lineBounds(of range: NSRange) -> CGRect {
        var bounds = CGRect()
        manager.enumerateLineFragments(forGlyphRange: glyphs(range)) { _, used, _, _, _ in bounds = bounds.isEmpty ? used : bounds.union(used) }
        return bounds
    }

    public func highlights(of range: NSRange) -> [CGRect] {
        var rects: [CGRect] = []
        for part in lineParts(range) {
            manager.enumerateEnclosingRects(forGlyphRange: part, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in rects.append(rect) }
        }
        return rects
    }

    public func range(in rect: CGRect) -> NSRange {
        manager.characterRange(forGlyphRange: manager.glyphRange(forBoundingRect: rect, in: container), actualGlyphRange: nil)
    }

    public func index(at point: CGPoint) -> Int {
        manager.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
    }

    public func setInk(_ color: PlatformColor?, in range: NSRange) {
        guard let color else { return manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range) }
        manager.addTemporaryAttribute(.foregroundColor, value: color.nsColor, forCharacterRange: range)
    }

    public func draw(_ range: NSRange, at origin: CGPoint) { manager.drawGlyphs(forGlyphRange: glyphs(range), at: origin) }

    private func spacing(at index: Int, before: Bool, _ manager: NSLayoutManager) -> CGFloat {
        manager.textStorage.flatMap { (container as? RuledTextContainer)?.rules?.spacing(at: index, before: before, in: $0) } ?? 0
    }

    public func layoutManager(_ manager: NSLayoutManager, paragraphSpacingBeforeGlyphAt glyph: Int, withProposedLineFragmentRect _: NSRect) -> CGFloat {
        spacing(at: manager.characterIndexForGlyph(at: glyph), before: true, manager)
    }

    public func layoutManager(_ manager: NSLayoutManager, paragraphSpacingAfterGlyphAt glyph: Int, withProposedLineFragmentRect _: NSRect) -> CGFloat {
        spacing(at: max(0, manager.characterIndexForGlyph(at: glyph) - 1), before: false, manager)
    }

    public func layoutManagerDidInvalidateLayout(_: NSLayoutManager) { editor?.host?.editorLayoutInvalidated() }

    public func layoutManager(_: NSLayoutManager, didCompleteLayoutFor _: NSTextContainer?, atEnd finished: Bool) {
        if finished { editor?.host?.editorLayoutCompleted() }
    }
}

public final class MacTextEditor: NSObject, PlatformTextEditor {
    public let editor: LoomTextKitEditor
    public let view: LoomView
    public let textLayout: MacTextLayout
    public weak var host: PlatformTextEditorHost?

    private var passesCommandsThrough = false
    private var hasBegunEditing = false

    public init(_ container: NSTextContainer, attributes: [NSAttributedString.Key: Any]) {
        editor = LoomTextKitEditor(attributes: attributes, textContainer: container)
        textLayout = MacTextLayout(storage: editor.textStorage, manager: editor.layoutManager, container: container)
        view = LoomView(document: Document(nodes: [Node(kind: .spacer)]), trust: .app, usesContextInk: true)
        (caretColor, selectionColor) = (PlatformColor(editor.caretColor), PlatformColor(editor.selectionColor))
        super.init()
        textLayout.editor = self
        view.backgroundToken = "clear"
        view.wantsLayer = true
        editor.caretBlinkInterval = Self.systemCaretBlinkInterval()
        editor.textContainerTracksViewWidth = false
        editor.acceptsTextServices = false
        editor.usesCalibratedTextDrawing = true
        editor.alignsParagraphsByWritingDirection = true
        editor.attach(to: view)
        editor.undoManager?.levelsOfUndo = 50
        for (key, path) in Self.checkingOptions { editor[keyPath: path] = UserDefaults.standard.bool(forKey: key + "TGGrowingTextView") }
        installHooks()
    }

    private static func systemCaretBlinkInterval() -> TimeInterval {
        let milliseconds = UserDefaults.standard.double(forKey: "NSTextInsertionPointBlinkPeriodOn")
        return milliseconds > 0 ? milliseconds / 1000 : 0.5
    }

    private static let checkingOptions: [(String, ReferenceWritableKeyPath<LoomTextKitEditor, Bool>)] = [
        ("ContinuousSpellCheckingEnabled", \.isContinuousSpellCheckingEnabled),
        ("GrammarCheckingEnabled", \.isGrammarCheckingEnabled),
        ("AutomaticSpellingCorrectionEnabled", \.isAutomaticSpellingCorrectionEnabled),
        ("AutomaticQuoteSubstitutionEnabled", \.isAutomaticQuoteSubstitutionEnabled),
        ("AutomaticDashSubstitutionEnabled", \.isAutomaticDashSubstitutionEnabled),
        ("AutomaticLinkDetectionEnabled", \.isAutomaticLinkDetectionEnabled),
        ("AutomaticDataDetectionEnabled", \.isAutomaticDataDetectionEnabled)
    ]

    private func installHooks() {
        editor.shouldChangeText = { [weak self] in self?.host?.allowsEditorChange(in: $0, replacement: $1.string) ?? true }
        editor.selectionFilter = { [weak self] in self?.host?.filterEditorSelection($0, from: $1) ?? $0 }
        editor.insertionHandler = { [weak self] value, native in
            guard let host = self?.host else { return native() }
            host.insertFromInputContext(value, native: native)
        }
        editor.allowsInputChanges = { [weak self] in self?.host?.allowsInputContextChanges ?? true }
        editor.pressHandler = { [weak self] event, _, native in
            guard let host = self?.host else { return native() }
            var handled = false
            host.handleEditorPress(event) { handled = native() }
            return handled
        }
        editor.keyHandler = { [weak self] event in
            self?.host?.handleEditorKey(event) { self?.performNative(#selector(NSResponder.insertNewline(_:)), sender: nil) } ?? false
        }
        editor.commandHandler = { [weak self] in self?.handleCommand($0, sender: $1) ?? false }
        editor.pasteboardHandler = { [weak self] in self?.host?.readEditorSelection(from: $0.platformPasteboard) ?? false }
        editor.commandValidator = { [weak self] action in
            guard action == #selector(NSText.paste(_:)), let self, host?.acceptsPastedImages == true,
                  editor.isEditable, editor.pasteboard.platformPasteboard.canReadImage else { return nil }
            return true
        }
        editor.firstMouseHandler = { [weak self] event, _ in self?.host?.editorAcceptsFirstMouse(event) ?? false }
        editor.menuConfigurator = { [weak self] in self?.configure($0) }
        editor.onFocusChange = { [weak self] focused in
            guard let self else { return }
            host?.editorWillChangeResponder()
            if !focused, hasBegunEditing {
                hasBegunEditing = false
                host?.editorDidFinishEditing()
            }
        }
        editor.onProcessEditing = { [weak self] mask, range, _ in
            if mask.contains(.editedCharacters) || mask.contains(.editedAttributes) { self?.host?.editorDidProcessEditing(range) }
        }
        editor.onTextChange = { [weak self] in
            guard let self else { return }
            if !hasBegunEditing, view.window?.firstResponder === view {
                hasBegunEditing = true
                host?.editorDidBeginEditing()
            }
            host?.editorTextChanged()
            NotificationCenter.default.post(name: Platform.textDidChange, object: self)
        }
        editor.onSelectionChange = { [weak self] in
            guard let self else { return }
            host?.editorSelectionChanged()
            NotificationCenter.default.post(name: Platform.textSelectionDidChange, object: self)
        }
        editor.onHistoryApplied = { [weak self] in self?.host?.editorHistoryApplied() }
        editor.onTextCheckingSettingsChange = { [weak self] in
            guard let self else { return }
            for (key, path) in Self.checkingOptions { UserDefaults.standard.set(editor[keyPath: path], forKey: key + "TGGrowingTextView") }
        }
    }

    private func handleCommand(_ action: Selector, sender: Any?) -> Bool {
        guard !passesCommandsThrough, let host else { return false }
        let native = { self.performNative(action, sender: sender) }
        switch action {
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)): host.moveEditorCaret(native: native)
        case #selector(NSText.copy(_:)): host.copySelection(native: native)
        case #selector(NSText.cut(_:)): host.cutSelection(native: native)
        case #selector(NSText.paste(_:)): host.pasteSelection(native: native)
        default: return false
        }
        return true
    }

    private func performNative(_ action: Selector, sender: Any?) {
        let previous = passesCommandsThrough
        passesCommandsThrough = true
        _ = editor.performCommand(action, sender: sender)
        passesCommandsThrough = previous
    }

    private func configure(_ menu: NSMenu) -> NSMenu? {
        let native = menu.items
        guard let plan = host?.editorMenu(native.map(PlatformTextMenuItem.init)) else { return nil }
        for insertion in plan.insertions where native.indices.contains(insertion.index) {
            for (offset, item) in insertion.items.enumerated() { native[insertion.index].submenu?.insertItem(menuItem(item), at: offset) }
        }
        if let formats = plan.formats { [.separator, formats].map(menuItem).forEach(menu.addItem) }
        for index in plan.removed where native.indices.contains(index) { menu.removeItem(native[index]) }
        if let (item, replaced) = plan.translate {
            let translate = menuItem(item)
            if let replaced, native.indices.contains(replaced) {
                translate.image = translate.image ?? native[replaced].image
                menu.removeItem(native[replaced])
            }
            menu.addItem(.separator())
            menu.addItem(translate)
        }
        [.separator, plan.settings].map(menuItem).forEach(menu.addItem)
        return menu
    }

    private func menuItem(_ value: PlatformTextMenuItem) -> NSMenuItem {
        if value.isSeparator { return .separator() }
        let item = NSMenuItem(title: value.title, action: value.action == nil ? nil : #selector(perform(menuItem:)), keyEquivalent: "")
        (item.target, item.representedObject) = (value.action == nil ? nil : self, value.action)
        if let command = value.command { item.apply(shortcutFor: command) }
        if let isChecked = value.isChecked { item.state = isChecked ? .on : .off }
        item.image = (value.icon as? LoomImage)?.nsImage
        if #available(macOS 26.0, *), let symbol = value.symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        if !value.children.isEmpty {
            item.submenu = NSMenu()
            value.children.map(menuItem).forEach { item.submenu?.addItem($0) }
        }
        return item
    }

    @objc private func perform(menuItem: NSMenuItem) { (menuItem.representedObject as? String).map { host?.performEditorAction($0) } }

    public func registerUndo(named name: String?, _ action: @escaping () -> Void) {
        guard let history = editor.undoManager else { return }
        let grouped = !isApplyingHistory
        if grouped {
            editor.breakUndoCoalescing()
            history.beginUndoGrouping()
        }
        history.registerUndo(withTarget: self) { _ in action() }
        if let name, !history.isUndoing { history.setActionName(name) }
        if grouped { history.endUndoGrouping() }
    }

    public func clearHistory() { editor.undoManager?.removeAllActions() }
    public var isApplyingHistory: Bool { editor.undoManager.map { $0.isUndoing || $0.isRedoing } ?? false }
    public var allowsHistoryChanges: (() -> Bool)? {
        get { editor.allowsHistoryChanges }
        set { editor.allowsHistoryChanges = newValue }
    }

    public var surface: PlatformHost { view }
    public var layout: PlatformTextLayout { textLayout }
    public var isSettled: Bool { editor.textStorage.delegate === editor && editor.layoutManager.delegate === textLayout && editor.textStorage.editedMask.isEmpty }
    public var string: String { editor.string }
    public func attributedString() -> NSAttributedString { editor.textStorage }
    public func selectedRange() -> NSRange { editor.selection }
    public func setSelectedRange(_ range: NSRange) { editor.select(range) }
    public var typingAttributes: [NSAttributedString.Key: Any] {
        get { editor.typingAttributes }
        set { editor.typingAttributes = newValue }
    }
    public var defaultAttributes: [NSAttributedString.Key: Any] {
        get { editor.defaultAttributes }
        set { editor.defaultAttributes = newValue }
    }
    public func markedRange() -> NSRange { editor.markedRange }
    public func setMarkedText(_ text: String, selectedRange: NSRange, replacementRange: NSRange) { editor.mark(text, selecting: selectedRange, replacing: replacementRange) }
    public func unmarkText() { editor.unmark() }
    public func insertText(_ text: String, replacementRange: NSRange) { editor.insert(text, replacing: replacementRange) }
    public func replaceText(in range: NSRange, with text: NSAttributedString) { editor.replace(range, with: text) }
    public func copySelection() { _ = editor.performCommand(#selector(NSText.copy(_:)), sender: nil) }
    public func deleteSelection() { _ = editor.performCommand(#selector(NSText.delete(_:)), sender: nil) }
    public func scrollRangeToVisible(_ range: NSRange) { editor.rect(for: range).map { _ = view.scrollToVisible($0.rect) } }
    public func caretRect(at index: Int) -> CGRect { editor.caretRect(at: index) }
    public func redraw() { view.needsDisplay = true }
    public func setAccessibilityLabel(_ label: String?) { editor.setAccessibilityLabel(label) }

    public var textInset: CGSize {
        get { editor.textInset }
        set { editor.textInset = newValue }
    }
    public var isRightToLeft: Bool {
        get { editor.interfaceRightToLeft }
        set { editor.interfaceRightToLeft = newValue }
    }
    public var caretColor: PlatformColor { didSet { if editor.caretColor != caretColor.nsColor { editor.caretColor = caretColor.nsColor } } }
    public var selectionColor: PlatformColor { didSet { if editor.selectionColor != selectionColor.nsColor { editor.selectionColor = selectionColor.nsColor } } }
    public var backgroundColor = PlatformColor(NSColor.clear) { didSet { if editor.backgroundColor != backgroundColor.nsColor { editor.backgroundColor = backgroundColor.nsColor } } }
    private var allowsSelection = true
    public override var isSelectable: Bool {
        get { allowsSelection }
        set { allowsSelection = newValue }
    }
    public var isEditable: Bool {
        get { editor.isEditable }
        set { editor.isEditable = newValue }
    }
    public var showsFocusRing: Bool {
        get { view.focusRingType != .none }
        set { view.focusRingType = newValue ? .default : .none }
    }
    public var appearance: PlatformAppearance? { didSet { view.appearance = appearance?.nsAppearance } }
    public var isDark: Bool {
        guard #available(macOS 10.14, *) else { return view.effectiveAppearance.name == .vibrantDark }
        return view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    public var alignment: PlatformTextAlignment = .natural {
        didSet {
            let style = (editor.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            style.alignment = alignment.native
            editor.typingAttributes[.paragraphStyle] = style
            editor.defaultAttributes[.paragraphStyle] = style
            let storage = editor.textStorage
            if storage.length > 0 { storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: storage.length)) }
        }
    }

    public func hideCaret() -> (() -> Void)? {
        let width = editor.caretWidth
        guard width > 0 else { return nil }
        editor.caretWidth = 0
        return { [weak editor] in editor?.caretWidth = width }
    }
}

public final class EditImageCanvasTextEditor: NSTextView {
    public var onChange: ((String) -> Void)?
    public var onCommit: (() -> Void)?

    public convenience init() {
        self.init(frame: NSRect(x: 0, y: 0, width: 100, height: 40))
        drawsBackground = false
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isVerticallyResizable = false
        isHorizontallyResizable = false
        textContainerInset = .zero
        textContainer?.widthTracksTextView = false
        textContainer?.heightTracksTextView = false
        focusRingType = .none
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, let textStorage { undoManager?.removeAllActions(withTarget: textStorage) }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func keyDown(with event: NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76) && event.modifierFlags.contains(.command) {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }

    public override func didChangeText() {
        super.didChangeText()
        onChange?(string)
    }
}

private extension PlatformTextMenuItem {
    init(_ item: NSMenuItem) {
        self.init(title: item.title, action: item.action.map(NSStringFromSelector), children: (item.submenu?.items ?? []).map { Self(title: $0.title, action: $0.action.map(NSStringFromSelector)) })
    }
}
