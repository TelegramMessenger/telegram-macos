import Foundation

@available(macOS 12, *)
extension DocumentEditor {
    private func editLinks(_ mutate: (CharacterFormatTarget) -> Void) {
        let covered = characterFormatTargets()
        guard !covered.isEmpty else { return }
        editing {
            for target in covered { mutate(target) }
        }
    }

    func setLink(_ url: String) {
        if selectionIsEntirelyInCodeLanguageRegion() { return }
        editLinks { target in
            target.storage.addAttribute(.link, value: url, range: target.range)
            target.storage.addAttribute(.foregroundColor, value: editorAppearance.linkColor.ink, range: target.range)
        }
    }

    func removeLink() {
        editLinks { target in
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

    public func applyLink(text rawText: String, url: String?) {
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

    public func currentLink() -> String? {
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
