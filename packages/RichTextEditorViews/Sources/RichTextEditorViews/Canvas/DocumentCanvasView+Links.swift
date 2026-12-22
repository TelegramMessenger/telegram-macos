import Foundation

@available(macOS 12, *)
extension DocumentCanvasSession {
    func applyCharacterAttribute(_ mutate: (NSMutableAttributedString, NSRange) -> Void) {
        let covered = characterFormatTargets()
        guard !covered.isEmpty else { return }
        editing {
            for c in covered { mutate(c.storage, c.range) }
        }
    }

    func setLink(_ url: String) {
        if selectionIsEntirelyInCodeLanguageRegion() { return }
        applyCharacterAttribute { storage, range in
            storage.addAttribute(.link, value: url, range: range)
            storage.addAttribute(.foregroundColor, value: editorAppearance.linkColor, range: range)
        }
    }

    func removeLink() {
        applyCharacterAttribute { storage, range in
            storage.removeAttribute(.link, range: range)
            storage.removeAttribute(.underlineStyle, range: range)
            storage.addAttribute(.foregroundColor, value: editorAppearance.defaultForeground, range: range)
        }
    }

    func selectedText() -> String { text(inGlobalRange: selFrom, selTo) }

    func applyLink(text rawText: String, url: String?) {
        let text = rawText.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        if !text.isEmpty, text == selectedText() {
            if let url { setLink(url) } else { removeLink() }
            return
        }
        commitText(text)
        let len = (text as NSString).length
        selectedGlobalRange = (head - len, head)
        if let url { setLink(url) } else { removeLink() }
    }

    func currentLink() -> String? {
        let targets = characterFormatTargets()
        guard !targets.isEmpty else { return nil }
        var values = Set<String>()
        var sawUnlinked = false
        for t in targets {
            t.storage.enumerateAttribute(.link, in: t.range, options: []) { v, _, _ in
                if let s = (v as? String) ?? (v as? URL)?.absoluteString { values.insert(s) }
                else { sawUnlinked = true }
            }
        }
        guard !sawUnlinked, values.count == 1 else { return nil }
        return values.first
    }
}
