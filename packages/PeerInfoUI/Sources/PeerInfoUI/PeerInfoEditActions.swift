import ChatCore; import PlatformServices
import Foundation; import PeerInfoLayout
import InputDataUI
import InputView
import LoomCore
import LoomUI
import Colors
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

    init(_ size: CGSize, stableId: AnyHashable, kind: Kind, text: String, viewType: PeerInfoViewType,
         textColor: PlatformColor = theme.colors.listGrayText, linkAction: ((String) -> Void)? = nil) {
        self.kind = kind
        self.markdown = text
        self.ink = .string(PeerInfoLoomRowsItem.hex(textColor))
        self.text = LoomMarkdown.parse(text)
        var links: [String: Any] = [:]
        if let linkAction {
            for link in self.text.links {
                links[kind.rawValue + ":" + link.target] = inAppLink.callback(link.target, linkAction)
            }
        }
        self.linkValues = links
        super.init(size, height: 0, stableId: stableId, viewType: viewType)
    }

    func selectionText(_ range: NSRange) -> ChatTextCopy? {
        guard let selected = ChatPlainTextValue(text.string).substring(range) else { return nil }
        let attributes = PeerInfoRowMetrics.boldSelectionRanges(boldRuns: text.bold, in: range).map(ChatTextInputAttribute.bold)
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
        return PeerInfoRowMetrics.isSingleWholeLink(text: text.string, links: [link.range]) ? linkValues[kind.rawValue + ":" + link.target] : nil
    }

    override var accessibilityRole: PlatformAccessibilityRole? {
        onlyLink != nil ? .link : linkValues.isEmpty ? .staticText : nil
    }

    override var accessibilityIncludesChildren: Bool { !linkValues.isEmpty && onlyLink == nil }

    override func accessibilityPerformPress() -> Bool {
        guard let onlyLink else { return super.accessibilityPerformPress() }
        LinkHooks.openLink(onlyLink)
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
                var values = row.record(id: "a\(index)", index: index)
                let red = theme.colors.redUI
                values["editor"] = row.profileRole["editor"]
                values["peerStyle"] = row.profileRole["peerStyle"]
                values["lineHeight"] = .double(CGFloat.borderSize)
                values["lineColor"] = .string(PeerInfoLoomRowsItem.hex(row.customTheme?.borderColor ?? theme.colors.border))
                values["disabledInk"] = .string(PeerInfoLoomRowsItem.hex(theme.colors.grayText))
                if row.role["badge"] != nil { values["badgeFill"] = .string(PeerInfoLoomRowsItem.hex(red)); values["badgeInk"] = .string(PeerInfoLoomRowsItem.hex(red.readableInk)) }
                if let highlight = row.customTheme?.highlightColor {
                    values["highlight"] = .string(PeerInfoLoomRowsItem.hex(highlight))
                    values["transparentHighlight"] = .bool(highlight.alphaComponent == 0)
                }
                if let peer = row.avatarPeer {
                    values = values.merging(["peerId": .string(String(peer.id.toInt64())), "tableWidth": .double(row.width), "outerWidth": .double(row.inset.left + row.inset.right),
                                             "scam": .bool(peer.isScam), "fake": .bool(peer.isFake), "verified": .bool(peer.isVerified || peer.verificationIconFileId != nil)] as LoomRecord)
                }
                return .record(values)
            }
            return .record(["id": .string("a\(index)"), "kind": "gap", "index": .int(index), "height": .double(Double(model.height))])
        }
    }
}
