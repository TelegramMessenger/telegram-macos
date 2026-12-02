import Cocoa
import HostedRows
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import LoomUI
import Localization
import CommunityUI
import ShareUI

final class PeerInfoLoomRowsItem: PeerInfoRowItem {
    let rows: [PeerInfoRowItem]
    let cardRows: [PeerInfoRowItem]
    let legacyActionIds: [Int]
    let valueImageNames: [Int: String]
    let hoursRow: PeerInfoHoursRowItem?
    let birthdayRow: TextAndLabelItem?
    let communityRow: CommunityInfoRowItem?
    let locationIndex: Int?
    let addressOnlyIndex: Int?
    var infoRows: [TextAndLabelItem] { rows.compactMap { $0 as? TextAndLabelItem } }
    let context: any AccountContextProtocol
    let environment: LoomUIEnvironment
    let aboutIndex: Int?
    let notesIndex: Int?
    let verificationIndex: Int?
    let verificationId: Int?
    let peerIdIndex: Int?
    let topicAddressIndex: Int?
    private(set) var appearance: PeerInfoCardAppearance?
    let onExpand: (AnyHashable) -> Void

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, environment: LoomUIEnvironment, rows: [PeerInfoRowItem], aboutIndex: Int? = nil, notesIndex: Int? = nil, verificationIndex: Int? = nil, verificationId: Int? = nil, peerIdIndex: Int? = nil, topicAddressIndex: Int? = nil, legacyActionIds: [Int] = [], valueImageNames: [Int: String] = [:], onExpand: @escaping (AnyHashable) -> Void = { _ in }) {
        self.onExpand = onExpand
        self.rows = rows
        self.cardRows = rows.filter { $0.viewType != .textTopItem && $0.viewType != .textBottomItem }
        self.legacyActionIds = legacyActionIds
        self.valueImageNames = valueImageNames
        self.hoursRow = rows.lazy.compactMap { $0 as? PeerInfoHoursRowItem }.first
        self.birthdayRow = rows.lazy.compactMap { $0 as? TextAndLabelItem }.first(where: \.usesBirthdayTextSystem)
        self.communityRow = rows.lazy.compactMap { $0 as? CommunityInfoRowItem }.first
        self.locationIndex = rows.firstIndex { $0 is PeerInfoLocationRowItem }
        self.addressOnlyIndex = rows.firstIndex { $0 is PeerInfoAddressOnlyRowItem }
        self.context = context
        self.environment = environment
        self.aboutIndex = aboutIndex
        self.notesIndex = notesIndex
        self.verificationIndex = verificationIndex
        self.verificationId = verificationId
        self.peerIdIndex = peerIdIndex
        self.topicAddressIndex = topicAddressIndex
        super.init(initialSize, height: 0, stableId: stableId, viewType: .singleItem, inset: NSEdgeInsets())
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
    var containsInfoText: Bool { !infoRows.isEmpty }
    var containsSectionText: Bool { cardRows.count != rows.count }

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

    func infoRow(forTextID id: String?) -> TextAndLabelItem? {
        guard let id else { return nil }
        if id == "birthday:value" { return birthdayRow }
        let prefix = "value:" + keyPrefix + "r"
        guard id.hasPrefix(prefix), let index = Int(id.dropFirst(prefix.count)), rows.indices.contains(index) else { return nil }
        return rows[index] as? TextAndLabelItem
    }

    func moreID(_ index: Int) -> String {
        "more:" + localRowId(index)
    }

    func pageLink(_ value: String) -> String {
        guard !keyPrefix.isEmpty, value.hasPrefix(keyPrefix) else { return value }
        return String(value.dropFirst(keyPrefix.count))
    }

    func selectedInfoRow(in view: LoomView) -> TextAndLabelItem? {
        for (index, model) in rows.enumerated() {
            guard let row = model as? TextAndLabelItem,
                  let element = view.element(id: textID(row, index: index)),
                  view.hasTextSelection(in: element) else { continue }
            return row
        }
        return nil
    }

    var usesHostedRowText: Bool {
        containsCommunity || personalChannelRow != nil || locationRow != nil || containsHours || warningRow != nil
            || containsInfoText || containsSectionText || !actionTitles.isEmpty
    }

    var warningRow: UnofficialWarningItem? {
        rows.lazy.compactMap { $0 as? UnofficialWarningItem }.first
    }

    var locationRow: PeerInfoLocationRowItem? {
        locationIndex.flatMap { rows[$0] as? PeerInfoLocationRowItem }
    }

    var addressOnlyRow: PeerInfoAddressOnlyRowItem? {
        addressOnlyIndex.flatMap { self.addressOnlyRow(at: $0) }
    }

    var addressOnlyViewID: String? {
        addressOnlyIndex.map { "address-only-host:" + localRowId($0) }
    }

    func addressOnlyRow(at index: Int) -> PeerInfoAddressOnlyRowItem? {
        guard index == addressOnlyIndex else { return nil }
        return rows[index] as? PeerInfoAddressOnlyRowItem
    }

    func expandAddressOnlyRow(at index: Int) {
        guard let row = addressOnlyRow(at: index), row.hasMore else { return }
        onExpand(row.stableId)
        row.expand()
        cachedRecord = nil
        scrollHost?.peerInfoReload(row: self.index, animated: true)
    }

    var locationAddressID: String? {
        locationIndex.map { "address:" + localRowId($0) }
    }

    var inlineStickerTexts: [NSAttributedString] {
        let verification = verificationIndex.flatMap { (rows[$0] as? PeerInfoSectionTextItem)?.source }
        let channel = personalChannelRow.map { Self.personalChannelPreviewSource($0, ink: appearance) }
        return infoRows.map(\.displayedValueText) + [verification, channel].compactMap { $0 }
    }

    var personalChannelRow: PersonalChannelRowItem? {
        rows.lazy.compactMap { $0 as? PersonalChannelRowItem }.first
    }

    var acceptsLoomFocus: Bool {
        warningRow == nil && personalChannelRow == nil
    }

    var takesAppearance: Bool {
        guard topicAddressIndex == nil else { return false }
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
        for row in rows where remeasureRows || row.oldWidth != width {
            _ = row.makeSize(width, oldWidth: oldWidth)
        }
        remeasureRows = false
        measuredWidth = width
        measuredBlockWidth = blockWidth
        measureActionTitles()
        cachedRecord = !Thread.isMainThread && !usesHostedRowText ? makeRecord() : nil
        return result
    }

    private var cachedRecord: Value?
    private var remeasureRows = false
    private var initialized = false
    private var measuredWidth: CGFloat?
    private var measuredBlockWidth: CGFloat?
    var actionTitles: [Int: (source: NSAttributedString, width: CGFloat, layout: LoomHostTextLayout?)] = [:]

    private func measureActionTitles() {
        for (index, row) in rows.enumerated() {
            guard let row = row as? PeerInfoActionRowItem else { continue }
            let source = PeerInfoActionText.titleSource(row)
            let name = appearance.map { $0.colorize(source, with: .white) } ?? source
            let width = max(1, row.nameWidth)
            if let previous = actionTitles[index], previous.width == width, previous.source.isEqual(to: name) { continue }
            let layout = TextSystem.shapeAttributedText(name, maxWidth: width, alignment: .natural, lineLimit: 1)
            actionTitles[index] = (name, width, layout)
        }
    }

    func record() -> Value {
        if let cachedRecord { return cachedRecord }
        let record = makeRecord()
        cachedRecord = record
        return record
    }

    func record(resizeDuration: Double, profileText: PeerInfoProfileRowText, scale: CGFloat) -> Value {
        let record: Value
        if usesHostedRowText {
            record = makeRecord(profileText: profileText, scale: scale)
        } else {
            profileText.reset()
            record = self.record()
        }
        guard resizeDuration > 0, case var .record(fields) = record else { return record }
        fields["resizeDuration"] = .double(resizeDuration)
        return .record(fields)
    }

    override var height: CGFloat {
        rows.enumerated().reduce(0) { height, pair in
            height + rowHeight(pair.element, index: pair.offset)
        }
    }

    func rowHeight(_ row: PeerInfoRowItem, index: Int) -> CGFloat {
        if let row = row as? PeerInfoActionRowItem, let title = actionTitles[index] {
            let height = title.layout?.size.height ?? 0
            if let row = row as? AgentIconRowItem {
                return row.height(forTitleHeight: height)
            }
            return row.height(usingTitleHeight: height)
        }
        return row.height
    }

    private var nativeAccessibilityRow: PeerInfoRowItem? {
        warningRow as PeerInfoRowItem? ?? personalChannelRow
    }

    override var accessibilityLabel: String? {
        nativeAccessibilityRow?.accessibilityLabel ?? super.accessibilityLabel
    }

    override var accessibilityRole: NSAccessibility.Role? {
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
            let bottom = top + rowHeight(row, index: index)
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
        return index == verificationIndex || rows[index] is PeerInfoSectionTextItem || rows[index] is PeerInfoLocationRowItem
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        guard let index = rowIndex(atY: location.y) else { return .single([]) }
        let items = rows[index].menuItems(in: location)
        let copiesPlainText = addressOnlyRow(at: index) != nil || (rows[index] as? TextAndLabelItem).map { $0.canCopy && $0._copyToClipboard == nil } == true
        guard copiesPlainText else { return items }
        return items |> map { [weak self] items in
            if let copy = items.first, let handler = copy.handler {
                copy.handler = { [weak self] in
                    handler()
                    if let window = self?.scrollHost?.peerInfoHostView.window as? Window {
                        showModalText(for: window, text: L.share.linkCopied)
                    }
                }
            }
            return items
        }
    }

    func setAppearance(_ appearance: PeerInfoCardAppearance?) -> Bool {
        guard takesAppearance, self.appearance != appearance else { return false }
        self.appearance = appearance
        infoRows.forEach { $0.updateProfileText(appearance) }
        measureActionTitles()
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

    func link(_ value: String, control: NSView?) {
        let value = pageLink(value)
        if value.hasPrefix("more:"), let index = Int(value.dropFirst(5)), rows.indices.contains(index), let row = rows[index] as? TextAndLabelItem {
            onExpand(row.stableId)
            row.hasMore = nil
            cachedRecord = nil
            remeasureRows = true
            _ = makeSize(width, oldWidth: width)
            if let table = scrollHost {
                table.peerInfoReload(row: self.index, animated: true)
            }
            return
        }
        guard let target = linkTarget(value) else { return }
        if let date = target.value as? TextViewFormattedDateData {
            guard let control, let event = NSApp.currentEvent else { return }
            let items = date.contextMenuItems()
            guard !items.isEmpty else { return }
            let menu = ContextMenu()
            items.forEach(menu.addItem)
            AppMenu.show(menu: menu, event: event, for: control)
        } else if let row = rows[target.row] as? TextAndLabelItem {
            row.openLink(target.value)
        } else if rows[target.row] is PeerInfoSectionTextItem {
            LinkHooks.shared.globalLinkExecutor().processURL(target.value)
        }
    }

    func button(_ index: Int, kind: String, control: NSView?) {
        guard rows.indices.contains(index) else { return }
        let model = rows[index]
        if kind.hasPrefix("code:"), let block = Int(kind.dropFirst("code:".count)) {
            if let row = model as? TextAndLabelItem {
                row.copyCode(block, from: control)
            } else if let section = model as? PeerInfoSectionTextItem {
                section.copyCode(block, interactions: LinkHooks.shared.globalLinkExecutor(), from: control)
            }
            return
        }
        guard model.viewType != .textTopItem, model.viewType != .textBottomItem else { return }
        if let hours = rows[index] as? PeerInfoHoursRowItem {
            switch kind {
            case "row": hours.open()
            case "zone" where hours.displayZoneText != nil: hours.toggleDisplayZoneTime()
            case "exitingZone": hours.toggleDisplayZoneTime()
            default: break
            }
            return
        }
        if kind == "row" {
            if let location = rows[index] as? PeerInfoLocationRowItem {
                location.open()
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
            if index == aboutIndex || index == notesIndex || index == peerIdIndex || index == topicAddressIndex, row.canCopy,
               let event = (control as? LoomView)?.menuEvent ?? NSApp.currentEvent {
                scrollHost?.peerInfoShowMenu(for: self, event: event)
            }
        case "qr":
            row.qrCode?(qrAnchor(index: index, control: control))
        default:
            if let gift = row.gift {
                gift()
            } else {
                row._copyToClipboard?()
            }
        }
    }

    private var qrAnchorView: Control?

    private final class PeerInfoQrAnchor: Control {}

    private func qrAnchor(index: Int, control: NSView?) -> Control {
        if let control = control as? Control {
            return control
        }
        qrAnchorView?.removeFromSuperview()
        let anchor = PeerInfoQrAnchor()
        anchor.userInteractionEnabled = false
        anchor.isEventLess = true
        if let loom = control as? LoomView {
            loom.subviews.filter { $0 is PeerInfoQrAnchor }.forEach { $0.removeFromSuperview() }
            if let element = loom.element(id: "qr:" + rowId(at: index)) {
                anchor.frame = loom.rect(of: element)
                loom.addSubview(anchor)
            }
        }
        qrAnchorView = anchor
        return anchor
    }
}
