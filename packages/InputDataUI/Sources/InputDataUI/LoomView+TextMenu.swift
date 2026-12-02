import Cocoa
import LoomNative
import LoomUI
import TGUIKit

public extension LoomView {
    func textMenuItems(_ request: LoomTextMenu, nativeLink: (Any) -> Any = { $0 }) -> [ContextMenuItem] {
        let executor = InputDataUIHooks.current?.globalLinkExecutor() ?? TextViewInteractions()
        let text = request.text
        let attributed = request.attributedText
        let copyAttributed = copyAttributedText
        let link = request.linkValue.map(nativeLink)
        let resolved = link.flatMap { executor.resolveLink($0) ?? ($0 as? String) ?? ($0 as? LoomMarkdownLink)?.target }
        let title = link.map { executor.localizeLinkCopy(executor.makeLinkType(($0, request.linkText ?? ""))) } ?? localizedString("Text.Copy")
        let copy = ContextMenuItem(title, handler: {
            guard !request.selectionOnly || request.selectionRange != nil else { return }
            if let resolved {
                LoomView.copyPlainText(resolved)
            } else if let attributed, copyAttributed?(attributed) == true {
                return
            } else {
                LoomView.copyTextToPasteboard(text)
            }
        }, itemImage: TextView.context_copy_animation)
        var items = [copy]
        if !request.selectionOnly, resolved == nil, let window = window as? Window, let translate = executor.translate?(text, window) {
            items.append(translate)
        }
        return items
    }

    func showTextMenu(_ request: LoomTextMenu, nativeLink: (Any) -> Any = { $0 }) {
        showMenu(textMenuItems(request, nativeLink: nativeLink))
    }

    @discardableResult
    static func copyTextToPasteboard(_ text: String) -> Bool {
        let executor = InputDataUIHooks.current?.globalLinkExecutor() ?? TextViewInteractions()
        if !executor.copyAttributedString(NSAttributedString(string: text)) {
            copyPlainText(text)
        }
        return true
    }

    static func copyPlainText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.declareTypes([.string], owner: nil)
        pb.setString(text, forType: .string)
    }
}
