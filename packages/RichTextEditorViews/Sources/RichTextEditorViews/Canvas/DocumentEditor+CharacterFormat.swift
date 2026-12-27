import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices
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
extension DocumentEditor {
    typealias CharacterFormatTarget = (storage: NSMutableAttributedString, range: NSRange, ref: TextNodeRef)

    func characterFormatTargets() -> [CharacterFormatTarget] {
        var targets: [CharacterFormatTarget] = []
        func append(_ region: LeafTextRegion, _ range: Range<Int>) {
            targets.append((region.layout.flow.text, NSRange(range), region.ref))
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

    private func selectionHas(_ format: PendingFormatToggle, in targets: [CharacterFormatTarget]) -> Bool {
        var found = false
        let allOn = targets.allSatisfy { target in
            target.storage.allAttributeValues(format.key, in: target.range) { value in
                guard let enabled = format.selectionValue(value) else { return true }
                found = true
                return enabled
            }
        }
        return allOn && found
    }

    private func toggle(_ format: PendingFormatToggle) {
        guard !selectionIsEntirelyInCodeLanguageRegion() else { return }
        if isCollapsedTextCaret {
            pendingFormatToggles.formSymmetricDifference([format])
            needsDisplay = true
            onSelectionOrFormatChange?()
            return
        }
        let targets = characterFormatTargets()
        guard !targets.isEmpty else { return }
        let enabled = !selectionHas(format, in: targets)
        editing {
            for target in targets {
                mapper.set(format, enabled: enabled, in: target.storage, range: target.range)
            }
        }
    }

    public func toggleBold() { toggle(.bold) }
    public func toggleItalic() { toggle(.italic) }
    public func toggleStrikethrough() { toggle(.strikethrough) }
    public func toggleUnderline() { toggle(.underline) }
    public func toggleSpoiler() { toggle(.spoiler) }
    public func toggleInlineCode() { toggle(.inlineCode) }

    func applyPendingFormat(to dict: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        guard !pendingFormatToggles.isEmpty else { return dict }
        return mapper.applying(pendingFormatToggles, to: dict)
    }

    public func currentCharacterFormatState() -> CharacterFormatState {
        let typing = isCollapsedTextCaret ? typingAttributesAtGlobal(head) : nil
        let targets = typing == nil ? characterFormatTargets() : []
        func enabled(_ format: PendingFormatToggle) -> Bool {
            if let typing { return format.isEnabled(typing[format.key]) }
            return selectionHas(format, in: targets)
        }
        var state = CharacterFormatState()
        state.bold = enabled(.bold)
        state.italic = enabled(.italic)
        state.strikethrough = enabled(.strikethrough)
        state.underline = enabled(.underline)
        state.inlineCode = enabled(.inlineCode)
        state.spoiler = enabled(.spoiler)
        return state
    }
}
