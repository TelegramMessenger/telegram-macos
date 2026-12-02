import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import InputView
import TelegramContext
import TelegramTheme
import LoomCore
import LoomUI
import InputDataUI
import Localization
import TelegramUtils
import TelegramMedia

public enum LoomRichText {
    public static func records(_ attributes: [ChatTextInputAttribute]) -> Value {
        .list(attributes.sorted().compactMap(record))
    }

    public static func records(_ entities: [MessageTextEntity], associatedMedia: [MediaId: Media] = [:]) -> Value {
        records(chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities), associatedMedia: associatedMedia))
    }

    public static func attributes(_ value: Value?) -> [ChatTextInputAttribute] {
        guard case let .list(items)? = value else { return [] }
        return items.compactMap(attribute)
    }

    public static func state(_ text: String, _ entities: Value?) -> ChatTextInputState {
        let length = text.utf16.count
        let attributes = self.attributes(entities).filter { $0.range.lowerBound >= 0 && $0.range.upperBound <= length && !$0.range.isEmpty }
        return ChatTextInputState(inputText: text, selectionRange: length ..< length, attributes: attributes)
    }

    public static func messageEntities(_ text: String, _ entities: Value?) -> [MessageTextEntity] {
        state(text, entities).messageTextEntities()
    }

    private static func record(_ attribute: ChatTextInputAttribute) -> Value? {
        func make(_ type: String, _ range: Range<Int>, _ extra: [String: Value] = [:]) -> Value {
            var fields: [String: Value] = ["type": .string(type), "offset": .int(range.lowerBound), "length": .int(range.count)]
            for (key, value) in extra { fields[key] = value }
            return .record(fields)
        }
        switch attribute {
        case let .bold(r): return make("bold", r)
        case let .italic(r): return make("italic", r)
        case let .strikethrough(r): return make("strikethrough", r)
        case let .underline(r): return make("underline", r)
        case let .spoiler(r): return make("spoiler", r)
        case let .code(r): return make("code", r)
        case let .pre(r, language): return make("pre", r, language.map { ["language": .string($0)] } ?? [:])
        case let .uid(r, peer): return make("mention", r, ["peer": .string(String(peer))])
        case let .url(r, url): return make("url", r, ["url": .string(url)])
        case let .animated(r, text, fileId, _, _): return make("customEmoji", r, ["text": .string(text), "fileId": .string(String(fileId))])
        case let .quote(r, collapsed): return make("quote", r, collapsed ? ["collapsed": .bool(true)] : [:])
        case let .date(r, date): return make("date", r, ["date": .int(Int(date))])
        case .analyticsExcluded: return nil
        }
    }

    private static func attribute(_ value: Value) -> ChatTextInputAttribute? {
        guard case let .record(fields) = value, let type = fields["type"]?.asString, let offset = fields["offset"]?.asInt, let length = fields["length"]?.asInt, offset >= 0, length > 0 else { return nil }
        let r = offset ..< offset + length
        switch type {
        case "bold": return .bold(r)
        case "italic": return .italic(r)
        case "strikethrough": return .strikethrough(r)
        case "underline": return .underline(r)
        case "spoiler": return .spoiler(r)
        case "code", "monospace": return .code(r)
        case "pre": return .pre(r, fields["language"]?.asString)
        case "mention": return fields["peer"]?.asString.flatMap(Int64.init).map { .uid(r, $0) }
        case "url": return fields["url"]?.asString.map { .url(r, $0) }
        case "customEmoji":
            guard let fileId = fields["fileId"]?.asString.flatMap(Int64.init) else { return nil }
            return .animated(r, fields["text"]?.asString ?? "", fileId, nil, nil)
        case "quote": return .quote(r, fields["collapsed"]?.isTruthy ?? false)
        case "date": return fields["date"]?.asInt.flatMap(Int32.init(exactly:)).map { .date(r, $0) }
        default: return nil
        }
    }
}

private final class LoomRichInputContainer: NSView {
    weak var control: LoomRichInputControl?
    override var isFlipped: Bool { true }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        control?.layoutSubviews()
    }
}

public final class LoomRichInputControl: NSObject, LoomSecretInput {
    static let textInset: CGFloat = 5
    static let counterInset: CGFloat = 4
    static let emojiInset: CGFloat = 24
    static let reactionFontSize: CGFloat = 18
    static let reactionBleed: CGFloat = 14

    private let container = LoomRichInputContainer()
    private let textView = UITextView(frame: NSMakeRect(0, 0, 100, 20))
    private let counter = TextViewLabel(frame: NSMakeRect(0, 0, 16, 14))
    private let changed: (Value) -> Void
    private var applied: (text: String, entities: Value)?
    private var reported: (text: String, entities: Value)?
    private var limit = 0
    private var showsCounter = false
    private var selectsOnShake = true
    private var placeholder: String?
    private struct Palette: Equatable {
        var text: CGColor?
        var card: CGColor?
        var foreground: CGColor?
        var placeholder: CGColor?
        var surface: CGColor?
        var caret: CGColor?
        var link: CGColor?
        var emoji: CGColor?
    }

    private var paletteKey: Palette?
    private var applying = false
    private var fieldHeight: CGFloat = 16
    private var fitsPlaceholder = false
    private var emoji: ImageButton?
    private var fieldId = ""
    private var reactions = false
    private var level: Int?
    private var builtin: Set<Int64> = []
    private var fontSize: CGFloat?
    private var plainGrowing = false
    private var isSecret = false
    private var measurementWidth: MeasurementWidth?
    private var darkAppearance = false

    public var allowsContentMutation: (() -> Bool)? {
        get { textView.allowsContentMutation }
        set { textView.allowsContentMutation = newValue }
    }
    public var onInputStateChange: ((UITextView, Updated_ChatTextInputState) -> Void)?
    public var onResponderChange: ((UITextView) -> Void)?
    public var onSubmit: ((String) -> Void)?
    public var view: NSView { container }
    public var responder: NSResponder? { textView.inputView }

    public static func isRich(_ element: Element) -> Bool {
        if case .record = element.style.rich { return true }
        return false
    }

    public static func find(in view: NSView, id: String) -> LoomRichInputControl? {
        for subview in view.subviews {
            if let container = subview as? LoomRichInputContainer, let control = container.control, control.fieldId == id {
                return control
            }
            if let control = find(in: subview, id: id) {
                return control
            }
        }
        return nil
    }

    private static func isReactions(_ element: Element) -> Bool {
        if case let .record(fields) = element.style.rich { return fields["reactions"]?.isTruthy ?? false }
        return false
    }

    private enum MeasurementWidth: Equatable {
        case available
        case fixed(CGFloat)

        func resolve(availableWidth: CGFloat) -> CGFloat {
            switch self {
            case .available:
                return availableWidth
            case let .fixed(width):
                return width
            }
        }
    }

    private static func measurementWidth(_ options: LoomRecord) -> MeasurementWidth? {
        if options["measurementWidth"]?.asString == "available" { return .available }
        guard let width = options["measurementWidth"]?.asDouble, width.isFinite, width > 0 else { return nil }
        return .fixed(CGFloat(width))
    }

    public init(_ element: Element, changed: @escaping (Value) -> Void) {
        self.changed = changed
        super.init()
        container.control = self
        container.addSubview(textView)
        container.addSubview(counter)
        counter.alignment = .right
        counter.isHidden = true
        textView.scrollView.applyExternalScroll = { [weak self] event in
            guard let self, self.measurementWidth == nil else { return false }
            self.container.superview?.scrollWheel(with: event)
            return true
        }
        textView.placeholderFontSize = 13
        textView.placeholderMaxLines = 1
        textView.interactions.max_height = 500
        textView.interactions.min_height = 20
        textView.interactions.emojiPlayPolicy = .loop
        textView.interactions.filterEvent = { _ in true }
        textView.interactions.responderDidUpdate = { [weak self] in
            guard let self else { return }
            self.onResponderChange?(self.textView)
        }
        textView.interactions.processEnter = { [weak self] event in
            guard let self, self.textView.interactions.canMutateContent,
                  self.plainGrowing || InputTextViewHooks.shared.checkSendingAbility(event) else { return false }
            self.onSubmit?(self.textView.string())
            return true
        }
    }

    public static func measure(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        guard maxWidth.isFinite else { return nil }
        let style = element.style
        if case let .record(options) = style.rich {
            if options["plainGrowing"]?.isTruthy == true {
                return CGSize(width: maxWidth, height: 40)
            }
            if let measurementWidth = measurementWidth(options) {
                let width = measurementWidth.resolve(availableWidth: maxWidth)
                if style.text.isEmpty { return CGSize(width: maxWidth, height: 0) }
                let inputTheme = options["appearance"]?.asString == "dark" ? TelegramThemeHooks.shared.darkAppearance().inputTheme : theme.inputTheme
                let state = LoomRichText.state(style.text, options["entities"])
                let editor = UITextView(frame: .zero)
                editor.inputTheme = inputTheme
                editor.set(state)
                return CGSize(width: maxWidth, height: editor.height(for: width))
            }
        }
        if isReactions(element) {
            let text = NSAttributedString(string: style.text, attributes: [.font: NSFont.normal(reactionFontSize)])
            return CGSize(width: maxWidth, height: text.sizeFittingWidth(maxWidth + reactionBleed).height)
        }
        let text = NSAttributedString(string: style.text, attributes: [.font: NSFont.normal(.text)])
        var height = max(16, InputTextView.rawTextHeight(for: text, width: maxWidth))
        if style.placeholderLines != 1, !style.placeholder.isEmpty {
            let placeholder = NSAttributedString(string: style.placeholder, attributes: [.font: NSFont.normal(.text)])
            height = max(height, InputTextView.rawTextHeight(for: placeholder, width: maxWidth))
        }
        return CGSize(width: maxWidth, height: height)
    }

    public func frame(for rect: CGRect) -> CGRect {
        if plainGrowing || measurementWidth != nil { return rect }
        if fieldHeight != rect.height {
            fieldHeight = rect.height
            if let text = reported?.text { updateCounter(text: text) }
        }
        if reactions {
            return CGRect(x: rect.minX, y: rect.minY - Self.textInset, width: rect.width, height: max(textHeight(rect.width + Self.reactionBleed), rect.height + Self.textInset))
        }
        let height = textHeight(rect.width)
        return CGRect(x: rect.minX, y: rect.minY - Self.textInset, width: rect.width + Self.counterInset + (emoji == nil ? 0 : Self.emojiInset), height: max(height, rect.height + Self.textInset))
    }

    private func textHeight(_ width: CGFloat) -> CGFloat {
        var height = textView.height(for: width)
        if fitsPlaceholder, let placeholder, !placeholder.isEmpty, textView.string().isEmpty {
            height = max(height, InputTextView.rawTextHeight(for: NSAttributedString(string: placeholder, attributes: [.font: NSFont.normal(.text)]), width: width))
        }
        return min(max(height, textView.interactions.min_height), textView.interactions.max_height)
    }

    func layoutSubviews(transition: ContainedViewLayoutTransition = .immediate) {
        if plainGrowing {
            let (editorSize, height) = inputTextViewSize(textView, width: container.bounds.width)
            var size = editorSize
            if textView.string().isEmpty {
                size.height = textView.interactions.max_height
            }
            textView.textAnchorHeight = size.height > editorSize.height ? editorSize.height : nil
            transition.updateFrame(view: textView, frame: CGRect(origin: .zero, size: size))
            textView.updateLayout(size: size, textHeight: height, transition: transition)
            return
        }
        if let measurementWidth {
            let width = measurementWidth.resolve(availableWidth: container.bounds.width)
            let size = CGSize(width: width, height: container.bounds.height)
            textView.frame = container.bounds
            textView.updateLayout(size: size, textHeight: textView.height(for: width), transition: transition)
            return
        }
        let width = reactions ? container.bounds.width + Self.reactionBleed : max(0, container.bounds.width - Self.counterInset - (emoji == nil ? 0 : Self.emojiInset))
        let height = textHeight(width)
        let size = NSMakeSize(width, height)
        textView.frame = CGRect(origin: .zero, size: size)
        textView.updateLayout(size: size, textHeight: fitsPlaceholder ? height : textView.height(for: width), transition: .immediate)
        counter.setFrameOrigin(NSMakePoint(container.bounds.width - counter.frame.width, fieldHeight + Self.textInset - counter.frame.height))
        if let emoji {
            emoji.setFrameOrigin(NSMakePoint(container.bounds.width - emoji.frame.width, Self.textInset - 3))
        }
        updateDimming()
    }

    private func updateDimming() {
        guard reactions, textView.context != nil else { return }
        var count = 0
        for emoji in textView.emojis where !builtin.contains(emoji.fileId) {
            count += 1
            let opacity: Float = level.map { count > $0 ? 0.5 : 1 } ?? 1
            if emoji.layer?.opacity != opacity {
                emoji.layer?.opacity = opacity
            }
        }
    }

    private func updateEmoji(_ enabled: Bool, paletteChanged: Bool, tint: NSColor) {
        if enabled {
            let button: ImageButton
            if let emoji {
                button = emoji
                guard paletteChanged else { return }
            } else {
                button = ImageButton()
                button.autohighlight = false
                button.scaleOnClick = true
                button.setAccessibilityLabel(L.voiceOver.commonEmoji)
                button.set(handler: { [weak self] control in
                    self?.showEmojiPicker(control)
                }, for: .Click)
                container.addSubview(button)
                emoji = button
            }
            button.set(image: TelegramThemeHooks.shared.image(.iconCustomEmojiSmall).precomposed(tint), for: .Normal)
            button.sizeToFit()
        } else if let emoji {
            emoji.removeFromSuperview()
            self.emoji = nil
        }
    }

    private func showEmojiPicker(_ control: Control) {
        guard textView.interactions.canMutateContent, let context = textView.context else { return }
        guard let picker = AppActions.perform(.inputTextViewMakeEmojiPicker, context, { [weak self] string in
            self?.insert(string)
        }) ?? nil else { return }
        showPopover(for: control, with: picker)
    }

    public func insert(_ string: NSAttributedString, at location: Int? = nil) {
        guard textView.interactions.canMutateContent else { return }
        textView.makeFirstResponder()
        textView.insertText(string, range: location.map { $0 ..< $0 })
    }

    public func applyTransform(_ reason: InputViewTransformReason) {
        textView.inputApplyTransform(reason)
    }

    @discardableResult
    public func removeCustomEmoji(_ fileId: Int64) -> Bool {
        let text = textView.interactions.presentation.inputText
        var found: NSRange?
        text.enumerateAttribute(TextInputAttributes.customEmoji, in: NSMakeRange(0, text.length), using: { value, range, stop in
            if let value = value as? TextInputTextCustomEmojiAttribute, value.fileId == fileId {
                found = range
                stop.pointee = true
            }
        })
        guard let found else { return false }
        textView.makeFirstResponder()
        textView.insertText(NSAttributedString(), range: found.lowerBound ..< found.upperBound)
        return true
    }

    private static func reactionFilter(_ event: NSEvent) -> Bool {
        guard let chars = event.characters else { return false }
        return chars.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).isEmpty
    }

    private static func playPolicy(_ options: LoomRecord, reactions: Bool) -> LottiePlayPolicy {
        if reactions { return .onceEnd }
        return options["play"]?.asString == "still" ? .framesCount(1) : .loop
    }

    public func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        let style = element.style
        var options = LoomRecord()
        if case let .record(fields) = style.rich { options = fields }
        let plainGrowing = options["plainGrowing"]?.isTruthy ?? false
        let plainGrowingChanged = self.plainGrowing != plainGrowing
        let measurementWidth = plainGrowing ? nil : Self.measurementWidth(options)
        let measurementWidthChanged = self.measurementWidth != measurementWidth
        self.measurementWidth = measurementWidth
        let darkAppearance = options["appearance"]?.asString == "dark"
        let appearanceChanged = self.darkAppearance != darkAppearance
        if appearanceChanged {
            self.darkAppearance = darkAppearance
            textView.inputView.appearance = darkAppearance ? TelegramThemeHooks.shared.darkAppearance().appearance : nil
        }
        if plainGrowing {
            textView.allowsContentMutation = { [weak element] in element?.style.disabled == false }
        } else if plainGrowingChanged {
            textView.allowsContentMutation = nil
        }
        if plainGrowingChanged || measurementWidthChanged || measurementWidth != nil {
            self.plainGrowing = plainGrowing
            textView.interactions.min_height = plainGrowing ? 34 : (measurementWidth != nil ? style.minHeight ?? 20 : 20)
            textView.interactions.max_height = plainGrowing ? 40 : (measurementWidth != nil ? style.maxHeight ?? 500 : 500)
            textView.placeholderFontSize = plainGrowing || measurementWidth != nil ? nil : 13
            if !plainGrowing { textView.textAnchorHeight = nil }
        }
        limit = style.limit
        fieldId = style.id
        fitsPlaceholder = style.placeholderLines != 1
        let reactions = options["reactions"]?.isTruthy ?? false
        if self.reactions != reactions {
            self.reactions = reactions
            if #available(macOS 14.0, *) {
                container.clipsToBounds = reactions
            }
            textView.interactions.processPaste = reactions ? { [weak self] pasteboard in
                guard let self, let data = pasteboard.data(forType: .kInApp), let decoded = try? AdaptedPostboxDecoder().decode(ChatTextInputState.self, from: data) else { return false }
                self.textView.insertText(decoded.unique(isPremium: true).attributedString())
                return true
            } : { _ in false }
        }
        let fullTransforms = options["fullTransforms"]?.isTruthy ?? false
        textView.interactions.processAttriburedCopy = reactions || fullTransforms ? { attributedString in
            LinkHooks.shared.globalLinkExecutor().copyAttributedString(attributedString)
        } : { _ in false }
        level = options["level"]?.asInt
        builtin = Set((options["builtin"]?.asList ?? []).compactMap { Int64($0.text) })
        let policy = Self.playPolicy(options, reactions: reactions)
        if textView.interactions.emojiPlayPolicy != policy {
            textView.interactions.emojiPlayPolicy = policy
            textView.updatePlayPolicy(policy)
        }
        showsCounter = !plainGrowing && (options["counter"]?.isTruthy ?? false)
        selectsOnShake = options["selectOnShake"]?.isTruthy ?? true
        textView.interactions.canTransform = options["transforms"]?.isTruthy ?? true
        textView.interactions.filterEvent = reactions ? Self.reactionFilter : (options["digits"]?.isTruthy == true ? digitsOnlyFilterEvent : { _ in true })
        textView.interactions.inputIsEnabled = !style.disabled
        if container.alphaValue != style.opacity {
            container.alphaValue = style.opacity
        }
        textView.interactions.simpleTransform = !plainGrowing && !fullTransforms
        if case let .list(hosts)? = options["linkHosts"] {
            textView.interactions.allowedLinkHosts = hosts.compactMap { $0.asString }
        } else {
            textView.interactions.allowedLinkHosts = []
        }
        if textView.context == nil, let host = container.superview, let account = LoomScreenController.owner(of: host)?.account as? any AccountContextProtocol {
            textView.context = account
        }
        let palette = Palette(
            text: loomTheme.colorOrNil(.token("text")),
            card: loomTheme.colorOrNil(.token("card")),
            foreground: loomTheme.colorOrNil(style.foreground),
            placeholder: loomTheme.colorOrNil(.token("fieldPlaceholder")),
            surface: loomTheme.colorOrNil(.token("fieldSurface")),
            caret: loomTheme.colorOrNil(.token("fieldCaret")),
            link: loomTheme.colorOrNil(.token("fieldLink")),
            emoji: loomTheme.colorOrNil(options["emojiTint"].flatMap { ColorRef($0) })
        )
        let paletteChanged = paletteKey != palette
        let baseTheme = darkAppearance ? TelegramThemeHooks.shared.darkAppearance().inputTheme : theme.inputTheme
        let fontSize: CGFloat = plainGrowing || measurementWidth != nil ? baseTheme.fontSize : (reactions ? Self.reactionFontSize : .text)
        if paletteChanged || self.fontSize != fontSize || plainGrowingChanged || measurementWidthChanged || appearanceChanged || (plainGrowing && textView.inputTheme != baseTheme) {
            paletteKey = palette
            self.fontSize = fontSize
            applying = true
            if plainGrowing {
                textView.inputTheme = baseTheme
            } else {
                let inputTheme = baseTheme.withUpdatedFontSize(fontSize)
                textView.inputTheme = .init(
                    quote: inputTheme.quote,
                    indicatorColor: palette.caret.flatMap { NSColor(cgColor: $0) } ?? inputTheme.indicatorColor,
                    backgroundColor: palette.surface.flatMap { NSColor(cgColor: $0) } ?? inputTheme.backgroundColor,
                    selectingColor: inputTheme.selectingColor,
                    textColor: palette.foreground.flatMap { NSColor(cgColor: $0) } ?? inputTheme.textColor,
                    accentColor: palette.link.flatMap { NSColor(cgColor: $0) } ?? inputTheme.accentColor,
                    grayTextColor: palette.placeholder.flatMap { NSColor(cgColor: $0) } ?? inputTheme.grayTextColor,
                    fontSize: inputTheme.fontSize
                )
            }
            applying = false
            placeholder = nil
        }
        let placeholderMaxLines: Int32 = style.placeholderLines == 1 ? 1 : (style.placeholderLines <= 0 ? .max : Int32(clamping: style.placeholderLines))
        if textView.placeholderMaxLines != placeholderMaxLines {
            textView.placeholderMaxLines = placeholderMaxLines
            placeholder = nil
        }
        let emojiTint = palette.emoji.flatMap { NSColor(cgColor: $0) } ?? theme.colors.grayIcon
        updateEmoji(!plainGrowing && (options["emoji"]?.isTruthy ?? false), paletteChanged: paletteChanged, tint: emojiTint)
        if placeholder != style.placeholder {
            placeholder = style.placeholder
            textView.placeholder = style.placeholder
        }
        let entities = options["entities"] ?? .list([])
        isSecret = !style.secretField.isEmpty
        if !isSecret {
            let changedByScreen = applied?.text != style.text || applied?.entities != entities
            applied = (style.text, entities)
            if reported?.text != style.text || (changedByScreen && reported?.entities != entities) {
                applying = true
                textView.interactions.inputDidUpdate = { _ in }
                textView.set(LoomRichText.state(style.text, entities))
                reported = (style.text, entities)
                applying = false
            }
        }
        textView.interactions.inputDidUpdate = { [weak self] state in
            self?.didEdit(state)
        }
        updateCounter(text: isSecret ? textView.string() : style.text)
        container.needsLayout = true
        layoutSubviews()
    }

    private func didEdit(_ state: Updated_ChatTextInputState) {
        guard !applying, textView.interactions.canMutateContent else { return }
        onInputStateChange?(textView, state)
        let input = state.textInputState()
        let entities = LoomRichText.records(input.attributes)
        if reported?.text == input.inputText && reported?.entities == entities { return }
        reported = (input.inputText, entities)
        if plainGrowing {
            layoutSubviews(transition: .animated(duration: 0.2, curve: .easeOut))
        }
        changed(.record(["text": .string(input.inputText), "entities": entities]))
        if isSecret { updateCounter(text: input.inputText) }
    }

    private func updateCounter(text: String) {
        let length = text.utf16.count
        let singleLine = fieldHeight <= 16
        guard showsCounter, limit > 5, !singleLine else {
            counter.isHidden = true
            return
        }
        counter.isHidden = length < limit / 3 * 2 || length == limit
        let color: NSColor = length > limit ? theme.colors.redUI : theme.colors.grayText
        counter.attributedString = .initialize(string: "\(limit - length)", color: color, font: .normal(.small))
        counter.sizeToFit()
    }

    public var secretText: String { textView.string() }

    public func setSecretText(_ text: String) {
        applying = true
        textView.interactions.inputDidUpdate = { _ in }
        textView.set(LoomRichText.state(text, .list([])))
        reported = (text, .list([]))
        applying = false
        textView.interactions.inputDidUpdate = { [weak self] state in
            self?.didEdit(state)
        }
    }

    public func submitSecretText() {
        guard textView.interactions.canMutateContent else { return }
        onSubmit?(textView.string())
    }

    public func shake() {
        textView.shake()
        if selectsOnShake {
            textView.selectAll()
        }
    }
}
