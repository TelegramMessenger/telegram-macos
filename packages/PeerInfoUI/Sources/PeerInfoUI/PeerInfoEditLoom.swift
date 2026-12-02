import Cocoa
import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

struct PeerInfoLoomEditEntry: PeerInfoEntry {
    let session: Int
    let rows: [PeerInfoEntry]
    let cards: [PeerInfoEditCard]
    let contactEditTheme: PeerInfoRowTheme?
    let environment: LoomUIEnvironment?
    var contactEditPeer: TelegramUser? = nil

    var isStandaloneFooter: Bool {
        rows.count == 1 && Self.actionKind(rows[0]) == .standaloneFooter
    }

    var stableId: PeerInfoEntryStableId {
        isStandaloneFooter ? rows[0].stableId : IntPeerInfoEntryStableId(value: 60_000 + cards[0].section)
    }

    func isEqual(to entry: PeerInfoEntry) -> Bool {
        guard let other = entry as? PeerInfoLoomEditEntry, session == other.session,
              environment === other.environment, contactEditTheme == other.contactEditTheme,
              cards.count == other.cards.count, rows.count == other.rows.count else { return false }
        return zip(cards, other.cards).allSatisfy { $0.matchesLayout(of: $1) }
            && zip(rows, other.rows).allSatisfy { $0.stableId.isEqual(to: $1.stableId) }
            && cards.compactMap(\.rowRange).allSatisfy { range in
                range.allSatisfy { rows.indices.contains($0) && rows[$0].isEqual(to: other.rows[$0]) }
            }
    }

    func appendingActions(_ run: [PeerInfoEntry]) -> PeerInfoLoomEditEntry {
        let card = PeerInfoEditCard(section: Self.actionCardSection(run.first { Self.actionKind($0) != .gap } ?? run[0]),
                                    kind: "rows", fields: [], rowRange: rows.count ..< rows.count + run.count)
        return PeerInfoLoomEditEntry(session: session, rows: rows + run, cards: cards + [card], contactEditTheme: contactEditTheme,
                                     environment: environment, contactEditPeer: contactEditPeer)
    }

    func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool {
        rows[0].isOrderedBefore((entry as? PeerInfoLoomEditEntry)?.rows.first ?? entry)
    }

    static func fieldItem<Context: AccountContextProtocol>(_ size: NSSize, stableId: AnyHashable,
                                                           field: PeerInfoEditField?, arguments: PeerInfoArguments<Context>,
                                                           editTheme: PeerInfoRowTheme? = nil) -> HostedRowItem {
        guard let field, let environment = (arguments.context as? LoomUIContextProviding)?.loomUI else {
            return PeerInfoRowItem(size, height: 0, stableId: stableId)
        }
        let session = arguments.loomEditSession
        let kind = field.id == .title || field.id == .about ? "info" : "names"
        let card = PeerInfoEditCard(section: field.section, kind: kind, fields: [field])
        let row = PeerInfoEditFieldModel(size, stableId: stableId, field: field)
        return PeerInfoLoomEditItem(size, stableId: stableId, context: arguments.context, environment: environment,
                                   session: session, cards: [card], rows: [row],
                                   editing: PeerInfoEditEditing(arguments, session: session), editTheme: editTheme,
                                   editSession: arguments.loomEditSession(matching: session))
    }

    func item<Context: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<Context>) -> HostedRowItem {
        guard let environment else {
            NSLog("PeerInfoLoomEditEntry: missing Loom environment for peer.info.edit")
            return PeerInfoRowItem(initialSize, height: 0, stableId: stableId.hashValue)
        }
        let models = PeerInfoEditLoomLibrary.rowModels(rows, initialSize: initialSize, arguments: arguments, contactEditTheme: contactEditTheme)
        let context = arguments.context
        let contactPalette: ((TelegramPresentationTheme) -> PeerInfoRowTheme)?
        if let peer = contactEditPeer {
            contactPalette = { presentation in
                let edge = PeerInfoHeadItem<Context>.nameColor(peer) == nil ? nil
                    : PeerInfoHeadItem<Context>.profileGradient(for: peer, context: context, dark: presentation.colors.isDark).last
                return PeerInfoCardAppearance.contactEditTheme(edge: edge, presentation: presentation)
            }
        } else {
            contactPalette = nil
        }
        return PeerInfoLoomEditItem(initialSize, stableId: stableId.hashValue, context: context,
                                    environment: environment, session: session, cards: cards, rows: models,
                                    editing: isStandaloneFooter ? nil : PeerInfoEditEditing(arguments, session: session),
                                    editTheme: contactEditTheme, contactPalette: contactPalette,
                                    editSession: isStandaloneFooter ? nil : arguments.loomEditSession(matching: session))
    }
}

final class PeerInfoEditFieldModel: PeerInfoRowItem {
    private let field: PeerInfoEditField

    init(_ size: NSSize, stableId: AnyHashable, field: PeerInfoEditField) {
        self.field = field
        super.init(size, height: 0, stableId: stableId, viewType: field.viewType)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let insets = viewType.innerInset
        let textWidth = max(1, blockWidth - insets.left - insets.right - 18)
        let text = NSAttributedString(string: field.text, attributes: [.font: NSFont.normal(.text)])
        _height = max(16, text.sizeFittingWidth(textWidth).height) + insets.top + insets.bottom
        return result
    }
}

struct PeerInfoEditFocusOrigin {
    private let window: ObjectIdentifier
    private let responder: ObjectIdentifier?

    init(_ window: NSWindow) {
        self.window = ObjectIdentifier(window)
        responder = window.firstResponder.map(ObjectIdentifier.init)
    }

    func matches(_ window: NSWindow) -> Bool {
        self.window == ObjectIdentifier(window) && responder == window.firstResponder.map(ObjectIdentifier.init)
    }
}

final class PeerInfoEditSession {
    let id: Int
    var hasMountedLoom = false
    var hasPendingLoomSubmission = false
    var needsValidationShake = false
    var focusOriginAfterRelease: PeerInfoEditFocusOrigin?
    private var initialProfileOffset: CGFloat?
    private(set) var usesFullContactGradient = false

    func acceptsInput(savingData: Bool) -> Bool {
        !hasPendingLoomSubmission && !savingData
    }

    func finishSubmission() -> Bool {
        guard hasPendingLoomSubmission else { return false }
        hasPendingLoomSubmission = false
        return true
    }

    func recordProfileOffset(_ offset: CGFloat) {
        if let initialProfileOffset {
            usesFullContactGradient = usesFullContactGradient || abs(offset - initialProfileOffset) >= 0.5
        } else {
            initialProfileOffset = offset
        }
    }

    func refreshContactGradient() {
        usesFullContactGradient = true
    }

    init(id: Int) {
        self.id = id
    }
}

final class PeerInfoLoomEditItem: PeerInfoRowItem {
    let context: any AccountContextProtocol
    let environment: LoomUIEnvironment
    let session: Int
    let editing: PeerInfoEditEditing?
    let editTheme: PeerInfoRowTheme?
    private let contactPalette: ((TelegramPresentationTheme) -> PeerInfoRowTheme)?
    private var cachedContactPalette: (themeKey: ObjectIdentifier, palette: PeerInfoRowTheme)?
    private let cards: [PeerInfoEditCard]
    let editSession: PeerInfoEditSession?

    var requiredField: PeerInfoEditFieldId? {
        let id = cards.first?.fields.first?.id
        return id == .firstName || id == .title ? id : nil
    }

    var expectedFields: [PeerInfoEditFieldId] {
        cards.flatMap { $0.fields.map(\.id) }
    }

    private(set) var actionImages: [String: CGImage] = [:]

    func actionRowId(stableId: AnyHashable) -> String? {
        cards.lazy.compactMap(\.rowRange).flatMap { $0 }.first { self.rows.indices.contains($0) && self.rows[$0].stableId == stableId }.map { "row:a\($0)" }
    }

    func tapAction(_ index: Int) {
        guard cards.contains(where: { $0.rowRange?.contains(index) == true }), rows.indices.contains(index) else { return }
        PeerInfoEditPeerRows.tap(rows[index])
    }

    func openLink(_ value: String) {
        if let link = linkValue(value) {
            LinkHooks.shared.globalLinkExecutor().processURL(link)
        }
    }

    func linkValue(_ value: String) -> Any? {
        footers.values.lazy.compactMap { $0.linkValues[value] }.first
    }
    private let rows: [PeerInfoRowItem]
    let peerRowModels: [PeerInfoRowItem]
    let footers: [Int: PeerInfoEditFooterItem]
    private let hasActionRows: Bool
    private var cachedRecord: (themeKey: ObjectIdentifier, width: CGFloat, value: Value)?
    var contentHeight: CGFloat?

    var isStandaloneFooter: Bool { rows.count == 1 && footers[0] != nil }
    var requiresTextWidthUpdates: Bool { hasActionRows || !peerRowModels.isEmpty || !footers.isEmpty }

    override var accessibilityLabel: String? {
        isStandaloneFooter ? footers[0]?.accessibilityLabel : super.accessibilityLabel
    }

    override var accessibilityRole: NSAccessibility.Role? {
        isStandaloneFooter ? footers[0]?.accessibilityRole : super.accessibilityRole
    }

    override var accessibilityIncludesChildren: Bool {
        if isStandaloneFooter, let footer = footers[0] { return footer.accessibilityIncludesChildren }
        return super.accessibilityIncludesChildren
    }

    override func accessibilityPerformPress() -> Bool {
        if isStandaloneFooter, let footer = footers[0] { return footer.accessibilityPerformPress() }
        return super.accessibilityPerformPress()
    }

    init(_ size: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, environment: LoomUIEnvironment,
         session: Int, cards: [PeerInfoEditCard], rows: [PeerInfoRowItem], editing: PeerInfoEditEditing?,
         editTheme: PeerInfoRowTheme? = nil, contactPalette: ((TelegramPresentationTheme) -> PeerInfoRowTheme)? = nil,
         editSession: PeerInfoEditSession? = nil) {
        self.context = context
        self.environment = environment
        self.session = session
        self.cards = cards
        self.rows = rows
        self.peerRowModels = rows.filter(PeerInfoEditPeerRows.handles)
        self.hasActionRows = rows.contains { $0 is PeerInfoActionRowItem }
        self.footers = Dictionary(uniqueKeysWithValues: rows.enumerated().compactMap { index, row in
            (row as? PeerInfoEditFooterItem).map { (index, $0) }
        })
        self.editing = editing
        self.editTheme = editTheme
        self.contactPalette = contactPalette
        self.editSession = editSession
        rows.forEach(PeerInfoCardAppearance.applyCardLayout(to:))
        super.init(size, height: 0, stableId: stableId, viewType: .singleItem, inset: NSEdgeInsets())
        PeerInfoCardAppearance.applyCardLayout(to: self)
        if !Thread.isMainThread {
            if !requiresTextWidthUpdates {
                let presentation = theme
                let value = PeerInfoEditLoomLibrary.record(session: session, cards: cards, draft: nil, presentation: presentation,
                                                            customTheme: contactEditPalette(presentation))
                cachedRecord = (ObjectIdentifier(presentation), width, value)
            }
        }
    }

    override var height: CGFloat {
        contentHeight ?? Self.modelHeight(rows)
    }

    static func modelHeight(_ rows: [PeerInfoRowItem]) -> CGFloat {
        rows.reduce(0) { height, row in
            if let action = row as? PeerInfoActionRowItem {
                return height + PeerInfoEditActionRecords.height(for: action)
            }
            return height + row.height
        }
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        rows.filter { $0.width != width }.forEach { _ = $0.makeSize(width, oldWidth: oldWidth) }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    func contactEditPalette(_ presentation: TelegramPresentationTheme) -> PeerInfoRowTheme? {
        guard let contactPalette else { return editTheme }
        let themeKey = ObjectIdentifier(presentation)
        if let cachedContactPalette, cachedContactPalette.themeKey == themeKey {
            return cachedContactPalette.palette
        }
        let palette = contactPalette(presentation)
        cachedContactPalette = (themeKey, palette)
        return palette
    }

    func record(peerText: PeerInfoEditPeerText, namespace: String = "", seedFromDraft: Bool = false) -> Value {
        let currentTheme = theme
        let themeKey = ObjectIdentifier(currentTheme)
        let draft = (seedFromDraft ? editing?.draft() : nil).flatMap { draft in
            cards.contains { $0.fields.contains { !$0.matchesDraft(draft) } } ? draft : nil
        }
        peerText.reconcile(peerRowModels, footerKinds: Set(footers.values.map(\.kind)))
        let canCache = !requiresTextWidthUpdates && draft == nil
        if canCache, let cachedRecord, cachedRecord.themeKey == themeKey, cachedRecord.width == width {
            peerText.finishActionRows()
            return cachedRecord.value
        }
        var images: [String: CGImage] = [:]
        let actionRows = PeerInfoEditActionRecords.cards(cards, models: rows, peerText: peerText, namespace: namespace, images: &images)
        let fieldFooters: [Int: Value] = Dictionary(uniqueKeysWithValues: cards.compactMap { card in
            guard let index = card.footerIndex, let footer = footers[index] else { return nil }
            return (index, footer.record(index: index, text: peerText))
        })
        actionImages = images
        let record = PeerInfoEditLoomLibrary.record(session: session, cards: cards, draft: draft, presentation: currentTheme,
                                                   customTheme: contactEditPalette(currentTheme), actionRows: actionRows,
                                                   fieldFooters: fieldFooters)
        if canCache {
            cachedRecord = (themeKey, width, record)
        }
        return record
    }

}
