import AppKit
import DocumentXPC
import TGUIKit
import TelegramTheme
import GeneralRows
import LocalAgent

final class AIAssistantMarkdownRowItem: GeneralBlockTextRowItem {
    private var request: DocumentCancellation?

    init(_ size: NSSize, stableId: AnyHashable, viewType: GeneralViewType, markdown: String, color: NSColor = theme.colors.text) {
        let font = NSFont.normal(.text)
        let placeholder = String(decoding: markdown.utf16.prefix(DocumentTextPolicy.maximumTextUnits), as: UTF16.self)
        let layout = TextViewLayout(NSAttributedString(string: placeholder, attributes: [.font: font, .foregroundColor: color]))
        super.init(size, stableId: stableId, viewType: viewType, text: "", font: font, color: color, textLayout: layout)
        guard markdown.utf8.count <= DocumentTextPolicy.maximumInputBytes else { return }
        request = DocumentClient.fast.importInlineMarkdown(data: Data(markdown.utf8)) { [weak self] value in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard let value, let imported = AIAssistantMarkdown.filteredDisplay(value).makeAttributedString() else { return }
                let text = NSMutableAttributedString(attributedString: imported)
                let range = NSRange(location: 0, length: text.length)
                text.addAttribute(.foregroundColor, value: color, range: range)
                imported.enumerateAttributes(in: range) { attributes, range, _ in
                    if let oldFont = attributes[.font] as? NSFont {
                        text.addAttribute(.font, value: NSFontManager.shared.convert(oldFont, toSize: font.pointSize), range: range)
                    }
                    if let url = attributes[.link] as? String {
                        text.removeAttribute(.link, range: range)
                        let (key, link) = GeneralRowsHooks.shared.linkAttribute(url, { _ in })
                        text.addAttribute(NSAttributedString.Key(key), value: link, range: range)
                        text.addAttribute(.foregroundColor, value: theme.colors.link, range: range)
                    }
                }
                self.updateTextLayout(TextViewLayout(text))
            }
        }
    }

    deinit {
        request?.cancel()
    }
}
