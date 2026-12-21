import Cocoa
import InputDataUI
import InputView
import LoomCore
import LoomUI
import LoomAppKit; import Colors
import TelegramTheme
import TelegramUtils

enum PeerInfoEditActionKind: String {
    case row
    case standaloneFooter
    case gap
}

final class PeerInfoEditFooterItem: PeerInfoRowItem {
    enum Kind: String {
        case topicsFooter
        case discussionFooter
        case photoFooter
        case botFooter
        case notesFooter
        case aboutFooter
    }

    let kind: Kind
    let text: LoomMarkdown
    let linkValues: [String: Any]
    private let markdown: String
    private let ink: Value
    private var footer: LoomRecord = [:]

    init(_ size: NSSize, stableId: AnyHashable, kind: Kind, text: String, viewType: PeerInfoViewType,
         textColor: NSColor = theme.colors.listGrayText, linkAction: ((String) -> Void)? = nil) {
        self.kind = kind
        self.markdown = text
        self.ink = .string(PeerInfoLoomRowsItem.hex(textColor))
        self.text = LoomMarkdown.parse(text)
        var links: [String: Any] = [:]
        if let linkAction {
            for link in self.text.links {
                links[kind.rawValue + ":" + link.target] = LinkHooks.shared.callbackLink(link.target, linkAction)
            }
        }
        self.linkValues = links
        super.init(size, height: 0, stableId: stableId, viewType: viewType)
    }

    func selectionText(_ range: NSRange) -> ChatTextCopy? {
        guard let selected = ChatPlainTextValue(text.string).substring(range) else { return nil }
        let attributes = text.bold.compactMap { run -> ChatTextInputAttribute? in
            guard let part = run.intersection(range), part.length > 0 else { return nil }
            return .bold((part.location - range.location) ..< (NSMaxRange(part) - range.location))
        }
        return ChatTextCopy(text: selected, attributes: attributes)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let inner = viewType.innerInset
        footer = PeerInfoStructure.record("editorFooter", [
            "kind": .string(kind.rawValue), "markdown": .string(markdown), "ink": ink, "width": .double(blockWidth),
            "left": .double(inner.left), "right": .double(inner.right), "top": .double(inner.top), "bottom": .double(inner.bottom), "stacked": .bool(LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") == 1)
        ])
        _height = footer.dimension("height")
        return result
    }

    override var accessibilityLabel: String? {
        let label = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? nil : label
    }

    private var onlyLink: Any? {
        guard text.links.count == 1, let link = text.links.first else { return nil }
        let whole = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let part = (text.string as NSString).substring(with: link.range).trimmingCharacters(in: .whitespacesAndNewlines)
        return !whole.isEmpty && whole == part ? linkValues[kind.rawValue + ":" + link.target] : nil
    }

    override var accessibilityRole: NSAccessibility.Role? {
        if onlyLink != nil { return .link }
        return linkValues.isEmpty ? .staticText : nil
    }

    override var accessibilityIncludesChildren: Bool { !linkValues.isEmpty && onlyLink == nil }

    override func accessibilityPerformPress() -> Bool {
        guard let onlyLink else { return super.accessibilityPerformPress() }
        LinkHooks.shared.globalLinkExecutor().processURL(onlyLink)
        return true
    }

    func record(index: Int, text: PeerInfoProfileRowText) -> Value {
        text.trackFooter(self)
        var record = footer
        record["id"] = .string("a\(index)")
        record["kind"] = "footer"
        record["index"] = .int(index)
        record["exposesLinks"] = .bool(accessibilityIncludesChildren)
        return .record(record)
    }
}

enum PeerInfoEditActionRecords {
    static func cards(_ cards: [PeerInfoEditCard], models: [PeerInfoRowItem], peerText: PeerInfoProfileRowText) -> [Int: [Value]] {
        var result: [Int: [Value]] = [:]
        for (index, card) in cards.enumerated() {
            guard let range = card.rowRange else { continue }
            result[index] = records(models, range: range, peerText: peerText)
        }
        return result
    }

    static func records(_ models: [PeerInfoRowItem], range: Range<Int>, peerText: PeerInfoProfileRowText) -> [Value] {
        range.compactMap { index -> Value? in
            guard models.indices.contains(index) else { return nil }
            let model = models[index]
            if let footer = model as? PeerInfoEditFooterItem {
                return footer.record(index: index, text: peerText)
            }
            if let row = model as? PeerInfoActionRowItem {
                var values = actionRecord(row, index: index)
                values["position"] = model.viewType.documentPosition
                values["lineHeight"] = .double(CGFloat.borderSize)
                values["lineColor"] = .string(PeerInfoLoomRowsItem.hex(model.customTheme?.borderColor ?? theme.colors.border))
                return .record(values)
            }
            return .record(["id": .string("a\(index)"), "kind": "gap", "index": .int(index), "height": .double(Double(model.height))])
        }
    }

    private static func actionRecord(_ row: PeerInfoActionRowItem, index: Int) -> LoomRecord {
        let width = row.blockWidth
        let inner = row.viewType.innerInset
        var values: LoomRecord = [
            "id": .string("a\(index)"), "kind": "action", "index": .int(index), "height": .double(row.height),
            "name": .string(row.name), "nameSize": .double(NSFont.normal(.title).pointSize), "editor": row.profileRole["editor"] ?? .null,
            "nameInk": .string(PeerInfoLoomRowsItem.hex(row.enabled ? row.nameColor : theme.colors.grayText)),
            "layoutWidth": .double(width), "outerInset": .double(row.inset.left),
            "leftInset": .double(inner.left), "rightInset": .double(inner.right), "topInset": .double(inner.top),
        ]
        values["enabled"] = .bool(row.enabled)
        if let palette = row.customTheme {
            values["highlight"] = .string(PeerInfoLoomRowsItem.hex(palette.highlightColor))
            values["transparentHighlight"] = .bool(palette.highlightColor.alphaComponent == 0)
        }
        if let peer = row.avatarPeer {
            values["peerStyle"] = row.profileRole["peerStyle"]
            values["peerId"] = .string(String(peer.id.toInt64()))
            values["tableWidth"] = .double(row.width)
            values["outerWidth"] = .double(row.inset.left + row.inset.right)
            values["scam"] = .bool(peer.isScam)
            values["fake"] = .bool(peer.isFake)
            values["verified"] = .bool(peer.isVerified || peer.verificationIconFileId != nil)
        }
        if let level = row.boostLevelBadge {
            values["boostLevel"] = .int(level)
        }
        let grayText = row.customTheme?.grayTextColor ?? theme.colors.grayText
        switch row.type {
        case .next, .nextContext, .nextCount:
            values["arrowInk"] = .string(PeerInfoLoomRowsItem.hex(grayText))
        case let .colorSwatches(colors):
            values["swatches"] = colors
        case let .badge(text, color):
            values["countText"] = .string(text)
            values["lightness"] = .double(Double(color.lightness))
            values["countFill"] = .string(PeerInfoLoomRowsItem.hex(color))
        case let .switchable(on):
            values["toggle"] = .record(["on": .bool(on), "enabled": .bool(row.enabled)])
        case .loading: values["loading"] = .record([:])
        default: break
        }
        switch row.type {
        case let .context(text), let .nextContext(text):
            if case .context = row.type { values["contextOnly"] = .bool(true) }
            if !text.isEmpty {
                values["detail"] = .string(text)
                values["detailInk"] = .string(PeerInfoLoomRowsItem.hex(grayText))
                let fill = row.customTheme?.backgroundColor ?? theme.colors.background
                if fill.alphaComponent > 0 { values["detailFill"] = .string(PeerInfoLoomRowsItem.hex(fill)) }
            }
        default: break
        }
        return values
    }
}
