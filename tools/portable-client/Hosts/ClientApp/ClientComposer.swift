import Foundation
import LoomCore
import PlatformServices
import Postbox
import Strings
import TelegramCore

final class ClientComposer: FieldEditing {
    static let field = "draft"
    static let dateToggle = "toggleAutomaticDateDetection:"
    private static let dateSetting = "AutomaticDateDetectionEnabled1TGGrowingTextView"

    static var findsDates: Bool {
        get { UserDefaults.standard.bool(forKey: dateSetting) }
        set {
            UserDefaults.standard.set(newValue, forKey: dateSetting)
            UserDefaults.standard.synchronize()
        }
    }

    private static let spanning: Set<NSAttributedString.Key> = [TextInputAttributes.textUrl, TextInputAttributes.textMention, TextInputAttributes.formattedDate, TextInputAttributes.quote, TextInputAttributes.code]
    private static let typed: [NSAttributedString.Key: ChatTextInputStyle] = [TextInputAttributes.bold: .bold, TextInputAttributes.italic: .italic, TextInputAttributes.underline: .underline,
                                                                              TextInputAttributes.strikethrough: .strikethrough, TextInputAttributes.monospace: .code, TextInputAttributes.spoiler: .spoiler]

    private let editor = DesktopTextEditor()
    private let write: (FieldText) -> Void
    private let changed: () -> Void
    var edited: (() -> Void)?
    var taken: ((String) -> Bool)?

    init(write: @escaping (FieldText) -> Void, changed: @escaping () -> Void = {}) {
        (self.write, self.changed) = (write, changed)
        editor.inherits = { attributes, inside in
            attributes.filter { $0.key != TextInputAttributes.customEmoji && (inside || !Self.spanning.contains($0.key)) }
        }
        editor.onProgrammaticChange = { [weak self] in self?.push() }
    }

    var input: Updated_ChatTextInputState { Updated_ChatTextInputState(string: editor.string, attributes: chatTextAttributes(from: editor.attributedString()), selectionRange: Range(editor.selectedRange())) }

    func show(_ input: Updated_ChatTextInputState) {
        guard input != self.input else { return }
        editor.reset(chatInputStateText(input.string, attributes: input.attributes), selection: NSRange(input.selectionRange))
    }

    private var kept: FieldText { FieldText(text: editor.string, selection: Range(editor.selectedRange()) ?? 0 ..< 0) }

    private func push() {
        write(kept)
        changed()
        edited?()
    }

    var canUndo: Bool { editor.canUndo }
    var canRedo: Bool { editor.canRedo }

    func take(_ edit: LoomTextEdit) -> FieldText? {
        let isTaken = editor.take(DesktopTextState(text: edit.text, selection: NSRange(edit.selection), marked: edit.marked.map { NSRange($0) }))
        edited?()
        return isTaken ? nil : kept
    }

    func key(_ name: String, modifiers: UInt32) -> Bool {
        if modifiers & 31 == 0, taken?(name) == true { return true }
        let shift = modifiers & 1 != 0, command = modifiers & 16 != 0
        switch (name, shift) {
        case ("z", false): editor.undo()
        case ("z", true): editor.redo()
        case ("b", false) where command: toggle(.bold)
        case ("i", false) where command: toggle(.italic)
        case ("u", false) where command: toggle(.underline)
        case ("x", true) where command: toggle(.strikethrough)
        case ("m", true) where command: toggle(.code)
        case ("p", true) where command: toggle(.spoiler)
        case ("n", true) where command: clear()
        default: return false
        }
        return true
    }

    func replace(_ wanted: Updated_ChatTextInputState) { apply(wanted) }

    func toggle(_ style: ChatTextInputStyle) {
        guard !editor.hasMarkedText() else { return }
        guard editor.selectedRange().length == 0 else { return apply(chatTextInputAddFormattingAttribute(input, style: style)) }
        guard let key = Self.typed.first(where: { $0.value == style })?.key else { return }
        editor.typingAttributes[key] = editor.typingAttributes[key] == nil ? true as NSNumber : nil
    }

    private func clear() {
        guard !editor.hasMarkedText() else { return }
        guard editor.selectedRange().length > 0 else { return editor.typingAttributes = [:] }
        apply(chatTextInputClearFormattingAttributes(input))
    }

    private func apply(_ wanted: Updated_ChatTextInputState) {
        guard wanted != input else { return }
        editor.replaceText(in: NSRange(location: 0, length: editor.string.utf16.count), with: chatInputStateText(wanted.string, attributes: wanted.attributes))
        editor.setSelectedRange(NSRange(wanted.selectionRange))
    }

    func spans(_ text: String, _ font: FontSpec, _ ink: Ink, _ palette: Palette) -> [Span]? {
        let shown = editor.attributedString()
        guard shown.length > 0, text.utf16.elementsEqual(shown.string.utf16) else { return nil }
        let source = shown.string as NSString, accent = palette.ink(.token("accent"), "accent")
        var spans: [Span] = []
        shown.enumerateAttributes(in: NSRange(location: 0, length: shown.length)) { attributes, range, _ in
            var font = font
            if attributes[TextInputAttributes.bold] != nil { font.weight = "semibold" }
            if attributes[TextInputAttributes.monospace] != nil || attributes[TextInputAttributes.code] != nil { font.monospaced = true }
            var span = Span(text: source.substring(with: range), face: palette.face(font), ink: ink)
            for (key, flag) in [(TextInputAttributes.italic, 1), (TextInputAttributes.underline, 2), (TextInputAttributes.strikethrough, 4)] as [(NSAttributedString.Key, UInt32)] where attributes[key] != nil { span.flags |= flag }
            if attributes[TextInputAttributes.textUrl] != nil || attributes[TextInputAttributes.textMention] != nil || attributes[TextInputAttributes.formattedDate] != nil { span.ink = accent }
            spans.append(span)
        }
        return spans
    }

    func shades(_ ink: Ink, _ palette: Palette) -> [(range: Range<Int>, ink: Ink)] {
        let shown = editor.attributedString(), whole = NSRange(location: 0, length: shown.length)
        var shades: [(Range<Int>, Ink)] = []
        for (key, shade) in [(TextInputAttributes.quote, palette.ink(.token("accent"), "accent").faded(0.12)), (TextInputAttributes.spoiler, ink.faded(0.15))] {
            shown.enumerateAttribute(key, in: whole) { value, range, _ in if value != nil { shades.append((range.location..<NSMaxRange(range), shade)) } }
        }
        return shades
    }
}

extension Updated_ChatTextInputState {
    init(_ message: Message) {
        self.init(string: message.text, attributes: message.textEntitiesAttribute.map { chatTextAttributes(from: $0) } ?? [])
    }

    var formatted: ClientFormattedText { formatted(dates: false) }

    func formatted(dates: Bool) -> ClientFormattedText {
        let sent = textInputState().subInputState(from: NSRange(location: 0, length: length))
        let set = sent.messageTextEntities([]), kept = set.filter { if case .FormattedDate = $0.type { true } else { false } }
        let found = dates ? sent.messageTextEntities([], extractDates: true).dropFirst(set.count).filter { date in !kept.contains { $0.range.overlaps(date.range) } } : []
        return ClientFormattedText(text: sent.inputText, entities: (set + found).sorted { $0.range.lowerBound == $1.range.lowerBound ? $0.range.upperBound < $1.range.upperBound : $0.range.lowerBound < $1.range.lowerBound })
    }
}

struct ClientDateWords {
    static let system = ClientDateWords(language: SystemLanguage.current.identifier)

    private let lexicon: DateLexicon
    private let words: DateWords?

    init(language: String) {
        lexicon = DateLexicon(languages: [language, "en"])
        if #available(macOS 15, *) { words = try? DateWords(language: language, lexicon: lexicon) } else { words = nil }
    }

    func dates(in text: String) -> [ExtractedDate] {
        if let words { return extractDates(from: text, words: words) }
        return extractDates(from: text, words: lexicon)
    }
}

func extractDates(from text: String, words: ClientDateWords) -> [ExtractedDate] { words.dates(in: text) }

func appDateLexicon() -> ClientDateWords { .system }
