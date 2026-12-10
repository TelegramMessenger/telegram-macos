import Cocoa
import TGUIKit
import InputView
import TelegramTheme

func rtfLinkIsSelfReferential(text: String, url: String) -> Bool {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, !url.isEmpty else {
        return false
    }

    var candidates: Set<String> = []
    var target = url
    if target.lowercased().hasPrefix("mailto:") {
        target = String(target.dropFirst("mailto:".count))
    }
    candidates.insert(target)
    if let decoded = target.removingPercentEncoding {
        candidates.insert(decoded)
    }

    var forms: Set<String> = [text, text + "/"]
    if !text.contains("://") {
        for scheme in ["http://", "https://"] {
            forms.insert(scheme + text)
            forms.insert(scheme + text + "/")
        }
    }
    return !candidates.isDisjoint(with: forms)
}

public extension NSAttributedString {

    func applyRtf() -> (NSAttributedString, [NSTextAttachment]) {
        let string = self.mutableCopy() as! NSMutableAttributedString
        
        let modified: NSMutableAttributedString = string.trimNewLines.mutableCopy() as! NSMutableAttributedString

        var attachments:[NSTextAttachment] = []
        
        modified.enumerateAttributes(in: modified.range, options: [], using: { attr, range, _ in
            if let url = attr[.link] {
                var string: String?
                if let url = url as? NSURL, let link = url.absoluteString {
                    string = link
                } else if let link = url as? String {
                    string = link
                }
                if let string = string {
                    modified.addAttribute(TextInputAttributes.textUrl, value: TextInputTextUrlAttribute.init(url: string), range: range)
                }
            } else if let font = attr[.font] as? NSFont {
                let newFont: NSFont
                if font.fontDescriptor.symbolicTraits.contains(NSFontDescriptor.SymbolicTraits.monoSpace) {
                    newFont = .menlo(theme.fontSize)
                    modified.addAttribute(TextInputAttributes.monospace, value: true as NSNumber, range: range)
                } else if font.fontDescriptor.symbolicTraits.contains(.bold) && font.fontDescriptor.symbolicTraits.contains(.italic) {
                    newFont = .boldItalic(theme.fontSize)
                    modified.addAttribute(TextInputAttributes.bold, value: true as NSNumber, range: range)
                    modified.addAttribute(TextInputAttributes.italic, value: true as NSNumber, range: range)
                } else if font.fontDescriptor.symbolicTraits.contains(.bold) {
                    newFont = .bold(theme.fontSize)
                    modified.addAttribute(TextInputAttributes.bold, value: true as NSNumber, range: range)
                } else if font.fontDescriptor.symbolicTraits.contains(.italic) {
                    newFont = .italic(theme.fontSize)
                    modified.addAttribute(TextInputAttributes.italic, value: true as NSNumber, range: range)
                } else {
                    newFont = .normal(theme.fontSize)
                }
                modified.addAttribute(.font, value: newFont, range: range)
            }
            if attr[.link] == nil, let style = attr[.strikethroughStyle] as? Int, style != 0 {
                modified.addAttribute(TextInputAttributes.strikethrough, value: true as NSNumber, range: range)
            }
            if attr[.link] == nil, let style = attr[.underlineStyle] as? Int, style != 0 {
                modified.addAttribute(TextInputAttributes.underline, value: true as NSNumber, range: range)
            }
            for key in attr.keys {
                switch key {
                case .font, .link:
                    break
                case .attachment:
                    modified.removeAttribute(key, range: range)
                    attachments.append(attr[key] as! NSTextAttachment)
                default:
                    modified.removeAttribute(key, range: range)
                }
            }
        })

        // Strip pasted self-referential links (a copied web link whose label IS its own URL): they must
        // land as plain text so they send as a server-auto-detected `url` entity, not a pinned `textUrl`.
        // Enumerated as a post-pass over `textUrl` (maximal effective ranges), because the loop above
        // walks whole-dictionary runs and would hand the predicate a partial label.
        modified.enumerateAttribute(TextInputAttributes.textUrl, in: modified.range, using: { value, range, _ in
            guard let attribute = value as? TextInputTextUrlAttribute else { return }
            if rtfLinkIsSelfReferential(text: modified.string.nsstring.substring(with: range), url: attribute.url) {
                modified.removeAttribute(TextInputAttributes.textUrl, range: range)
                modified.removeAttribute(.link, range: range)
            }
        })

        return (modified, attachments) //.trimmed
    }
}
