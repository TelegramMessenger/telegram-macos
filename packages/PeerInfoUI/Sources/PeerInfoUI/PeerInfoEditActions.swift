import ChatCore; import PlatformServices
import Foundation; import PeerInfoLayout
import InputDataUI
import InputView
import LoomApp
import TelegramCore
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
    let linkValues: [String: Any]
    private let markdown: String, text: LoomRecord
    private var footer: LoomRecord = [:]

    init(_ size: CGSize, stableId: AnyHashable, kind: Kind, text: String, viewType: PeerInfoViewType, linkAction: ((String) -> Void)? = nil) {
        self.kind = kind
        self.markdown = text
        self.text = PeerInfoStructure.record("footerText", ["kind": .string(kind.rawValue), "markdown": .string(text)])
        var links: [String: Any] = [:]
        if let linkAction {
            for target in self.text["links"]?.asList?.compactMap(\.asString) ?? [] {
                links[kind.rawValue + ":" + target] = inAppLink.callback(target, linkAction)
            }
        }
        self.linkValues = links
        super.init(size, height: 0, stableId: stableId, viewType: viewType, cardLayout: PeerInfoCardAppearance.cardLayout)
    }

    var plain: String { text["plain"]?.asString ?? "" }

    func selectionText(_ range: NSRange?) -> ChatTextCopy? {
        guard let range, range.location >= 0, range.length > 0, range.length <= plain.utf16.count - range.location,
              let selected = ChatPlainTextValue(plain).substring(range) else { return nil }
        let bold = text["bold"]?.asList?.compactMap { run in
            run.asList.flatMap { ends in ends[0].asInt.flatMap { start in ends[1].asInt.map { NSRange(location: start, length: $0) } } }
        } ?? []
        let attributes = PeerInfoRowMetrics.boldSelectionRanges(boldRuns: bold, in: range).map(ChatTextInputAttribute.bold)
        return ChatTextCopy(text: selected, attributes: attributes)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let inner = viewType.innerInset
        footer = PeerInfoStructure.record("editorFooter", [
            "kind": .string(kind.rawValue), "markdown": .string(markdown), "width": .double(blockWidth),
            "left": .double(inner.left), "right": .double(inner.right), "top": .double(inner.top), "bottom": .double(inner.bottom), "stacked": .bool(LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") == 1)
        ])
        _height = footer.dimension("height")
        return result
    }

    private var onlyLink: Any? { text["wholeLink"] == .bool(true) ? linkValues.values.first : nil }

    var exposesLinks: Bool { !linkValues.isEmpty && onlyLink == nil }

    func openOnlyLink() { if let onlyLink { LinkHooks.openLink(onlyLink) } }

    func record(index: Int) -> Value {
        var record = footer
        record["id"] = .string("a\(index)")
        record["kind"] = "footer"
        record["index"] = .int(index)
        record["exposesLinks"] = .bool(exposesLinks)
        record["wholeLink"] = .bool(onlyLink != nil)
        record["plain"] = .string(plain)
        return .record(record)
    }
}

extension PeerInfoRowItem {
    func editRecord(index: Int) -> Value {
        if let row = self as? PeerInfoActionRowItem {
            var values = row.record(id: "a\(index)", index: index, kind: "action")
            values["editor"] = row.profileRole["editor"]
            values["peerStyle"] = row.profileRole["peerStyle"]
            if let peer = row.avatarPeer?._asPeer() {
                values = values.merging(["peerId": .string(String(peer.id.toInt64())), "tableWidth": .double(row.width),
                                         "scam": .bool(peer.isScam), "fake": .bool(peer.isFake), "verified": .bool(peer.isVerified || peer.verificationIconFileId != nil)] as LoomRecord)
            }
            return .record(values)
        }
        return .record(record(id: "a\(index)", index: index, kind: "gap"))
    }
}
