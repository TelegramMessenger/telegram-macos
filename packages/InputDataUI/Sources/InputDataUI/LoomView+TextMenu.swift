import Foundation
import LoomCore
import PlatformServices; import Colors
import TelegramUtils
import LoomUI

public extension LoomMenuHost {
    static func textItems(_ handler: String, facts: [String: Value], pick: @escaping (String) -> Void) -> [ContextMenuItem] {
        items("ui.text.menu", bundle: .module, data: .record(LoomRecord(facts)), handler: handler) { pick($0.text) }
    }

    static func copyItems(linkTitle: String?, resolved: Bool, selectionOnly: Bool = false, translation: ContextMenuItem?, copy: @escaping () -> Void) -> [ContextMenuItem] {
        let data: Value = .record(["linkTitle": linkTitle.map(Value.string) ?? .null, "resolved": .bool(resolved),
                                   "selectionOnly": .bool(selectionOnly), "translate": .bool(translation != nil)])
        return items("ui.text.menu", bundle: .module, data: data, handler: "copy", custom: { $0["custom"]?.text == "translate" ? [translation].compactMap { $0 } : [] }) {
            if $0.text == "copy" { copy() }
        }
    }
}

public extension TextViewFormattedDateData {
    static let menuDocument = "ui.text.menu"
    func menuData(remind: Bool = true) -> [String: Value] { ["kind": .string("date"), "fullDate": .string(fullDate), "remind": .bool(remind)] }

    func contextMenuItems(remind: Bool = true) -> [ContextMenuItem] {
        menuPick.map { LoomMenuHost.textItems("date", facts: menuData(remind: remind), pick: $0) } ?? []
    }
}

public extension LoomView {
    func showTextMenu(_ request: LoomTextMenu, nativeLink: (Any) -> Any = { $0 }) {
        guard let event = request.event.platformEvent else { return }
        let executor = LinkHooks.executor
        let (text, attributed, copyAttributed) = (request.text, request.attributedText, copyAttributedText)
        let link = request.linkValue.map(nativeLink)
        let resolved = link.flatMap { executor?.resolveLink($0) ?? ($0 as? String) ?? ($0 as? LoomMarkdownLink)?.target }
        let title = link.map { executor?.copyTitle(of: $0, text: request.linkText ?? "") ?? localizedString("Text.Copy") }
        let translate = !request.selectionOnly && resolved == nil ? (window as? HandlerWindow).flatMap { executor?.translation?(text, $0) } : nil
        let facts: [String: Value] = ["kind": .string("copy"), "linkTitle": title.map(Value.string) ?? .null, "resolved": .bool(resolved != nil),
                                      "selectionOnly": .bool(request.selectionOnly), "translate": .bool(translate != nil)]
        LoomMenuHost.show(TextViewFormattedDateData.menuDocument, bundle: .module, data: facts, event: event, for: self) { id in
            if id == "translate" { translate?() }
            guard id == "copy", !request.selectionOnly || request.selectionRange != nil else { return }
            if let resolved { LoomView.copyPlainText(resolved) }
            else if let attributed, copyAttributed?(attributed) == true { return }
            else { LoomView.copyTextToPasteboard(text) }
        }
    }

    @discardableResult
    static func copyTextToPasteboard(_ text: String) -> Bool {
        if LinkHooks.executor?.copyAttributedString(NSAttributedString(string: text)) != true { copyPlainText(text) }
        return true
    }

    static func copyPlainText(_ text: String) {
        let pb = Platform.current.pasteboard
        pb.clearContents()
        pb.declareTypes([.string])
        pb.setString(text, forType: .string)
    }
}
