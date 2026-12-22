import Foundation; import PlatformServices
import HostedRows
import LoomAppKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import InputView
import LoomCore
import LoomUI
import InlineStickerLayer

final class PeerInfoLoomRowsItem: PeerInfoRowItem {
    let rows: [PeerInfoRowItem]
    let containsSectionText: Bool
    let legacyActionIds: [Int]
    let identicons: [Int: SecretChatKeyFingerprint]
    let hoursRow: PeerInfoHoursRowItem?
    let birthdayRow: TextAndLabelItem?
    let communityRow: CommunityInfoRowItem?
    let locationIndex: Int?
    var infoRows: [TextAndLabelItem] { rows.compactMap { $0 as? TextAndLabelItem } }
    var sectionTextRows: [PeerInfoSectionTextItem] { rows.compactMap { $0 as? PeerInfoSectionTextItem } }
    let context: any AccountContextProtocol
    private(set) var appearance: PeerInfoCardAppearance?
    let onExpand: (AnyHashable) -> Void

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, rows: [PeerInfoRowItem], legacyActionIds: [Int] = [], identicons: [Int: SecretChatKeyFingerprint] = [:], onExpand: @escaping (AnyHashable) -> Void = { _ in }) {
        self.onExpand = onExpand
        self.rows = rows
        self.containsSectionText = rows.contains { $0.viewType == .textTopItem || $0.viewType == .textBottomItem }
        self.legacyActionIds = legacyActionIds
        self.identicons = identicons
        self.hoursRow = rows.lazy.compactMap { $0 as? PeerInfoHoursRowItem }.first
        self.birthdayRow = rows.lazy.compactMap { $0 as? TextAndLabelItem }.first(where: \.usesBirthdayTextSystem)
        self.communityRow = rows.lazy.compactMap { $0 as? CommunityInfoRowItem }.first
        self.locationIndex = rows.firstIndex { $0 is PeerInfoLocationRowItem }
        self.context = context
        super.init(initialSize, height: 0, stableId: stableId, viewType: .singleItem, inset: PlatformEdgeInsets())
        initialized = true
        PeerInfoCardAppearance.applyCardLayout(to: self)
        if measuredWidth == nil {
            _ = makeSize(initialSize.width)
        }
        if !Thread.isMainThread {
            _ = try? PeerInfoLoomRowsItem.source.bundledDocument()
        }
        communityRow?.onUpdate = { [weak self] in
            guard let self else { return }
            self.cachedRecord = nil
            self.scrollHost?.peerInfoReload(row: self.index, animated: false)
        }
    }

    static let source = LoomScreenSource.bundled(id: "peer.info.rows", bundle: .module)

    var containsHours: Bool { hoursRow != nil }
    var containsCommunity: Bool { communityRow != nil }
    var containsInfoText: Bool { rows.contains { $0 is TextAndLabelItem || $0 is PeerInfoActionRowItem || $0 is UnofficialWarningItem } }

    var pageKey: String? {
        didSet {
            if pageKey != oldValue { cachedRecord = nil }
        }
    }

    var keyPrefix: String { pageKey ?? "" }

    func localRowId(_ index: Int) -> String {
        keyPrefix + "r\(index)"
    }

    func textID(_ row: TextAndLabelItem, index: Int) -> String {
        row.usesBirthdayTextSystem ? "birthday:value" : "value:" + localRowId(index)
    }

    func pageLink(_ value: String) -> String {
        guard !keyPrefix.isEmpty, value.hasPrefix(keyPrefix) else { return value }
        return String(value.dropFirst(keyPrefix.count))
    }

    func copySelection(in view: LoomView, range: NSRange, text: String) -> Bool {
        for (index, model) in rows.enumerated() {
            if let row = model as? TextAndLabelItem, let element = view.element(id: textID(row, index: index)), view.hasTextSelection(in: element) {
                return row.copySelection(range, matching: text)
            }
            if let section = model as? PeerInfoSectionTextItem, let element = view.element(id: "section-text:\(keyPrefix)\(index)"),
               view.hasTextSelection(in: element), let copy = section.text.selection(range) {
                copyToClipboard(copy.state)
                return true
            }
        }
        return false
    }

    var needsLiveRecord: Bool {
        containsCommunity || personalChannelRow != nil || locationRow != nil || containsHours || warningRow != nil
            || containsSectionText
    }

    var warningRow: UnofficialWarningItem? {
        rows.lazy.compactMap { $0 as? UnofficialWarningItem }.first
    }

    var locationRow: PeerInfoLocationRowItem? {
        locationIndex.flatMap { rows[$0] as? PeerInfoLocationRowItem }
    }

    var locationAddressID: String? {
        locationIndex.map { "address:" + localRowId($0) }
    }

    var inlineStickerTexts: [[PeerInfoTextSegment]] {
        let verification = sectionTextRows.first { $0.profileRole["verification"] == .bool(true) }?.text.segments
        return infoRows.map(\.displayedValue.segments) + [verification].compactMap { $0 }
    }

    var personalChannelEmoji: (items: [InlineStickerItem], color: PlatformColor) {
        (personalChannelRow?.previewEmoji ?? [], Self.personalChannelPreviewColor(appearance))
    }

    var personalChannelRow: PersonalChannelRowItem? {
        rows.lazy.compactMap { $0 as? PersonalChannelRowItem }.first
    }

    var acceptsLoomFocus: Bool {
        warningRow == nil && personalChannelRow == nil
    }

    var takesAppearance: Bool {
        guard !rows.contains(where: { $0.profileRole["kind"] == .string("topicAddress") }) else { return false }
        return legacyActionIds.isEmpty || rows.allSatisfy { $0 is PersonalChannelRowItem || $0 is UnofficialWarningItem }
    }

    var avatarPeer: Peer? {
        communityRow?.peer ?? rows.lazy.compactMap { ($0 as? PersonalChannelRowItem)?.peer._asPeer() }.first
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        guard initialized else { return result }
        if cachedRecord != nil, measuredWidth == width, measuredBlockWidth == blockWidth {
            return result
        }
        for row in rows where row.oldWidth != width {
            _ = row.makeSize(width, oldWidth: oldWidth)
        }
        measuredWidth = width
        measuredBlockWidth = blockWidth
        cachedRecord = !Thread.isMainThread && !needsLiveRecord ? makeRecord() : nil
        return result
    }

    private var cachedRecord: Value?
    private var initialized = false
    private var measuredWidth: CGFloat?
    private var measuredBlockWidth: CGFloat?

    func record() -> Value {
        if let cachedRecord { return cachedRecord }
        let record = makeRecord()
        cachedRecord = record
        return record
    }

    func record(profileText: PeerInfoProfileRowText, scale: CGFloat) -> Value {
        if needsLiveRecord {
            return makeRecord(profileText: profileText, scale: scale)
        }
        profileText.reset()
        return record()
    }

    override var height: CGFloat {
        rows.reduce(0) { $0 + $1.height }
    }

    private var nativeAccessibilityRow: PeerInfoRowItem? {
        warningRow as PeerInfoRowItem? ?? personalChannelRow
    }

    override var accessibilityLabel: String? {
        nativeAccessibilityRow?.accessibilityLabel ?? super.accessibilityLabel
    }

    override var accessibilityRole: PlatformAccessibilityRole? {
        nativeAccessibilityRow?.accessibilityRole ?? super.accessibilityRole
    }

    override var accessibilityValue: String? {
        nativeAccessibilityRow?.accessibilityValue ?? super.accessibilityValue
    }

    override var accessibilityIncludesChildren: Bool {
        nativeAccessibilityRow == nil && super.accessibilityIncludesChildren
    }

    override func accessibilityPerformPress() -> Bool {
        nativeAccessibilityRow?.accessibilityPerformPress() ?? super.accessibilityPerformPress()
    }

    override var instantlyResize: Bool {
        true
    }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        guard let hoursRow, let previous = previous as? PeerInfoLoomRowsItem, let previousHours = previous.hoursRow else { return nil }
        return hoursRow.resizeAnchor(previous: previousHours)
    }

    func rowIndex(atY y: CGFloat) -> Int? {
        var top: CGFloat = 0
        for (index, row) in rows.enumerated() {
            let bottom = top + row.height
            if y >= top && y < bottom { return index }
            top = bottom
        }
        return nil
    }

    func isBirthdayRow(atY y: CGFloat) -> Bool {
        guard let birthdayRow, let index = rowIndex(atY: y) else { return false }
        return rows[index] === birthdayRow
    }

    func usesInlineMenu(atY y: CGFloat) -> Bool {
        guard let index = rowIndex(atY: y) else { return false }
        return rows[index] is PeerInfoSectionTextItem || rows[index] is PeerInfoLocationRowItem
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        guard let index = rowIndex(atY: location.y) else { return .single([]) }
        let items = rows[index].menuItems(in: location)
        let copiesPlainText = (rows[index] as? TextAndLabelItem).map { $0.canCopy && $0._copyToClipboard == nil } == true
        guard copiesPlainText else { return items }
        return items |> map { [weak self] items in
            if let copy = items.first, let handler = copy.handler {
                copy.handler = { [weak self] in
                    handler()
                    if let window = self?.scrollHost?.window as? Window {
                        LoomAppUI.toast(L.share.linkCopied, for: window)
                    }
                }
            }
            return items
        }
    }

    func adoptDocumentHeights(from previous: PeerInfoLoomRowsItem) {
        let heights = Dictionary(previous.rows.map { ($0.stableId, $0.documentHeight) }, uniquingKeysWith: { first, _ in first })
        for row in rows where row.documentHeight == 0 {
            row.documentHeight = heights[row.stableId] ?? 0
        }
    }

    func readDocumentHeights(_ element: (String) -> Element?) -> Bool {
        var changed = false
        for (index, row) in rows.enumerated() {
            guard row is TextAndLabelItem || row is PeerInfoLocationRowItem || row is PeerInfoActionRowItem || row is UnofficialWarningItem,
                  let frame = element(row is PeerInfoActionRowItem || row is UnofficialWarningItem ? rowId(at: index) : localRowId(index))?.frame,
                  frame.height > 0, row.documentHeight != frame.height else { continue }
            row.documentHeight = frame.height
            changed = true
        }
        return changed
    }

    func setAppearance(_ appearance: PeerInfoCardAppearance?) -> Bool {
        guard takesAppearance, self.appearance != appearance else { return false }
        self.appearance = appearance
        infoRows.forEach { $0.updateProfileText(appearance) }
        sectionTextRows.forEach { $0.updateProfileText(appearance) }
        cachedRecord = nil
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
            cachedRecord = nil
            if let table = scrollHost {
                table.peerInfoReload(row: self.index, animated: true)
            }
            return
        }
        guard let target = linkTarget(value) else { return }
        if let date = target.value as? TextViewFormattedDateData {
            guard let control, let event = Platform.current.input.nativeEvent else { return }
            let items = date.contextMenuItems()
            guard !items.isEmpty else { return }
            LoomMenuHost.present(items, event: event, for: control)
        } else if let row = rows[target.row] as? TextAndLabelItem {
            row.openLink(target.value)
        } else if rows[target.row] is PeerInfoSectionTextItem {
            LinkHooks.shared.globalLinkExecutor().processURL(target.value)
        }
    }

    func button(_ index: Int, kind: String, control: PlatformHost?) {
        guard rows.indices.contains(index) else { return }
        let model = rows[index]
        if kind.hasPrefix("code:"), let block = Int(kind.dropFirst("code:".count)) {
            guard let window = control?.hostWindow as? Window else { return }
            (model as? PeerInfoSectionTextItem)?.copyCode(block, interactions: LinkHooks.shared.globalLinkExecutor(), in: window)
            (model as? TextAndLabelItem)?.copyCode(block, in: window)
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
            } else if rows[index].enabled {
                rows[index].action()
            } else {
                (rows[index] as? PeerInfoActionRowItem)?.disabledAction?()
            }
            return
        }
        guard let row = rows[index] as? TextAndLabelItem else { return }
        switch kind {
        case "launch":
            row.launchApp?()
        case "menu":
            if row.profileRole["kind"] != nil, row.canCopy,
               let event = (control as? LoomView)?.menuEvent ?? Platform.current.input.nativeEvent {
                scrollHost?.peerInfoShowMenu(for: self, event: event)
            }
        case "qr":
            if let anchor = (control as? LoomPresentationHost) ?? (control as? LoomView)?.popoverAnchor(id: "qr:" + rowId(at: index)) {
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
