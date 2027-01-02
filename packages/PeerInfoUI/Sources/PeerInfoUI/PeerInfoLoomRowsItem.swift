import Foundation; import PlatformServices
import HostedRows
import TelegramCore
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import InputView
import LoomCore
import LoomUI
import InlineText

final class PeerInfoLoomRowsItem: PeerInfoRowItem {
    let rows: [PeerInfoRowItem]
    let legacyActionIds: [Int]
    let hoursRow: PeerInfoHoursRowItem?
    let communityRow: CommunityInfoRowItem?
    let locationRow: PeerInfoLocationRowItem?
    let context: any AccountContextProtocol
    private(set) var appearance: PeerInfoCardAppearance?
    let onExpand: (AnyHashable) -> Void

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, rows: [PeerInfoRowItem], legacyActionIds: [Int] = [], onExpand: @escaping (AnyHashable) -> Void = { _ in }) {
        self.onExpand = onExpand
        self.rows = rows
        self.legacyActionIds = legacyActionIds
        self.hoursRow = rows.lazy.compactMap { $0 as? PeerInfoHoursRowItem }.first
        self.communityRow = rows.lazy.compactMap { $0 as? CommunityInfoRowItem }.first
        self.locationRow = rows.lazy.compactMap { $0 as? PeerInfoLocationRowItem }.first
        self.context = context
        super.init(initialSize, height: 0, stableId: stableId, viewType: .singleItem, cardLayout: PeerInfoCardAppearance.cardLayout, inset: PlatformEdgeInsets())
        communityRow?.onUpdate = { [weak self] in
            guard let self else { return }
            self.scrollHost?.peerInfoReload(row: self.index, animated: false)
        }
    }

    static let source = LoomScreenSource.bundled(id: "peer.info.rows", bundle: .module)

    var containsHours: Bool { hoursRow != nil }
    var containsCommunity: Bool { communityRow != nil }
    var containsInfoText: Bool { rows.contains { $0 is TextAndLabelItem || $0 is PeerInfoActionRowItem || $0 is UnofficialWarningItem || $0 is PeerInfoSectionTextItem } }

    var pageKey: String?

    var keyPrefix: String { pageKey ?? "" }

    func localRowId(_ index: Int) -> String {
        keyPrefix + "r\(index)"
    }

    func elementId(at index: Int) -> String {
        rows[index] is TextAndLabelItem || rows[index] is PeerInfoLocationRowItem ? localRowId(index) : rowId(at: index)
    }

    func textID(_ row: TextAndLabelItem, index: Int) -> String {
        row.usesBirthdayTextSystem ? "birthday:value" : "value:" + localRowId(index)
    }

    func pageLink(_ value: String) -> String {
        guard !keyPrefix.isEmpty, value.hasPrefix(keyPrefix) else { return value }
        return String(value.dropFirst(keyPrefix.count))
    }

    func copySelection(in id: String, range: NSRange, text: String) -> Bool {
        for (index, model) in rows.enumerated() {
            if let row = model as? TextAndLabelItem, id == textID(row, index: index) {
                return row.copySelection(range, matching: text)
            }
            if let section = model as? PeerInfoSectionTextItem, id == "section-text:\(keyPrefix)\(index)", let copy = section.text.selection(range) {
                copyToClipboard(copy.state)
                return true
            }
        }
        return false
    }

    var inlineStickerTexts: [[PeerInfoTextSegment]] {
        rows.compactMap { ($0 as? TextAndLabelItem)?.displayedValue.segments }
            + rows.compactMap { ($0 as? PeerInfoSectionTextItem)?.text.segments }
    }

    var personalChannelEmoji: (items: [InlineStickerItem], color: PlatformColor) {
        (personalChannelRow?.previewEmoji ?? [], appearance?.label ?? theme.colors.grayText)
    }

    var personalChannelRow: PersonalChannelRowItem? {
        rows.lazy.compactMap { $0 as? PersonalChannelRowItem }.first
    }

    var takesAppearance: Bool {
        guard !rows.contains(where: { $0.profileRole["kind"] == .string("topicAddress") }) else { return false }
        return legacyActionIds.isEmpty || rows.allSatisfy { $0 is PersonalChannelRowItem || $0 is UnofficialWarningItem }
    }

    var avatarPeer: EnginePeer? {
        communityRow?.peer ?? personalChannelRow?.peer
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        for row in rows where row.oldWidth != width {
            _ = row.makeSize(width, oldWidth: oldWidth)
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    override var height: CGFloat {
        rows.reduce(0) { $0 + $1.height }
    }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        guard let hoursRow, let previous = previous as? PeerInfoLoomRowsItem, let previousHours = previous.hoursRow else { return nil }
        return hoursRow.resizeAnchor(previous: previousHours)
    }

    func adoptDocumentHeights(from previous: PeerInfoLoomRowsItem) {
        let heights = Dictionary(previous.rows.map { ($0.stableId, $0.documentHeight) }, uniquingKeysWith: { first, _ in first })
        for row in rows where row.documentHeight == 0 {
            row.documentHeight = heights[row.stableId] ?? 0
        }
    }

    func readDocumentHeights(_ rowFrame: (String) -> CGRect?) -> Bool {
        var changed = false
        for (index, row) in rows.enumerated() {
            guard row is TextAndLabelItem || row is PeerInfoLocationRowItem || row is PeerInfoActionRowItem || row is UnofficialWarningItem || row is PeerInfoSectionTextItem,
                  let frame = rowFrame(elementId(at: index)), frame.height > 0, row.documentHeight != frame.height else { continue }
            row.documentHeight = frame.height
            changed = true
        }
        return changed
    }

    func setAppearance(_ appearance: PeerInfoCardAppearance?) -> Bool {
        guard takesAppearance, self.appearance != appearance else { return false }
        self.appearance = appearance
        for row in rows {
            if let text = row as? TextAndLabelItem {
                text.updateProfileText(appearance)
            } else if let section = row as? PeerInfoSectionTextItem {
                section.updateProfileText(appearance)
            }
        }
        return true
    }

    var links: [[Any]] = []

    private func linkTarget(_ value: String) -> (row: Int, value: Any)? {
        let parts = pageLink(value).split(separator: ":")
        guard parts.count == 2, let row = Int(parts[0]), let link = Int(parts[1]),
              links.indices.contains(row), links[row].indices.contains(link) else { return nil }
        return (row, links[row][link])
    }

    func linkValue(_ value: String) -> Any? {
        linkTarget(value)?.value
    }

    func link(_ value: String, control: PlatformHost?) {
        let value = pageLink(value)
        if value.hasPrefix("more:"), let index = Int(value.dropFirst(5)), rows.indices.contains(index), let row = rows[index] as? TextAndLabelItem {
            onExpand(row.stableId)
            row.expanded = true
            if let table = scrollHost {
                table.peerInfoReload(row: self.index, animated: true)
            }
            return
        }
        guard let target = linkTarget(value) else { return }
        if let date = target.value as? TextViewFormattedDateData {
            guard let control, let event = Platform.current.input.currentEvent else { return }
            let items = date.contextMenuItems(remind: false)
            guard !items.isEmpty else { return }
            LoomMenuHost.present(items, event: event, for: control)
        } else if let row = rows[target.row] as? TextAndLabelItem {
            row.openLink(target.value)
        } else if rows[target.row] is PeerInfoSectionTextItem {
            LinkHooks.openLink(target.value)
        }
    }

    func button(_ index: Int, kind: String, control: PlatformHost?) {
        guard rows.indices.contains(index) else { return }
        let model = rows[index]
        if kind.hasPrefix("code:"), let block = Int(kind.dropFirst("code:".count)) {
            guard let window = control?.hostWindow else { return }
            if let row = model as? TextAndLabelItem {
                row.displayedValue.copyCode(block, interactions: row.linkInteractions, in: window)
            } else {
                (model as? PeerInfoSectionTextItem)?.text.copyCode(block, interactions: LinkHooks.globalLinkExecutor(), in: window)
            }
            return
        }
        if kind == "menu" {
            guard let view = control as? any LoomPageView else { return }
            view.showMenu(model.menu(in: view.hostWindow), appearance: menuPresentation)
            return
        }
        guard model.viewType != .textTopItem, model.viewType != .textBottomItem else { return }
        if let hours = rows[index] as? PeerInfoHoursRowItem {
            switch kind {
            case "row": hours.action()
            case "zone" where hours.displayZoneText != nil: hours.toggleDisplayZoneTime()
            case "exitingZone": hours.toggleDisplayZoneTime()
            default: break
            }
            return
        }
        if kind == "inviteMember", model.enabled { (model as? PeerInfoActionRowItem)?.inviteMember?(); return }
        if kind == "row" {
            if let location = rows[index] as? PeerInfoLocationRowItem {
                location.action()
            } else if model.enabled || model is PeerInfoActionRowItem {
                model.action()
            }
            return
        }
        guard let row = rows[index] as? TextAndLabelItem else { return }
        switch kind {
        case "launch":
            row.launchApp?()
        case "qr":
            if let anchor = (control as? LoomPresentationHost) ?? (control as? any LoomPageView)?.popoverAnchor(id: "qr:" + rowId(at: index)) {
                row.qrCode?(anchor)
            }
        default:
            if let gift = row.gift {
                gift()
            } else {
                row._copyToClipboard?()
            }
        }
    }
}
