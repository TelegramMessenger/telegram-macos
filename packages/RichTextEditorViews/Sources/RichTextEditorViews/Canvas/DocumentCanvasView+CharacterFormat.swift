import AppKit
import CoreText
import RichTextEditorCore

@available(macOS 12, *)
public struct CharacterFormatState: Equatable {
    public var bold = false
    public var italic = false
    public var strikethrough = false
    public var underline = false
    public var inlineCode = false
    public var spoiler = false
    public init() {}
}

@available(macOS 12, *)
private enum CharacterDecoration {
    case strikethrough, underline, inlineCode, spoiler

    var key: NSAttributedString.Key {
        switch self {
        case .strikethrough: return .strikethroughStyle
        case .underline: return .underlineStyle
        case .inlineCode: return .rtInlineCode
        case .spoiler: return .rtSpoiler
        }
    }

    var enabledValue: Any {
        switch self {
        case .strikethrough, .underline: return NSUnderlineStyle.single.rawValue
        case .inlineCode, .spoiler: return true
        }
    }

    func isEnabled(_ value: Any?) -> Bool {
        switch self {
        case .strikethrough, .underline: return (value as? Int ?? 0) != 0
        case .inlineCode, .spoiler: return value as? Bool ?? false
        }
    }

    func isEnabled(in storage: NSTextStorage, range: NSRange) -> Bool {
        storage.allAttributeValues(key, in: range, satisfy: isEnabled)
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    typealias CharacterFormatTarget = (storage: NSTextStorage, range: NSRange, ref: TextNodeRef)

    func characterFormatTargets() -> [CharacterFormatTarget] {
        var targets: [CharacterFormatTarget] = []
        func append(_ region: LeafTextRegion, _ range: Range<Int>) {
            guard let storage = region.layout.contentStorage.textStorage else { return }
            targets.append((storage, NSRange(range), region.ref))
        }
        if let regions = tableStructuralSelectionRegions() {
            for region in regions where region.length > 0 { append(region, 0..<region.length) }
        } else {
            forEachTextRange(from: selFrom, to: selTo, append)
        }
        return targets
    }

    func selectionIsEntirelyInCodeLanguageRegion() -> Bool {
        let targets = characterFormatTargets()
        guard !targets.isEmpty else { return isCollapsedTextCaret && isCodeLanguagePosition(head) }
        return targets.allSatisfy { target in
            if case .codeLanguage = target.ref { return true }
            return false
        }
    }

    private func prepareCharacterToggle(_ pending: PendingFormatToggle) -> Bool {
        guard !selectionIsEntirelyInCodeLanguageRegion() else { return false }
        if isCollapsedTextCaret {
            pendingFormatToggles.formSymmetricDifference([pending])
            needsDisplay = true
            onSelectionOrFormatChange?()
            return false
        }
        return true
    }

    private func isColorGlyphFont(_ font: NSFont) -> Bool {
        CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs)
    }

    private func selectionHasFontTrait(_ trait: NSFontDescriptor.SymbolicTraits, targets: [CharacterFormatTarget]) -> Bool {
        var hasTextRun = false
        let allOn = targets.allSatisfy { target in
            target.storage.allAttributeValues(.font, in: target.range) { value in
                let font = (value as? NSFont) ?? NSFont.systemFont(ofSize: 16)
                if self.isColorGlyphFont(font) { return true }
                hasTextRun = true
                return font.fontDescriptor.symbolicTraits.contains(trait)
            }
        }
        return allOn && hasTextRun
    }

    private func toggleFontTrait(_ trait: NSFontDescriptor.SymbolicTraits, pending: PendingFormatToggle) {
        guard prepareCharacterToggle(pending) else { return }
        let covered = characterFormatTargets()
        guard !covered.isEmpty else { return }
        let turnOff = selectionHasFontTrait(trait, targets: covered)
        editing {
            for c in covered {
                c.storage.enumerateAttribute(.font, in: c.range, options: []) { v, sub, _ in
                    let f = (v as? NSFont) ?? NSFont.systemFont(ofSize: 16)
                    if self.isColorGlyphFont(f) { return }
                    var t = f.fontDescriptor.symbolicTraits
                    if turnOff { t.remove(trait) } else { t.insert(trait) }
                    let d = f.fontDescriptor.withSymbolicTraits(t)
                    if let nf = NSFont(descriptor: d, size: f.pointSize) {
                        c.storage.addAttribute(.font, value: nf, range: sub)
                    }
                }
            }
        }
    }

    func toggleBold() { toggleFontTrait(.bold, pending: .bold) }
    func toggleItalic() { toggleFontTrait(.italic, pending: .italic) }
    func toggleStrikethrough() { toggleDecoration(.strikethrough, pending: .strikethrough) }
    func toggleUnderline() { toggleDecoration(.underline, pending: .underline) }
    func toggleSpoiler() { toggleDecoration(.spoiler, pending: .spoiler) }
    func toggleInlineCode() { toggleDecoration(.inlineCode, pending: .inlineCode) }

    private func toggleDecoration(_ decoration: CharacterDecoration, pending: PendingFormatToggle) {
        guard prepareCharacterToggle(pending) else { return }
        let targets = characterFormatTargets()
        guard !targets.isEmpty else { return }
        let remove = targets.allSatisfy { decoration.isEnabled(in: $0.storage, range: $0.range) }
        let key = decoration.key
        editing {
            for (storage, range, _) in targets {
                if decoration == .inlineCode {
                    storage.enumerateAttribute(.font, in: range, options: []) { font, subrange, _ in
                        let size = ((font as? NSFont) ?? NSFont.systemFont(ofSize: 16)).pointSize
                        if remove {
                            storage.removeAttribute(key, range: subrange)
                            storage.removeAttribute(.backgroundColor, range: subrange)
                            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size), range: subrange)
                        } else {
                            storage.addAttribute(key, value: true, range: subrange)
                            storage.addAttribute(.backgroundColor, value: editorAppearance.inlineCodeBackground, range: subrange)
                            storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: size, weight: .regular), range: subrange)
                        }
                    }
                } else if remove {
                    storage.removeAttribute(key, range: range)
                } else {
                    storage.addAttribute(key, value: decoration.enabledValue, range: range)
                }
            }
        }
    }

    func applyPendingFormat(to dict: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        guard !pendingFormatToggles.isEmpty else { return dict }
        var d = dict
        var font = (d[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 16)
        func flip(_ trait: NSFontDescriptor.SymbolicTraits) {
            if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) {
                font = NSFont.systemFont(ofSize: font.pointSize)
            }
            var t = font.fontDescriptor.symbolicTraits
            if t.contains(trait) { t.remove(trait) } else { t.insert(trait) }
            font = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(t), size: font.pointSize) ?? font
        }
        if pendingFormatToggles.contains(.bold) { flip(.bold) }
        if pendingFormatToggles.contains(.italic) { flip(.italic) }
        if pendingFormatToggles.contains(.inlineCode) {
            if (d[.rtInlineCode] as? Bool) == true {
                d.removeValue(forKey: .rtInlineCode); d.removeValue(forKey: .backgroundColor)
                font = NSFont.systemFont(ofSize: font.pointSize)
            } else {
                d[.rtInlineCode] = true
                d[.backgroundColor] = editorAppearance.inlineCodeBackground
                font = NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
            }
        }
        d[.font] = font
        func flipDecoration(_ pending: PendingFormatToggle, _ decoration: CharacterDecoration) {
            guard pendingFormatToggles.contains(pending) else { return }
            let key = decoration.key
            d[key] = decoration.isEnabled(d[key]) ? nil : decoration.enabledValue
        }
        flipDecoration(.strikethrough, .strikethrough)
        flipDecoration(.underline, .underline)
        flipDecoration(.spoiler, .spoiler)
        return d
    }

    func currentCharacterFormatState() -> CharacterFormatState {
        var s = CharacterFormatState()
        if isCollapsedTextCaret {
            let d = typingAttributesAtGlobal(head)
            let traits = (d[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
            s.bold = traits.contains(.bold)
            s.italic = traits.contains(.italic)
            s.strikethrough = ((d[.strikethroughStyle] as? Int) ?? 0) != 0
            s.underline = ((d[.underlineStyle] as? Int) ?? 0) != 0
            s.inlineCode = (d[.rtInlineCode] as? Bool) ?? false
            s.spoiler = (d[.rtSpoiler] as? Bool) ?? false
            return s
        }
        let targets = characterFormatTargets()
        guard !targets.isEmpty else { return s }
        func allSet(_ decoration: CharacterDecoration) -> Bool {
            targets.allSatisfy { decoration.isEnabled(in: $0.storage, range: $0.range) }
        }
        s.bold = selectionHasFontTrait(.bold, targets: targets)
        s.italic = selectionHasFontTrait(.italic, targets: targets)
        s.strikethrough = allSet(.strikethrough)
        s.underline = allSet(.underline)
        s.inlineCode = allSet(.inlineCode)
        s.spoiler = allSet(.spoiler)
        return s
    }
}
