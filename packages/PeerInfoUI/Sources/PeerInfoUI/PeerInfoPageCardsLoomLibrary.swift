import Cocoa
import TGUIKit
import HostedRows
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import InputDataUI
import LoomCore
import LoomUI

private func pageCardAccessibility(_ row: PeerInfoRowItem?) -> Value {
    guard let row else { return .null }
    return .record([
        "label": row.accessibilityLabel.map(Value.string) ?? .null,
        "nativeRole": row.accessibilityRole.map { .string($0.rawValue) } ?? .null,
        "value": row.accessibilityValue.map(Value.string) ?? .null,
    ])
}

final class PeerInfoPageCard {
    private struct TextValue: Equatable {
        let row: AnyHashable
        let string: String
        let selectable: Bool
    }

    static let birthdayTextID = "birthday:value"
    static let birthdayGiftID = "birthday:gift"

    let key: Int
    let ns: String
    let images = PeerInfoLoomRowsImages()
    let text: PeerInfoProfileRowText
    private(set) var item: PeerInfoLoomRowsItem
    private(set) var record: Value = .null
    private(set) var width: CGFloat = 0
    private var resizeAnimation: Value = .null
    private var themeKey: ObjectIdentifier?
    private var textValues: [String: TextValue] = [:]
    var stale = true

    init(key: Int, item: PeerInfoLoomRowsItem, registry: LoomHostText) {
        self.key = key
        self.ns = "c\(key)/"
        self.item = item
        self.text = PeerInfoProfileRowText(registry: registry, prefix: "c\(key)/")
        item.pageKey = ns
    }

    deinit {
        text.reset()
    }

    func set(_ item: PeerInfoLoomRowsItem, animated: Bool, appearance: PeerInfoCardAppearance?, view: LoomView?) {
        let previous = self.item
        if previous.stableId == item.stableId, item.resizeAnchor(previous: previous) != nil {
            resizeAnimation = .record(["requested": .bool(animated), "duration": .double(HostedRowResizeAnchor.duration)])
        } else {
            resizeAnimation = .null
        }
        var exitingZone: (id: Int, rowID: String)?
        if animated, previous.stableId == item.stableId, let oldHours = previous.hoursRow, let hours = item.hoursRow,
           oldHours.stableId == hours.stableId, oldHours.displayZoneText != nil, hours.displayZoneText == nil,
           view?.window != nil, case let .record(fields) = record, let rows = fields["rows"] {
            exitingZone = text.beginHoursZoneExit(for: oldHours.stableId, record: .record(["rows": rows]))
        }
        if previous !== item, previous.pageKey == ns {
            previous.pageKey = nil
        }
        self.item = item
        item.pageKey = ns
        _ = item.setAppearance(appearance)
        stale = true
        if let exitingZone {
            pendingZoneExit = exitingZone
        }
    }

    private var pendingZoneExit: (id: Int, rowID: String)?

    func takeZoneExit() -> (id: Int, rowID: String)? {
        defer { pendingZoneExit = nil }
        return pendingZoneExit
    }

    func finishZoneExit(_ id: Int) -> Bool {
        guard text.finishHoursZoneExit(id) else { return false }
        stale = true
        return true
    }

    func setAppearance(_ appearance: PeerInfoCardAppearance?) -> Bool {
        guard item.setAppearance(appearance) else { return false }
        stale = true
        return true
    }

    func refresh(scale: CGFloat, view: LoomView?) {
        let theme = ObjectIdentifier(TelegramTheme.theme)
        if themeKey != theme {
            themeKey = theme
            images.reset()
        }
        images.update(item)
        let card = item.record(profileText: text, scale: scale)
        if case var .record(fields) = card {
            fields["key"] = .string(ns)
            if resizeAnimation != .null {
                fields["resizeAnimation"] = resizeAnimation
            }
            record = .record(fields)
        } else {
            record = card
        }
        width = item.blockWidth
        updateTextSelection(view)
        stale = false
    }

    private func updateTextSelection(_ view: LoomView?) {
        let next = Dictionary(item.rows.enumerated().compactMap { index, model -> (String, TextValue)? in
            guard let row = model as? TextAndLabelItem else { return nil }
            return (item.textID(row, index: index), TextValue(row: row.stableId, string: row.displayedValueText.string, selectable: row.isTextSelectable && row.canCopy))
        }, uniquingKeysWith: { first, _ in first })
        if let view {
            textValues.filter { next[$0.key] != $0.value }.keys.forEach { id in
                if let element = view.element(id: id) { view.clearTextSelection(in: element) }
            }
        }
        textValues = next
    }

    func owns(textID id: String) -> Bool {
        item.infoRow(forTextID: id) != nil
    }

    var accessibility: Value {
        let warning = item.warningRow
        let channel = item.personalChannelRow
        guard warning != nil || channel != nil else { return .null }
        return .record(["warning": pageCardAccessibility(warning), "personalChannel": pageCardAccessibility(channel)])
    }

    func addressOnlyView(in view: LoomView) -> PeerInfoAddressOnlyView? {
        guard let id = item.addressOnlyViewID, let element = view.element(id: id) else { return nil }
        return view.nativeView(for: element) as? PeerInfoAddressOnlyView
    }
}

final class PeerInfoPageCardImages: LoomImageSource {
    var cards: () -> [PeerInfoPageCard] = { [] }

    private func source(_ name: String) -> PeerInfoLoomRowsImages? {
        let cards = self.cards()
        return cards.first(where: { $0.images.owns(name) })?.images ?? cards.first?.images
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(PeerInfoLoomRowsImages.prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let source = source(name) else {
            update(nil, false)
            return nil
        }
        return source.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        for card in cards() {
            if let media = card.images.inlineMedia(id, size: size, tint: tint) {
                return media
            }
        }
        return nil
    }

    func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        name.hasSuffix(PeerInfoLoomRowsImages.rasterMarker)
    }

    func warningLayer(_ element: Element) -> LoomHostedLayer? {
        for card in cards() {
            if let layer = card.images.warningLayer(element) {
                return layer
            }
        }
        return nil
    }
}

final class PeerInfoPageEditCard {
    let key: Int
    let ns: String
    let peerText: PeerInfoEditPeerText
    let actionImages = PeerInfoLoomActionImages()
    let images: PeerInfoEditPeerRowImages
    private(set) var item: PeerInfoLoomEditItem
    private(set) var record: Value = .null
    private(set) var width: CGFloat = 0
    private(set) var fieldIDs: [String] = []
    private(set) var fieldGroups: [Value] = []
    private(set) var backgroundIDs: [String] = []
    private(set) var coloured = false
    private var themeKey: ObjectIdentifier?
    private var seeds = true
    weak var validatedItem: PeerInfoLoomEditItem?
    weak var body: Element?
    var needsMeasure = true
    var stale = true

    init(key: Int, item: PeerInfoLoomEditItem, registry: LoomHostText) {
        self.key = key
        self.ns = "c\(key)/"
        self.item = item
        self.peerText = PeerInfoEditPeerText(registry: registry, prefix: "c\(key)/")
        self.images = PeerInfoEditPeerRowImages(account: item.context.account, fallback: actionImages)
    }

    deinit {
        peerText.reset()
    }

    func set(_ item: PeerInfoLoomEditItem) {
        let previous = self.item
        if previous.session != item.session || previous.environment !== item.environment || (previous.editTheme == nil) != (item.editTheme == nil) {
            seeds = true
            validatedItem = nil
        }
        self.item = item
        stale = true
        needsMeasure = true
    }

    var blockWidth: CGFloat {
        PeerInfoCardAppearance.cardWidth(for: item.width)
    }

    func themeChanged() -> Bool {
        themeKey != nil && themeKey != ObjectIdentifier(theme)
    }

    func refresh(scale: CGFloat, coloured: Bool) {
        let currentTheme = ObjectIdentifier(theme)
        if let themeKey, themeKey != currentTheme {
            item.editSession?.refreshContactGradient()
        }
        themeKey = currentTheme
        peerText.backingScale = scale
        let value = item.record(peerText: peerText, namespace: ns, seedFromDraft: seeds)
        seeds = false
        actionImages.set(item.actionImages)
        images.update(item.peerRowModels)
        width = blockWidth
        self.coloured = coloured
        var fieldIDs: [String] = []
        var fieldGroups: [Value] = []
        var backgroundIDs: [String] = []
        if case var .record(values) = value {
            for card in values["cards"]?.asList ?? [] {
                guard case let .record(cardValues) = card else { continue }
                if let group = cardValues["fields"], let fields = group.asList {
                    fieldGroups.append(group)
                    for field in fields {
                        guard case let .record(fieldValues) = field, let id = fieldValues["id"]?.asString else { continue }
                        fieldIDs.append(id)
                        backgroundIDs.append("row:" + id)
                    }
                }
                for row in cardValues["rows"]?.asList ?? [] {
                    guard case let .record(rowValues) = row, let id = rowValues["id"]?.asString, rowValues["bgTop"] != nil else { continue }
                    backgroundIDs.append("row:" + id)
                }
            }
            values["key"] = .string(ns)
            values["width"] = .double(Double(width))
            values["coloured"] = .bool(coloured)
            values["cardFill"] = .string(PeerInfoLoomRowsItem.hex(theme.colors.background))
            record = .record(values)
        } else {
            record = value
        }
        self.fieldIDs = fieldIDs
        self.fieldGroups = fieldGroups
        self.backgroundIDs = backgroundIDs
        stale = false
    }

    var accessibility: Value {
        guard let footer = item.footers[0] else { return .null }
        return .record([
            "rowCount": .int(item.rowCount),
            "includesChildren": .bool(footer.accessibilityIncludesChildren),
            "footer": pageCardAccessibility(footer),
        ])
    }

    func field(_ id: PeerInfoEditFieldId) -> String? {
        fieldIDs.contains(id.rawValue) ? ns + id.rawValue : nil
    }
}

final class PeerInfoPageImages: LoomImageSource {
    private let base: LoomImageSource
    var header: PeerInfoLoomActionImages?
    var headerBadges: PeerInfoLoomActionImages?
    var headerSubtitle: PeerInfoLoomActionImages?
    var headerPhoto: PeerInfoLoomActionImages?
    var headerPills: PeerInfoLoomActionImages?
    var headerTooltip: PeerInfoLoomActionImages?
    var edit: () -> [PeerInfoPageEditCard] = { [] }

    init(base: LoomImageSource) {
        self.base = base
    }

    private func source(_ name: String) -> LoomImageSource {
        if name.hasPrefix(PeerInfoLoomActionImages.prefix) {
            for source in [headerPhoto, headerPills, headerTooltip, headerBadges, headerSubtitle, header] {
                if let source, source.contains(name) {
                    return source
                }
            }
        }
        return edit().first(where: { $0.images.owns(name) })?.images ?? base
    }

    func handles(_ name: String) -> Bool {
        source(name).handles(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        source(name).loadImage(name, size: size, scale: scale, update: update)
    }

    func appliesTransforms(_ name: String) -> Bool {
        source(name).appliesTransforms(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        source(name).loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        base.inlineMedia(id, size: size, tint: tint)
    }

    func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        source(name).drawsRowThumbInWindowSpace(name)
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        source(name).imageSize(name, scale: scale)
    }

    func contentIdentity(_ name: String) -> String {
        source(name).contentIdentity(name)
    }
}
