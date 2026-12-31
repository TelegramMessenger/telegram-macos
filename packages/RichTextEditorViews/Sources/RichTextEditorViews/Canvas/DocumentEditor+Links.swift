import Foundation

@available(macOS 12, *)
extension DocumentEditor {
    func setLink(_ url: String) {
        editCharacters(characterFormatTargets()) { target in
            target.storage.addAttribute(.link, value: url, range: target.range)
            target.storage.addAttribute(.foregroundColor, value: editorAppearance.linkColor.ink, range: target.range)
        }
    }

    func removeLink() {
        editCharacters(characterFormatTargets()) { target in
            let color = editorAppearance.unlinkedForeground(for: target.ref).ink
            target.storage.enumerateAttribute(.link, in: target.range) { link, range, _ in
                guard link != nil else { return }
                target.storage.removeAttribute(.link, range: range)
                target.storage.removeAttribute(.underlineStyle, range: range)
                target.storage.addAttribute(.foregroundColor, value: color, range: range)
            }
        }
    }

    public func selectedText() -> String { text(inGlobalRange: selFrom, selTo) }

    func linkString(_ value: Any?) -> String? { (value as? String) ?? (value as? URL)?.absoluteString }

    public func applyLink(text rawText: String, url: String?) {
        let text = rawText.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        if text.isEmpty || text != selectedText() {
            commitText(text)
            selectedGlobalRange = (head - text.utf16.count, head)
        }
        if let url { setLink(url) } else { removeLink() }
    }

    public func currentLink() -> String? {
        var links = Set<String?>()
        for target in characterFormatTargets() {
            target.storage.enumerateAttribute(.link, in: target.range) { value, _, _ in
                links.insert(linkString(value))
            }
            if links.count > 1 { return nil }
        }
        return links.first ?? nil
    }
}
