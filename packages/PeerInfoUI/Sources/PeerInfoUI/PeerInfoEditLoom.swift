import Cocoa
import HostedRows
import InputDataUI
import InputTextView
import LoomCore
import LoomAppKit; import Colors; import ColorEquality
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum PeerInfoEditFieldId: String { case firstName, lastName, note, title, about }

struct PeerInfoEditField {
    let section: Int, id: PeerInfoEditFieldId
    var peerKind: String? = nil
    let text: String, viewType: PeerInfoViewType
    var entities: [MessageTextEntity] = []

    func matchesLayout(of other: Self) -> Bool {
        section == other.section && id == other.id && peerKind == other.peerKind && viewType == other.viewType
    }

    var record: Value {
        var values: LoomRecord = ["id": .string(id.rawValue), "text": .string(text), "position": viewType.documentPosition]
        if let peerKind { values["peerKind"] = .string(peerKind) }
        if id == .note { values["entities"] = LoomRichText.records(entities) }
        return .record(values)
    }

    func row(_ size: NSSize, stableId: AnyHashable) -> PeerInfoRowItem {
        let item = PeerInfoRowItem(size, height: 0, stableId: stableId, viewType: viewType)
        PeerInfoCardAppearance.applyCardLayout(to: item)
        let insets = viewType.innerInset
        let height = PeerInfoStructure.resolve("editorFieldHeight", .record([
            "value": .string(text), "width": .double(item.blockWidth),
            "horizontal": .double(insets.left + insets.right), "vertical": .double(insets.top + insets.bottom)
        ]))
        item._height = CGFloat(height.asDouble ?? 0)
        return item
    }
}

struct PeerInfoEditCard {
    let section: Int, fields: [PeerInfoEditField]
    var gapHeight: CGFloat? = nil, peerKind: String? = nil, footerIndex: Int? = nil, rowRange: Range<Int>? = nil

    func matchesLayout(of other: Self) -> Bool {
        section == other.section && gapHeight == other.gapHeight && peerKind == other.peerKind && footerIndex == other.footerIndex
            && rowRange == other.rowRange && fields.count == other.fields.count && zip(fields, other.fields).allSatisfy { $0.matchesLayout(of: $1) }
    }
}

protocol PeerInfoEditRow {
    var editActionKind: PeerInfoEditActionKind? { get }
    var editField: PeerInfoEditField? { get }
    var sectionId: Int { get }
    var editInput: LoomRecord? { get }
}

extension PeerInfoPlannedRow {
    var editField: PeerInfoEditField? {
        guard let input = placement.input, let id = input["id"]?.asString.flatMap(PeerInfoEditFieldId.init),
              let text = input["text"]?.asString else { return nil }
        return PeerInfoEditField(section: sectionId, id: id, peerKind: input["peer"]?.asString, text: text, viewType: viewType, entities: placement.noteEntities)
    }
    var editInput: LoomRecord? { placement.input }
}

struct PeerInfoEditEditing {
    let draft: () -> Value?
    private let onInput: (PeerInfoEditFieldId, String, Value?) -> Void

    init(draft: @escaping () -> Value?, input: @escaping (PeerInfoEditFieldId, String, Value?) -> Void) {
        (self.draft, self.onInput) = (draft, input)
    }

    static func namesDraft(_ draft: UserInfoEditingState) -> Value {
        .record(["firstName": draft.editingFirstName.map(Value.string) ?? .null,
                 "lastName": draft.editingLastName.map(Value.string) ?? .null,
                 "note": draft.editingNotes.map { .string($0.text) } ?? .null,
                 "entities": LoomRichText.records(draft.editingNotes?.entities ?? [])])
    }

    init?<Context: AccountContextProtocol>(_ arguments: PeerInfoArguments<Context>, session: Int) {
        if let arguments = arguments as? UserInfoArguments<Context> {
            self.draft = { [weak arguments] in
                guard let arguments, let state = arguments.state as? UserInfoState,
                      arguments.acceptsLoomEditInput(session: session, savingData: state.savingData),
                      let draft = state.editingState else { return nil }
                return Self.namesDraft(draft)
            }
            self.onInput = { [weak arguments] id, text, entities in
                guard let arguments, let state = arguments.state as? UserInfoState,
                      arguments.acceptsLoomEditInput(session: session, savingData: state.savingData),
                      var current = state.editingState else { return }
                switch id {
                case .firstName: current.editingFirstName = text
                case .lastName: current.editingLastName = text
                case .note: current.editingNotes = .init(text: text, entities: LoomRichText.messageEntities(text, entities))
                case .title, .about: return
                }
                arguments.updateEditingNames(firstName: current.editingFirstName, lastName: current.editingLastName, notes: current.editingNotes, refreshRows: false)
            }
        } else if let managed = arguments as? PeerInfoManagedArguments<Context> {
            self.draft = { [weak managed] in
                guard let managed, managed.loomEditSession == session, let state = managed.state as? PeerInfoManagedState,
                      managed.acceptsLoomEditInput(session: session, savingData: state.savingData),
                      let draft = state.editingState else { return nil }
                return .record(["title": draft.editingName.map(Value.string) ?? .null, "about": .string(draft.editingDescriptionText)])
            }
            self.onInput = { [weak managed] id, text, _ in
                guard let managed, managed.loomEditSession == session, let state = managed.state as? PeerInfoManagedState,
                      managed.acceptsLoomEditInput(session: session, savingData: state.savingData),
                      state.editingState != nil else { return }
                if id == .title { managed.updateEditingName(text, refreshRows: false) }
                else if id == .about { managed.updateEditingDescriptionText(text, refreshRows: false) }
            }
        } else {
            return nil
        }
    }

    func input(id: PeerInfoEditFieldId, text: String, entities: Value?) { onInput(id, text, entities) }
}

struct PeerInfoLoomEditEntry: PeerInfoEntry {
    let session: Int, rows: [PeerInfoEntry], cards: [PeerInfoEditCard], contactEditTheme: PeerInfoRowTheme?, environment: LoomUIEnvironment?
    var contactEditPeer: TelegramUser? = nil

    var isStandaloneFooter: Bool { rows.count == 1 && (rows[0] as? PeerInfoEditRow)?.editActionKind == .standaloneFooter }
    var stableId: AnyHashable { isStandaloneFooter ? rows[0].stableId : AnyHashable(60_000 + cards[0].section) }

    func isEqual(to entry: PeerInfoEntry) -> Bool {
        guard let other = entry as? PeerInfoLoomEditEntry, session == other.session,
              environment === other.environment, contactEditTheme == other.contactEditTheme,
              cards.count == other.cards.count, rows.count == other.rows.count else { return false }
        return zip(cards, other.cards).allSatisfy { $0.matchesLayout(of: $1) }
            && zip(rows, other.rows).allSatisfy { $0.stableId == $1.stableId }
            && cards.compactMap(\.rowRange).allSatisfy { $0.allSatisfy { rows.indices.contains($0) && rows[$0].isEqual(to: other.rows[$0]) } }
    }

    func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool { rows[0].isOrderedBefore((entry as? PeerInfoLoomEditEntry)?.rows.first ?? entry) }

    static func replace<Context: AccountContextProtocol>(_ entries: [PeerInfoEntry], arguments: PeerInfoArguments<Context>, view: PeerView) -> [PeerInfoEntry] {
        let environment = (arguments.context as? LoomUIContextProviding)?.loomUI
        if let state = arguments.state as? PeerInfoManagedState {
            return fold(entries, enabled: state.editingState != nil, environment: environment, session: arguments.loomEditSession)
        }
        guard (arguments.state as? UserInfoState)?.editingState != nil,
              let peer = peerViewMainPeer(view) as? TelegramUser, peer.id != arguments.context.peerId, arguments.peerId == peer.id else { return entries }
        let isContact = PeerInfoProfileHeader<Context>.usesContactEditor(for: view)
        let contactEditTheme = isContact ? PeerInfoProfileHeader<Context>.contactEditTheme(for: peer, context: arguments.context) : nil
        return fold(entries, enabled: peer.botInfo.map { $0.flags.contains(.canEdit) } ?? isContact, includesNotes: isContact,
                    theme: contactEditTheme, environment: environment, session: arguments.loomEditSession, contactEditPeer: contactEditTheme == nil ? nil : peer)
    }

    static func fold(_ entries: [PeerInfoEntry], enabled: Bool = true, includesNotes: Bool = false, theme: PeerInfoRowTheme? = nil,
                     environment: LoomUIEnvironment?, session: Int, contactEditPeer: TelegramUser? = nil) -> [PeerInfoEntry] {
        guard enabled, !entries.isEmpty else { return entries }
        let rows = entries.map { $0 as? PeerInfoEditRow }, editFields = rows.map { $0?.editField }
        let facts: [Value] = entries.indices.map { index in
            var f = rows[index]?.editInput ?? [:]
            f["key"] = .int(1_000_000 + (entries[index].stableId.hashValue & 0xffffff))
            f["kind"] = rows[index]?.editActionKind.map { .string($0.rawValue) }
            f["section"] = rows[index].map { .int($0.sectionId) }
            return .record(f)
        }
        guard let blocks = PeerInfoStructure.resolve("editorBlocks", .record(["rows": .list(facts), "notes": .bool(includesNotes)])).asList else { return entries }
        var result: [PeerInfoEntry] = [], start = 0
        for case let .record(block) in blocks {
            guard let end = block["end"]?.asInt, start < end, end <= entries.count else { return entries }
            var cards: [PeerInfoEditCard] = []
            for case let .record(card) in block["cards"]?.asList ?? [] {
                guard let section = card["section"]?.asInt else { return entries }
                let fields = (card["fields"]?.asList ?? []).compactMap { $0.asInt.flatMap { editFields.indices.contains($0) ? editFields[$0] : nil } }
                var range: Range<Int>?
                if let from = card["from"]?.asInt {
                    guard let to = card["to"]?.asInt, from >= 0, from < to, to <= end - start else { return entries }
                    range = from ..< to
                }
                cards.append(PeerInfoEditCard(section: section, fields: fields, gapHeight: card["gap"]?.asDouble.map { CGFloat($0) },
                                              peerKind: card["peer"]?.asString, footerIndex: card["footer"]?.asInt, rowRange: range))
            }
            let run = entries[start ..< end]
            if cards.isEmpty { result.append(contentsOf: run) }
            else { result.append(Self(session: session, rows: Array(run), cards: cards, contactEditTheme: theme, environment: environment, contactEditPeer: contactEditPeer)) }
            start = end
        }
        return start == entries.count ? result : entries
    }

    static func fieldItem<Context: AccountContextProtocol>(_ size: NSSize, stableId: AnyHashable, field: PeerInfoEditField?, arguments: PeerInfoArguments<Context>, editTheme: PeerInfoRowTheme? = nil) -> HostedRowItem {
        guard let field, let environment = (arguments.context as? LoomUIContextProviding)?.loomUI else { return PeerInfoRowItem(size, height: 0, stableId: stableId) }
        let session = arguments.loomEditSession
        return PeerInfoLoomEditItem(size, stableId: stableId, context: arguments.context, environment: environment, session: session,
                                    cards: [PeerInfoEditCard(section: field.section, fields: [field])], rows: [field.row(size, stableId: stableId)],
                                    editing: PeerInfoEditEditing(arguments, session: session), editTheme: editTheme, editSession: arguments.loomEditSession(matching: session))
    }

    func item<Context: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<Context>) -> HostedRowItem {
        guard let environment else { return PeerInfoRowItem(initialSize, height: 0, stableId: stableId.hashValue) }
        let models: [PeerInfoRowItem] = rows.map { row in
            if let field = (row as? PeerInfoEditRow)?.editField, field.id != .note { return field.row(initialSize, stableId: row.stableId.hashValue) }
            let item = (row as? UserInfoEntry<Context>)?.item(initialSize: initialSize, arguments: arguments, contactEditTheme: contactEditTheme) ?? row.item(initialSize: initialSize, arguments: arguments)
            guard let model = item as? PeerInfoRowItem else { return PeerInfoRowItem(initialSize, height: 0, stableId: row.stableId.hashValue, viewType: .separator) }
            model.profileRole = (row as? any PeerInfoPlannedRow)?.placement.role ?? [:]
            if let height = model.profileRole["height"]?.asFiniteDouble { model.documentHeight = CGFloat(height) }
            return model
        }
        let context = arguments.context
        let contactPalette: ((TelegramPresentationTheme) -> PeerInfoRowTheme)? = contactEditPeer.map { peer in { PeerInfoProfileHeader<Context>.contactEditTheme(for: peer, context: context, presentation: $0) } }
        return PeerInfoLoomEditItem(initialSize, stableId: stableId.hashValue, context: context, environment: environment, session: session, cards: cards, rows: models,
                                    editing: isStandaloneFooter ? nil : PeerInfoEditEditing(arguments, session: session), editTheme: contactEditTheme, contactPalette: contactPalette,
                                    editSession: isStandaloneFooter ? nil : arguments.loomEditSession(matching: session))
    }
}

struct PeerInfoEditFocusOrigin {
    private let window: ObjectIdentifier, responder: ObjectIdentifier?
    init(_ window: NSWindow) { (self.window, self.responder) = (ObjectIdentifier(window), window.firstResponder.map(ObjectIdentifier.init)) }
    func matches(_ window: NSWindow) -> Bool { self.window == ObjectIdentifier(window) && responder == window.firstResponder.map(ObjectIdentifier.init) }
}

final class PeerInfoEditSession {
    let id: Int
    var hasMountedLoom = false, hasPendingLoomSubmission = false, needsValidationShake = false
    var focusOriginAfterRelease: PeerInfoEditFocusOrigin?
    init(id: Int) { self.id = id }
    func acceptsInput(savingData: Bool) -> Bool { !hasPendingLoomSubmission && !savingData }
    func finishSubmission() -> Bool { guard hasPendingLoomSubmission else { return false }; hasPendingLoomSubmission = false; return true }
    func observeCancellation<T, E>(_ signal: Signal<T, E>, cancelled: @escaping () -> Void) -> Signal<T, E> {
        withState(signal |> deliverOnMainQueue, { Atomic(value: false) }, error: { _, done in _ = done.swap(true) }, completed: { _ = $0.swap(true) }, disposed: { done in
            guard !done.swap(true) else { return }
            DispatchQueue.main.async(execute: cancelled)
        })
    }
}

final class PeerInfoLoomEditItem: PeerInfoRowItem {
    let context: any AccountContextProtocol, environment: LoomUIEnvironment, session: Int
    let editing: PeerInfoEditEditing?, editTheme: PeerInfoRowTheme?, editSession: PeerInfoEditSession?
    private let contactPalette: ((TelegramPresentationTheme) -> PeerInfoRowTheme)?
    private var cachedContactPalette: (themeKey: ObjectIdentifier, palette: PeerInfoRowTheme)?
    private let cards: [PeerInfoEditCard], rows: [PeerInfoRowItem], hasActionRows: Bool
    let avatarPeers: [Peer], footers: [Int: PeerInfoEditFooterItem]
    private var cachedRecord: (themeKey: ObjectIdentifier, width: CGFloat, value: Value)?
    var contentHeight: CGFloat?

    var requiredField: PeerInfoEditFieldId? { let id = cards.first?.fields.first?.id; return id == .firstName || id == .title ? id : nil }
    var expectedFields: [PeerInfoEditFieldId] { cards.flatMap { $0.fields.map(\.id) } }
    var rowCount: Int { rows.count }
    var isStandaloneFooter: Bool { rowCount == 1 && footers[0] != nil }
    var requiresTextWidthUpdates: Bool { hasActionRows || !footers.isEmpty }
    override var height: CGFloat { contentHeight ?? rows.reduce(0) { $0 + $1.height } }
    override var accessibilityLabel: String? { isStandaloneFooter ? footers[0]?.accessibilityLabel : super.accessibilityLabel }
    override var accessibilityRole: NSAccessibility.Role? { isStandaloneFooter ? footers[0]?.accessibilityRole : super.accessibilityRole }
    override var accessibilityIncludesChildren: Bool { isStandaloneFooter ? (footers[0]?.accessibilityIncludesChildren ?? super.accessibilityIncludesChildren) : super.accessibilityIncludesChildren }
    override func accessibilityPerformPress() -> Bool { isStandaloneFooter ? (footers[0]?.accessibilityPerformPress() ?? super.accessibilityPerformPress()) : super.accessibilityPerformPress() }

    func actionRowId(stableId: AnyHashable) -> String? {
        cards.lazy.compactMap(\.rowRange).flatMap { $0 }.first { rows.indices.contains($0) && rows[$0].stableId == stableId }.map { "row:a\($0)" }
    }
    func tapAction(_ index: Int) { if cards.contains(where: { $0.rowRange?.contains(index) == true }), rows.indices.contains(index) { _ = rows[index].accessibilityPerformPress() } }
    func openLink(_ value: String) { if let link = linkValue(value) { LinkHooks.shared.globalLinkExecutor().processURL(link) } }
    func linkValue(_ value: String) -> Any? { footers.values.lazy.compactMap { $0.linkValues[value] }.first }

    init(_ size: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, environment: LoomUIEnvironment,
         session: Int, cards: [PeerInfoEditCard], rows: [PeerInfoRowItem], editing: PeerInfoEditEditing?,
         editTheme: PeerInfoRowTheme? = nil, contactPalette: ((TelegramPresentationTheme) -> PeerInfoRowTheme)? = nil, editSession: PeerInfoEditSession? = nil) {
        (self.context, self.environment, self.session, self.cards, self.rows) = (context, environment, session, cards, rows)
        self.avatarPeers = rows.compactMap { ($0 as? PeerInfoActionRowItem)?.avatarPeer }
        self.hasActionRows = rows.contains { $0 is PeerInfoActionRowItem }
        self.footers = Dictionary(uniqueKeysWithValues: rows.enumerated().compactMap { i, r in (r as? PeerInfoEditFooterItem).map { (i, $0) } })
        (self.editing, self.editTheme, self.contactPalette, self.editSession) = (editing, editTheme, contactPalette, editSession)
        rows.forEach(PeerInfoCardAppearance.applyCardLayout(to:))
        super.init(size, height: 0, stableId: stableId, viewType: .singleItem, inset: NSEdgeInsets())
        PeerInfoCardAppearance.applyCardLayout(to: self)
        if !Thread.isMainThread, !requiresTextWidthUpdates {
            let presentation = theme
            cachedRecord = (ObjectIdentifier(presentation), width, Self.makeRecord(session: session, cards: cards, draft: nil, presentation: presentation, customTheme: contactEditPalette(presentation)))
        }
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        rows.filter { $0.width != width }.forEach { _ = $0.makeSize(width, oldWidth: oldWidth) }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    func contactEditPalette(_ presentation: TelegramPresentationTheme) -> PeerInfoRowTheme? {
        guard let contactPalette else { return editTheme }
        let key = ObjectIdentifier(presentation)
        if let cachedContactPalette, cachedContactPalette.themeKey == key { return cachedContactPalette.palette }
        let palette = contactPalette(presentation)
        cachedContactPalette = (key, palette)
        return palette
    }

    func record(peerText: PeerInfoProfileRowText, seedFromDraft: Bool = false) -> Value {
        let currentTheme = theme, themeKey = ObjectIdentifier(currentTheme), draft = seedFromDraft ? editing?.draft() : nil
        peerText.keepInfoLabels(Set(footers.values.map(\.kind.rawValue)))
        let canCache = !requiresTextWidthUpdates && draft == nil
        if canCache, let cachedRecord, cachedRecord.themeKey == themeKey, cachedRecord.width == width { return cachedRecord.value }
        let actionRows = PeerInfoEditActionRecords.cards(cards, models: rows, peerText: peerText)
        let fieldFooters: [Int: Value] = Dictionary(uniqueKeysWithValues: cards.compactMap { card in
            guard let index = card.footerIndex, let footer = footers[index] else { return nil }
            return (index, footer.record(index: index, text: peerText))
        })
        let value = Self.makeRecord(session: session, cards: cards, draft: draft, presentation: currentTheme, customTheme: contactEditPalette(currentTheme), actionRows: actionRows, fieldFooters: fieldFooters)
        if canCache { cachedRecord = (themeKey, width, value) }
        return value
    }

    static func makeRecord(session: Int, cards: [PeerInfoEditCard], draft: Value?, presentation: TelegramPresentationTheme,
                           customTheme: PeerInfoRowTheme? = nil, actionRows: [Int: [Value]] = [:], fieldFooters: [Int: Value] = [:]) -> Value {
        let colors = presentation.colors
        let customPalette: Value = customTheme.map { custom in
            .record(["text": .string(PeerInfoLoomRowsItem.hex(custom.textColor)), "border": .string(PeerInfoLoomRowsItem.hex(custom.borderColor)),
                     "grayText": .string(PeerInfoLoomRowsItem.hex(custom.grayTextColor)), "matchesGrayText": .bool(custom.grayTextColor == colors.grayText),
                     "red": .string(PeerInfoLoomRowsItem.hex(custom.redColor)), "matchesRedUI": .bool(custom.redColor == colors.redUI),
                     "backgroundAlpha": .double(Double(custom.backgroundColor.alphaComponent)), "accent": .string(PeerInfoLoomRowsItem.hex(custom.accentColor)),
                     "indicator": .string(PeerInfoLoomRowsItem.hex(custom.indicatorColor)), "background": .string(PeerInfoLoomRowsItem.hex(custom.backgroundColor))])
        } ?? .null
        return .record([
            "session": .int(session), "draft": draft ?? .null,
            "cards": .list(cards.enumerated().map { index, card in
                var values: LoomRecord = ["id": .int(card.section), "fields": .list(card.fields.map(\.record))]
                values["peerKind"] = card.peerKind.map(Value.string)
                values["rows"] = card.rowRange.map { _ in .list(actionRows[index] ?? []) }
                values["gapHeight"] = card.gapHeight.map { .double(Double($0)) }
                values["footerRow"] = card.footerIndex.flatMap { fieldFooters[$0] }
                return .record(values)
            }),
            "customPalette": customPalette, "plainList": .bool(colors.listBackground == colors.background),
            "cornerRadius": .double(Double(PeerInfoCardAppearance.cardLayout.cornerRadius)),
        ])
    }
}
