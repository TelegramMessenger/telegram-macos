import Foundation
import PlatformServices; import PlatformLoom; import FoundationUtils; import Colors; import InAppSettings
import Postbox; import TelegramCore
import InputView
import TelegramContext
import TelegramTheme
import LoomCore
import LoomUI
import InputDataUI
import TelegramUtils
import LottiePlayer

public typealias LoomRichText = InputDataUI.LoomInputRichText

private final class LoomRichInputCounter {
    let view: LoomView
    private let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private let ink: CGSize
    private var label: LoomCoreTextBackend.Label?
    private(set) var size: CGSize = .zero
    private var origin: CGPoint = .zero

    init(document: Document) {
        let padding = document.state.first { $0.name == "counterInk" }?.initial.asList
        ink = CGSize(width: padding?.finiteDouble(at: 0) ?? 2, height: padding?.finiteDouble(at: 1) ?? 3)
        view = LoomView(document: document, trust: .app, rendersInitially: false, hostTextRegistry: registry)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughUnpainted = true
    }

    func update(_ text: LoomCoreTextBackend.Label) {
        guard label != text else { return }
        label = text
        let layout = text.layout(width: .greatestFiniteMagnitude, lineLimit: 1, alignment: .trailing)
        size = layout?.size ?? .zero
        let content: Value
        if let layout {
            let generation = registry.register("counter", layout.withPaletteIdentity(view.theme.identity))
            content = LoomHostText.spans(id: "counter", generation: generation, text: text.string)
        } else {
            registry.unregister("counter")
            content = .list([])
        }
        view.performPresentationUpdate {
            view.runtime.set("counterSpans", content)
            view.runtime.set("counterVisibleText", .string(text.string))
            view.frame = frame
            view.updateNow()
        }
    }

    func place(at origin: CGPoint) {
        guard origin != self.origin else { return }
        self.origin = origin
        view.setFrameOrigin(frame.origin)
    }

    private var frame: CGRect {
        CGRect(origin: origin, size: size).insetBy(dx: -ink.width, dy: -ink.height)
    }
}

public final class LoomRichInputControl: NSObject, LoomSecretInput, LoomHostProvider, LoomFocusProvider {
    private static let presentationDocument = try? LoomScreenSource.bundled(id: "input.rich.presentation", bundle: .module).bundledDocument()
    private static let presentationRuntime = presentationDocument.map { LoomRuntime(document: $0, trust: .app) }
    private static let presentationLock = NSLock()
    private static var lastField: (arguments: [Value], output: LoomRecord)?

    private static func presentation(_ handler: String, _ args: [Value], result: String) -> LoomRecord? {
        presentationLock.lock()
        defer { presentationLock.unlock() }
        if handler == "configure", let lastField, lastField.arguments == args { return lastField.output }
        guard let runtime = presentationRuntime, runtime.handle(handler, args),
              case let .record(fields)? = runtime.value(of: result) else { return nil }
        if handler == "configure" { lastField = (args, fields) }
        return fields
    }

    private static func field(_ style: ElementStyle, options: LoomRecord) -> LoomRecord? {
        let width = options["measurementWidth"]
        let measurement: Value = width?.asString == "available" ? .string("available") : width?.asFiniteDouble.map(Value.double) ?? .null
        let keys = ["plainGrowing", "reactions", "fullTransforms", "emoji", "appearance", "play", "digits",
                    "transforms", "selectOnShake", "counter"]
        let presentationOptions = LoomRecord(pairs: keys.compactMap { key in options[key].map { (key, $0) } })
        return presentation("configure", [
            .record(presentationOptions), measurement, style.minHeight.map { .double(Double($0)) } ?? .null,
            style.maxHeight.map { .double(Double($0)) } ?? .null, .int(style.placeholderLines)
        ], result: "field")
    }

    private let textView: InputEditingSession
    private lazy var loomSurface: LoomView = {
        let images = LoomClosureImageSource(prefix: "rich-input-emoji:") { [weak self] _ in self?.surfaceEmoji?.image }
        guard let surface = textView.makeLoomSurface(images: images, masksToBounds: false) else {
            preconditionFailure("Rich input Loom surface is missing")
        }
        surface.onFrameSizeChange = { [weak self] _, _ in self?.layoutSubviews() }
        surface.onWindowChange = { [weak self] _ in self?.attachContext() }
        surface.onEmit = { [weak self, weak surface] name, arguments in
            guard name == "rich-input-emoji", let surface else { return }
            self?.showEmojiPicker(in: surface, delay: arguments.first?.asFiniteDouble ?? 0)
        }
        return surface
    }()

    private var counter: LoomRichInputCounter?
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
        var selection: CGColor?
        var emoji: CGColor?
    }

    private var paletteKey: Palette?
    private var applying = false
    private var fieldHeight: CGFloat = 16
    private var fitsPlaceholder = false
    private var surfaceEmoji: (image: CGImage, size: CGSize)?
    private var surfaceEmojiRevision = 0
    private var fieldId = ""
    private var reactions = false
    private var level: Int?
    private var builtin: Set<Int64> = []
    private var fontSize: CGFloat?
    private var plainGrowing = false
    private var isSecret = false
    private var measurementWidth: MeasurementWidth?
    private var darkAppearance = false
    private var topInset: CGFloat = 5
    private var trailingInset: CGFloat = 4
    private var reactionBleed: CGFloat = 0
    private var lastGeometry: (arguments: [Value], output: LoomRecord)?

    public var allowsContentMutation: (() -> Bool)? {
        get { textView.allowsContentMutation }
        set { textView.allowsContentMutation = newValue }
    }
    public var onInputStateChange: ((InputEditingSession, Updated_ChatTextInputState) -> Void)?
    public var onResponderChange: ((InputEditingSession) -> Void)?
    public var onSubmit: ((String) -> Void)?
    public var nativeHost: LoomHost { loomSurface }
    public var focusTarget: LoomFocusTarget? { textView.responder }

    public static func isRich(_ element: Element) -> Bool {
        if case .record = element.style.rich { return true }
        return false
    }

    public static func find(in view: LoomHost, id: String) -> LoomRichInputControl? {
        for subview in view.childHosts {
            let editor = ChatInputTextView.owner(of: subview)?.delegate as? InputEditingSession
            if let control = editor?.richInputControl, control.fieldId == id {
                return control
            }
            if let control = find(in: subview, id: id) {
                return control
            }
        }
        return nil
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

    private static func measurementWidth(_ field: LoomRecord) -> MeasurementWidth? {
        if field["measurement"]?.asString == "available" { return .available }
        guard let width = field["measurement"]?.asDouble else { return nil }
        return .fixed(CGFloat(width))
    }

    public init(_ _: Element, changed: @escaping (Value) -> Void) {
        self.changed = changed
        textView = InputEditingSession(size: NSMakeSize(100, 20))
        super.init()
        textView.richInputControl = self
        textView.scrollView.applyExternalScroll = { [weak self] event in
            guard let self, self.measurementWidth == nil else { return false }
            self.view.superview?.scrollWheel(with: event)
            return true
        }
        textView.placeholderFontSize = 13
        textView.placeholderMaxLines = 1
        textView.knownEmojiFile = { [weak self] fileId in
            guard let self else { return nil }
            return LoomStickerFiles.owner(of: self.view)?.file(id: fileId)
        }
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
                  self.plainGrowing || FastSettings.checkSendingAbility(for: event) else { return false }
            self.onSubmit?(self.textView.string())
            return true
        }
    }

    public static func measure(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        guard maxWidth.isFinite else { return nil }
        let style = element.style
        if case let .record(options) = style.rich, let field = field(style, options: options) {
            if let heightHint = field["heightHint"]?.asDouble {
                return CGSize(width: maxWidth, height: CGFloat(heightHint))
            }
            if let measurementWidth = measurementWidth(field) {
                let width = measurementWidth.resolve(availableWidth: maxWidth)
                if style.text.isEmpty { return CGSize(width: maxWidth, height: 0) }
                let inputTheme = field["appearance"]?.asString == "dark" ? TelegramThemeHooks.shared.darkAppearance().inputTheme : theme.inputTheme
                let state = LoomRichText.state(style.text, options["entities"])
                let editor = InputEditingSession(size: .zero)
                editor.inputTheme = inputTheme
                editor.set(state)
                return CGSize(width: maxWidth, height: editor.height(for: width))
            }
            if field["reactions"]?.isTruthy == true, let font = field["reactionFont"]?.asDouble, let bleed = field["reactionBleed"]?.asDouble {
                let text = LoomTypesetter.Text(style.text, font: LoomFont.normal(CGFloat(font)))
                return CGSize(width: maxWidth, height: text.containerSize(width: maxWidth + CGFloat(bleed)).height)
            }
        }
        var height = max(16, ChatInputTextView.rawTextHeight(for: style.text, width: maxWidth))
        if style.placeholderLines != 1, !style.placeholder.isEmpty {
            height = max(height, ChatInputTextView.rawTextHeight(for: style.placeholder, width: maxWidth))
        }
        return CGSize(width: maxWidth, height: height)
    }

    public func frame(for rect: CGRect) -> CGRect {
        if plainGrowing || measurementWidth != nil { return rect }
        if fieldHeight != rect.height {
            fieldHeight = rect.height
            if let text = reported?.text { updateCounter(text: text) }
        }
        let height = textSize(rect.width + reactionBleed).size.height
        return CGRect(x: rect.minX, y: rect.minY - topInset, width: rect.width + trailingInset, height: max(height, rect.height + topInset))
    }

    private func textSize(_ width: CGFloat) -> (size: CGSize, textHeight: CGFloat) {
        var (size, height) = inputTextViewSize(textView, width: width)
        if fitsPlaceholder, let placeholder, !placeholder.isEmpty, textView.string().isEmpty {
            size.height = min(max(size.height, ChatInputTextView.rawTextHeight(for: placeholder, width: width)), textView.max_height)
        }
        return (size, fitsPlaceholder ? size.height : height)
    }

    func layoutSubviews(transition: ContainedViewLayoutTransition = .immediate) {
        if plainGrowing {
            let (editorSize, height) = inputTextViewSize(textView, width: view.bounds.width)
            var size = editorSize
            if textView.string().isEmpty {
                size.height = textView.interactions.max_height
            }
            textView.textAnchorHeight = size.height > editorSize.height ? editorSize.height : nil
            placeEditor(size: size, textHeight: height, transition: transition)
            return
        }
        if let measurementWidth {
            let width = measurementWidth.resolve(availableWidth: view.bounds.width)
            let size = CGSize(width: width, height: view.bounds.height)
            placeEditor(size: size, textHeight: textView.height(for: width), transition: transition)
            return
        }
        guard let geometry = layoutGeometry(), let editorWidth = geometry["editorWidth"]?.asDouble else { return }
        let width = CGFloat(editorWidth)
        let (size, height) = textSize(width)
        placeEditor(size: size, textHeight: height, transition: .immediate, geometry: geometry)
        if let counter { layoutCounter(counter, geometry: geometry) }
        updateDimming()
    }

    private func placeEditor(size: CGSize, textHeight: CGFloat, transition: ContainedViewLayoutTransition, geometry: LoomRecord? = nil) {
        let surface = loomSurface
        let asset: Value = surfaceEmoji.map { emoji in
            .record([
                "image": .string("rich-input-emoji:\(surfaceEmojiRevision)"),
                "width": .double(Double(emoji.size.width)),
                "height": .double(Double(emoji.size.height)),
                "label": .string(L.voiceOver.commonEmoji),
            ])
        } ?? .null
        let editor = textView.scrollView
        let previousFrame = editor.frame
        surface.performPresentationUpdate {
            surface.runtime.set("editorSize", [.double(Double(size.width)), .double(Double(size.height))])
            if surface.runtime.value(of: "emoji") != asset {
                surface.runtime.handle("configureEmoji", [asset])
            }
            if surfaceEmoji != nil, let x = geometry?["emojiX"], let y = geometry?["emojiY"] {
                surface.runtime.set("emojiOrigin", [x, y])
            }
            surface.usesAppKitAccessibility = surfaceEmoji == nil
            surface.updateNow()
        }
        let placedFrame = editor.frame
        if transition.isAnimated, placedFrame != previousFrame, !previousFrame.isEmpty {
            editor.frame = previousFrame
            transition.updateFrame(view: editor, frame: placedFrame)
        }
        textView.view.updateLayout(size: size, textHeight: textHeight, transition: transition)
    }

    private func resolveContext() {
        guard textView.context == nil else { return }
        var host = view.superview
        while let view = host {
            if let account = LoomScreenController.owner(of: view)?.account as? any AccountContextProtocol {
                textView.context = account
                return
            }
            host = view.superview
        }
    }

    func attachContext() {
        guard textView.context == nil else { return }
        resolveContext()
        if textView.context != nil { layoutSubviews() }
    }

    private func updateDimming() {
        guard reactions, textView.context != nil else { return }
        let emojis = textView.emojis
        var remaining = level.map(Value.int) ?? .null
        for start in stride(from: 0, to: emojis.count, by: 64) {
            let batch = emojis[start ..< min(start + 64, emojis.count)]
            let flags = batch.map { Value.bool(builtin.contains($0.fileId)) }
            guard let quota = Self.presentation("dim", [.list(flags), remaining], result: "quota"),
                  let opacities = quota["opacities"]?.asList else { return }
            remaining = quota["remaining"] ?? .null
            for (emoji, value) in zip(batch, opacities) {
                if let opacity = value.asFiniteFloat, emoji.attachmentLayer.opacity != opacity {
                    emoji.attachmentLayer.opacity = opacity
                }
            }
        }
    }

    private func updateEmoji(_ enabled: Bool, paletteChanged: Bool, tint: PlatformColor) {
        guard enabled else {
            surfaceEmoji = nil
            return
        }
        if surfaceEmoji == nil || paletteChanged {
            let image = TelegramThemeHooks.shared.image(.iconCustomEmojiSmall).precomposed(tint)
            surfaceEmoji = (image, image.backingSize)
            surfaceEmojiRevision += 1
        }
    }

    private func showEmojiPicker(in surface: LoomView, delay: Double) {
        let anchor: () -> NSRect? = { [weak surface] in
            guard let surface, let button = surface.element(id: "rich-input-emoji") else { return nil }
            let rect = surface.rect(of: button)
            return rect.isEmpty ? nil : rect
        }
        guard anchor() != nil, textView.interactions.canMutateContent, let context = textView.context,
              let picker = LoomScreens.controller("entertainment.emojies", context: context, state: ["input": true, "ignorePremium": true, "glassSurface": true]) as? LoomScreenController else { return }
        picker.onResult = { [weak self, weak picker] result in
            if case let .record(record) = result, let file = picker?.stickerFiles.file(record["file"]?.text ?? "") {
                self?.insert(.animated(file, text: file.customEmojiText ?? file.stickerText ?? clown))
            } else if let text = result.asString { self?.insert(Updated_ChatTextInputState(string: text)) }
        }
        LoomPopovers.show(picker, in: surface, rect: anchor, hoverDelay: delay)
    }

    public func insert(_ string: Updated_ChatTextInputState, at location: Int? = nil) {
        guard textView.interactions.canMutateContent else { return }
        textView.makeFirstResponder()
        textView.insertText(string, range: location.map { $0 ..< $0 })
    }

    public func applyTransform(_ reason: InputViewTransformReason) {
        textView.inputApplyTransform(reason)
    }

    @discardableResult
    public func removeCustomEmoji(_ fileId: Int64) -> Bool {
        let found = textView.interactions.presentation.attributes.compactMap { attribute -> Range<Int>? in
            if case let .animated(range, _, id, _, _) = attribute, id == fileId { return range }
            return nil
        }.min { $0.lowerBound < $1.lowerBound }
        guard let found else { return false }
        textView.makeFirstResponder()
        textView.insertText(Updated_ChatTextInputState(), range: found)
        return true
    }

    private static func reactionFilter(_ event: PlatformInputEvent) -> Bool {
        guard let chars = event.characters else { return false }
        return chars.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).isEmpty
    }

    private static func playPolicy(_ field: LoomRecord) -> LottiePlayPolicy {
        switch field["playback"]?.asString {
        case "once": return .onceEnd
        case "still": return .framesCount(1)
        default: return .loop
        }
    }

    public func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        let style = element.style
        var options = LoomRecord()
        if case let .record(fields) = style.rich { options = fields }
        guard let field = Self.field(style, options: options) else { return }
        let plainGrowing = field["growing"]?.isTruthy == true
        let plainGrowingChanged = self.plainGrowing != plainGrowing
        let measurementWidth = Self.measurementWidth(field)
        let measurementWidthChanged = self.measurementWidth != measurementWidth
        self.measurementWidth = measurementWidth
        let darkAppearance = field["appearance"]?.asString == "dark"
        let appearanceChanged = self.darkAppearance != darkAppearance
        if appearanceChanged {
            self.darkAppearance = darkAppearance
            textView.inputView.appearance = darkAppearance ? TelegramThemeHooks.shared.darkAppearance().colors.appearance.nsAppearance : nil
        }
        if plainGrowing {
            textView.allowsContentMutation = { [weak element] in element?.style.disabled == false }
        } else if plainGrowingChanged {
            textView.allowsContentMutation = nil
        }
        if plainGrowingChanged || measurementWidthChanged || measurementWidth != nil {
            self.plainGrowing = plainGrowing
            textView.interactions.min_height = field["minimum"]?.asDouble.map { CGFloat($0) } ?? 20
            textView.interactions.max_height = field["maximum"]?.asDouble.map { CGFloat($0) } ?? 500
            textView.placeholderFontSize = field["placeholderFont"]?.asDouble.map { CGFloat($0) }
            if !plainGrowing { textView.textAnchorHeight = nil }
        }
        limit = style.limit
        fieldId = style.id
        fitsPlaceholder = field["multilinePlaceholder"]?.isTruthy == true
        topInset = field["topInset"]?.asDouble.map { CGFloat($0) } ?? 0
        trailingInset = field["trailingInset"]?.asDouble.map { CGFloat($0) } ?? 0
        reactionBleed = field["reactionBleed"]?.asDouble.map { CGFloat($0) } ?? 0
        let reactions = field["reactions"]?.isTruthy == true
        if #available(macOS 14.0, *), self.reactions != reactions || measurementWidthChanged {
            view.clipsToBounds = reactions || measurementWidth != nil
        }
        if self.reactions != reactions {
            self.reactions = reactions
            textView.interactions.processPaste = reactions ? { [weak self] pasteboard in
                guard let self, let data = pasteboard.data(forType: PlatformPasteboardType("TelegramTextPboardType")), let decoded = try? AdaptedPostboxDecoder().decode(ChatTextInputState.self, from: data) else { return false }
                self.textView.insertText(decoded.unique(isPremium: true).textInputState())
                return true
            } : { _ in false }
        }
        textView.interactions.processAttriburedCopy = field["richCopy"]?.isTruthy == true ? { attributedString in
            LinkHooks.shared.globalLinkExecutor().copyAttributedString(attributedString)
        } : { _ in false }
        level = options["level"]?.asInt
        builtin = Set((options["builtin"]?.asList ?? []).compactMap { Int64($0.text) })
        let policy = Self.playPolicy(field)
        if textView.interactions.emojiPlayPolicy != policy {
            textView.interactions.emojiPlayPolicy = policy
            textView.updatePlayPolicy(policy)
        }
        showsCounter = field["counter"]?.isTruthy == true
        selectsOnShake = field["selectOnShake"]?.isTruthy == true
        textView.interactions.canTransform = field["transforms"]?.isTruthy == true
        switch field["eventFilter"]?.asString {
        case "reactions": textView.interactions.filterEvent = Self.reactionFilter
        case "digits": textView.interactions.filterEvent = { digitsOnlyFilterAllows($0.characters) }
        default: textView.interactions.filterEvent = { _ in true }
        }
        textView.interactions.inputIsEnabled = !style.disabled
        if view.alphaValue != style.opacity {
            view.alphaValue = style.opacity
        }
        textView.interactions.simpleTransform = field["simpleTransforms"]?.isTruthy == true
        if case let .list(hosts)? = options["linkHosts"] {
            textView.interactions.allowedLinkHosts = hosts.compactMap { $0.asString }
        } else {
            textView.interactions.allowedLinkHosts = []
        }
        resolveContext()
        func fieldColor(_ key: String) -> CGColor? {
            loomTheme.colorOrNil(options[key].flatMap { ColorRef($0) })
        }
        let palette = Palette(
            text: loomTheme.colorOrNil(.token("text")),
            card: loomTheme.colorOrNil(.token("card")),
            foreground: fieldColor("foreground") ?? loomTheme.colorOrNil(style.foreground),
            placeholder: fieldColor("placeholderTint") ?? loomTheme.colorOrNil(.token("fieldPlaceholder")),
            surface: fieldColor("surface") ?? loomTheme.colorOrNil(.token("fieldSurface")),
            caret: fieldColor("caret") ?? loomTheme.colorOrNil(style.caretColor) ?? loomTheme.colorOrNil(.token("fieldCaret")),
            link: fieldColor("linkTint") ?? loomTheme.colorOrNil(.token("fieldLink")),
            selection: fieldColor("selectionTint"),
            emoji: fieldColor("emojiTint")
        )
        let paletteChanged = paletteKey != palette
        let baseTheme = darkAppearance ? TelegramThemeHooks.shared.darkAppearance().inputTheme : theme.inputTheme
        let fontSize: CGFloat
        switch field["editorFont"]?.asString {
        case "theme": fontSize = baseTheme.fontSize
        case "reaction": fontSize = field["reactionFont"]?.asDouble.map { CGFloat($0) } ?? .text
        default: fontSize = .text
        }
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
                    indicatorColor: palette.caret.map { PlatformColor($0) } ?? inputTheme.indicatorColor,
                    backgroundColor: palette.surface.map { PlatformColor($0) } ?? inputTheme.backgroundColor,
                    selectingColor: palette.selection.map { PlatformColor($0) } ?? inputTheme.selectingColor,
                    textColor: palette.foreground.map { PlatformColor($0) } ?? inputTheme.textColor,
                    accentColor: palette.link.map { PlatformColor($0) } ?? inputTheme.accentColor,
                    grayTextColor: palette.placeholder.map { PlatformColor($0) } ?? inputTheme.grayTextColor,
                    fontSize: inputTheme.fontSize
                )
            }
            applying = false
            placeholder = nil
        }
        let placeholderMaxLines = Int32(clamping: field["placeholderLines"]?.asInt ?? 1)
        if textView.placeholderMaxLines != placeholderMaxLines {
            textView.placeholderMaxLines = placeholderMaxLines
            placeholder = nil
        }
        let emojiTint = palette.emoji.map { PlatformColor($0) } ?? theme.colors.grayIcon
        updateEmoji(field["emojiPicker"]?.isTruthy == true, paletteChanged: paletteChanged, tint: emojiTint)
        if placeholder != style.placeholder {
            placeholder = style.placeholder
            textView.placeholder = style.placeholder
        }
        let entities = options["entities"] ?? .list([])
        isSecret = !style.secretField.isEmpty
        view.setAccessibilitySubrole(isSecret ? .secureTextField : nil)
        if !isSecret {
            let changedByScreen = !matchesText(applied?.text, style.text) || applied?.entities != entities
            applied = (style.text, entities)
            if !matchesText(reported?.text, style.text) || (changedByScreen && reported?.entities != entities) {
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
        view.needsLayout = true
        layoutSubviews()
    }

    private func matchesText(_ previous: String?, _ text: String) -> Bool {
        guard let previous else { return false }
        return (previous as NSString).isEqual(to: text)
    }

    private func didEdit(_ state: Updated_ChatTextInputState) {
        guard !applying, textView.interactions.canMutateContent else { return }
        onInputStateChange?(textView, state)
        let input = state.textInputState()
        let entities = LoomRichText.records(input.attributes)
        if matchesText(reported?.text, input.inputText) && reported?.entities == entities { return }
        reported = (input.inputText, entities)
        if plainGrowing {
            layoutSubviews(transition: .animated(duration: 0.2, curve: .easeOut))
        }
        changed(.record(["text": .string(input.inputText), "entities": entities]))
        if isSecret { updateCounter(text: input.inputText) }
    }

    private func updateCounter(text: String) {
        guard showsCounter, let presentation = Self.presentation("update", [
            .int(text.utf16.count), .int(limit), .double(Double(fieldHeight)), .bool(plainGrowing)
        ], result: "counter"),
              let label = presentation["text"]?.asString else {
            counter?.view.isHidden = true
            return
        }
        let counter: LoomRichInputCounter
        if let existing = self.counter {
            counter = existing
        } else {
            guard let document = Self.presentationDocument else { return }
            counter = LoomRichInputCounter(document: document)
            view.addSubview(counter.view, positioned: .above, relativeTo: textView.scrollView)
            self.counter = counter
        }
        let color = presentation["color"]?.asString == "red" ? theme.colors.redUI : theme.colors.grayText
        counter.update(.init(label, font: .normal(.small), color: color.cgColor))
        if let geometry = layoutGeometry() {
            layoutCounter(counter, geometry: geometry)
        }
        counter.view.isHidden = false
    }

    private func layoutGeometry() -> LoomRecord? {
        let arguments = [view.bounds.width, fieldHeight, counter?.size.width ?? 0, counter?.size.height ?? 0,
                         surfaceEmoji?.size.width ?? 0, trailingInset, reactionBleed, topInset].map { Value.double(Double($0)) }
        if let lastGeometry, lastGeometry.arguments == arguments { return lastGeometry.output }
        guard let geometry = Self.presentation("layout", arguments, result: "geometry") else { return nil }
        lastGeometry = (arguments, geometry)
        return geometry
    }

    private func layoutCounter(_ counter: LoomRichInputCounter, geometry: LoomRecord) {
        guard let x = geometry["counterX"]?.asDouble, let y = geometry["counterY"]?.asDouble else { return }
        counter.place(at: CGPoint(x: x, y: y))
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
        textView.scrollView.shake()
        if selectsOnShake {
            textView.selectAll()
        }
    }
}
