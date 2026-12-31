import Foundation
import PlatformServices
import HostedRows
import InputDataUI
import InputView
import InputTextView
import LoomCore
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

extension PeerInfoEntry {
    var editorFact: Value {
        var input = placement.input ?? [:]
        input["key"] = .int(1_000_000 + (stableId.hashValue & 0xffffff))
        input["kind"] = placement.action.map { .string($0.rawValue) }
        input["section"] = rows.isEmpty ? .int(placement.section) : nil
        if input["text"] != nil { input["position"] = viewType.documentPosition }
        return .record(input)
    }

    var editField: PeerInfoEditField? {
        guard let input = placement.input, let id = input["id"]?.asString.flatMap(PeerInfoEditFieldId.init),
              let text = input["text"]?.asString else { return nil }
        return PeerInfoEditField(section: placement.section, id: id, peerKind: input["peer"]?.asString, text: text, viewType: viewType, entities: placement.noteEntities)
    }
}

struct PeerInfoEditEditing {
    let draft: () -> Value?
    private let onInput: (PeerInfoEditFieldId, String, Value?) -> Void

    init(draft: @escaping () -> Value?, input: @escaping (PeerInfoEditFieldId, String, Value?) -> Void) {
        (self.draft, self.onInput) = (draft, input)
    }

    init?<Context: AccountContextProtocol>(_ arguments: PeerInfoArguments<Context>, session: Int) {
        if let arguments = arguments as? UserInfoArguments<Context> {
            self.draft = { [weak arguments] in
                guard let arguments, let state = arguments.state as? UserInfoState,
                      arguments.acceptsLoomEditInput(session: session, savingData: state.savingData),
                      let draft = state.editingState else { return nil }
                return .record(draft.texts)
            }
            self.onInput = { [weak arguments] id, text, entities in
                guard let arguments, let state = arguments.state as? UserInfoState,
                      arguments.acceptsLoomEditInput(session: session, savingData: state.savingData),
                      var current = state.editingState else { return }
                switch id {
                case .firstName: current.editingFirstName = text
                case .lastName: current.editingLastName = text
                case .note: current.editingNotes = .init(text: text, entities: ChatTextRecords.messageEntities(text, entities))
                case .title, .about: return
                }
                arguments.updateEditingNames(firstName: current.editingFirstName, lastName: current.editingLastName, notes: current.editingNotes, refreshRows: false)
            }
        } else if let managed = arguments as? PeerInfoManagedArguments<Context> {
            self.draft = { [weak managed] in
                guard let managed, managed.loomEditSession == session, let state = managed.state as? PeerInfoManagedState,
                      managed.acceptsLoomEditInput(session: session, savingData: state.savingData),
                      let draft = state.editingState else { return nil }
                return .record(draft.texts)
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

struct PeerInfoEditBlock: Equatable {
    let session: Int, rows: [PeerInfoEntry], editor: LoomRecord, actionRange: Range<Int>, environment: LoomUIEnvironment?

    var isStandaloneFooter: Bool { rows.count == 1 && rows[0].placement.action == .standaloneFooter }

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.session == rhs.session, lhs.environment === rhs.environment, lhs.actionRange == rhs.actionRange,
              lhs.rows.count == rhs.rows.count else { return false }
        return lhs.rows.indices.allSatisfy { index in
            let a = lhs.rows[index], b = rhs.rows[index]
            guard a.stableId == b.stableId else { return false }
            if lhs.actionRange.contains(index) { return a == b }
            if let first = a.editField, let second = b.editField { return first.matchesLayout(of: second) }
            return a.placement.input == b.placement.input
        }
    }

    static func replace<Context: AccountContextProtocol>(_ entries: [PeerInfoEntry], arguments: PeerInfoArguments<Context>, mainPeer: EnginePeer?, peerIsContact: Bool) -> [PeerInfoEntry] {
        let environment = (arguments.context as? LoomUIContextProviding)?.loomUI
        if let state = arguments.state as? PeerInfoManagedState {
            return fold(entries, enabled: state.editingState != nil, environment: environment, session: arguments.loomEditSession) { $0.item($1, $2, arguments) }
        }
        guard (arguments.state as? UserInfoState)?.editingState != nil,
              let peer = mainPeer?._asPeer() as? TelegramUser, peer.id != arguments.context.peerId, arguments.peerId == peer.id else { return entries }
        let isContact = PeerInfoProfileHeader<Context>.usesContactEditor(isContact: peerIsContact, mainPeer: peer)
        return fold(entries, enabled: peer.botInfo.map { $0.flags.contains(.canEdit) } ?? isContact, includesNotes: isContact, environment: environment, session: arguments.loomEditSession) { $0.item($1, $2, arguments) }
    }

    static func fold(_ entries: [PeerInfoEntry], enabled: Bool = true, includesNotes: Bool = false,
                     environment: LoomUIEnvironment?, session: Int, build: @escaping (Self, AnyHashable, NSSize) -> HostedRowItem) -> [PeerInfoEntry] {
        guard enabled, !entries.isEmpty else { return entries }
        let data: Value = .record(["rows": .list(entries.map(\.editorFact)), "notes": .bool(includesNotes)])
        guard let blocks = PeerInfoStructure.resolve("editorBlocks", data).asList else { return entries }
        var result: [PeerInfoEntry] = [], start = 0
        for case let .record(block) in blocks {
            guard let end = block["end"]?.asInt, start < end, end <= entries.count else { return entries }
            let run = Array(entries[start ..< end])
            guard let cards = block["cards"]?.asList else { return entries }
            if cards.isEmpty { result.append(contentsOf: run) } else {
                guard let section = PeerInfoHeaderInk.record(cards.first)["id"]?.asInt else { return entries }
                let last = PeerInfoHeaderInk.record(cards.last)
                let from = last["from"]?.asInt ?? run.count, to = last["to"]?.asInt ?? run.count
                guard from >= 0, from <= to, to <= run.count else { return entries }
                let block = Self(session: session, rows: run, editor: ["cards": .list(cards)], actionRange: from ..< to, environment: environment)
                let id = block.isStandaloneFooter ? run[0].stableId : AnyHashable(60_000 + section)
                result.append(PeerInfoEntry(rows: run, content: .init([block], id: id) { build(block, id, $1) }))
            }
            start = end
        }
        return start == entries.count ? result : entries
    }

    static func input<Context: AccountContextProtocol>(_ arguments: PeerInfoArguments<Context>) -> PeerInfoEntry.Content {
        .init { entry, size in
            let block = Self(session: arguments.loomEditSession, rows: [entry], editor: ["single": entry.editorFact],
                             actionRange: 1 ..< 1, environment: (arguments.context as? LoomUIContextProviding)?.loomUI)
            return block.item(entry.stableId, size, arguments)
        }
    }

    func item<Context: AccountContextProtocol>(_ stableId: AnyHashable, _ size: NSSize, _ arguments: PeerInfoArguments<Context>) -> HostedRowItem {
        guard let environment, editor["single"] == nil || rows[0].editField != nil else { return PeerInfoRowItem(size, height: 0, stableId: stableId.hashValue) }
        return PeerInfoLoomEditItem(size, stableId: stableId.hashValue, context: arguments.context, environment: environment, block: self,
                                    editing: isStandaloneFooter ? nil : PeerInfoEditEditing(arguments, session: session),
                                    editSession: isStandaloneFooter ? nil : arguments.loomEditSession(matching: session))
    }
}

struct PeerInfoEditFocusOrigin {
    private let window: ObjectIdentifier, responder: ObjectIdentifier?
    init(_ window: LoomHostWindow) { (self.window, self.responder) = (ObjectIdentifier(window), window.focusTarget.map(ObjectIdentifier.init)) }
    func matches(_ window: LoomHostWindow) -> Bool { self.window == ObjectIdentifier(window) && responder == window.focusTarget.map(ObjectIdentifier.init) }
}

final class PeerInfoEditSession {
    let id: Int
    var hasMountedLoom = false, hasPendingLoomSubmission = false
    var refusedField: PeerInfoEditFieldId?
    var focusOriginAfterRelease: PeerInfoEditFocusOrigin?
    init(id: Int) { self.id = id }
    func acceptsInput(savingData: Bool) -> Bool { !hasPendingLoomSubmission && !savingData }
    func finishSubmission() -> Bool { guard hasPendingLoomSubmission else { return false }; hasPendingLoomSubmission = false; return true }
    static func saving(_ requests: [Signal<Never, UpdateError>]) -> Signal<Never, UpdateError> {
        combineLatest(requests.map { $0 |> map { _ -> Bool in } |> then(.single(false)) |> `catch` { _ -> Signal<Bool, NoError> in .single(true) } })
            |> castError(UpdateError.self) |> mapToSignal { $0.contains(true) ? .fail(.generic) : .complete() }
    }
    func observeCancellation<T, E>(_ signal: Signal<T, E>, cancelled: @escaping () -> Void) -> Signal<T, E> {
        withState(signal |> deliverOnMainQueue, { Atomic(value: false) }, error: { _, done in _ = done.swap(true) }, completed: { _ = $0.swap(true) }, disposed: { done in
            guard !done.swap(true) else { return }
            DispatchQueue.main.async(execute: cancelled)
        })
    }
}

final class PeerInfoLoomEditItem: PeerInfoRowItem {
    let context: any AccountContextProtocol, environment: LoomUIEnvironment, session: Int
    let editing: PeerInfoEditEditing?, editSession: PeerInfoEditSession?
    private let editor: LoomRecord, rows: [PeerInfoRowItem], actionRange: Range<Int>
    let avatarPeers: [EnginePeer], footers: [Int: PeerInfoEditFooterItem]
    let expectedFields: [PeerInfoEditFieldId]
    private let noteEntities: [MessageTextEntity]
    var contentHeight: CGFloat?

    var isStandaloneFooter: Bool { rows.count == 1 && footers[0] != nil }
    override var height: CGFloat { contentHeight ?? rows.reduce(0) { $0 + $1.height } }
    func actionRowId(stableId: AnyHashable) -> String? {
        actionRange.first { rows[$0].stableId == stableId }.map { "row:a\($0)" }
    }
    func tapAction(_ index: Int) {
        if index < 0 { if isStandaloneFooter { footers[0]?.openOnlyLink() } }
        else if actionRange.contains(index) { rows[index].action() }
    }
    func openLink(_ value: String) { if let link = linkValue(value) { LinkHooks.openLink(link) } }
    func linkValue(_ value: String) -> Any? { footers.values.lazy.compactMap { $0.linkValues[value] }.first }

    init(_ size: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, environment: LoomUIEnvironment,
         block: PeerInfoEditBlock, editing: PeerInfoEditEditing?, editSession: PeerInfoEditSession? = nil) {
        var fields: [PeerInfoEditFieldId] = [], entities: [MessageTextEntity] = []
        let rows: [PeerInfoRowItem] = block.rows.map { entry in
            if let field = entry.editField {
                fields.append(field.id)
                if field.id == .note { entities = field.entities }
                return field.row(size, stableId: entry.stableId.hashValue)
            }
            guard let model = entry.row(size) else { return PeerInfoRowItem(size, height: 0, stableId: entry.stableId.hashValue, viewType: .separator) }
            if let height = model.profileRole["height"]?.asFiniteDouble { model.documentHeight = CGFloat(height) }
            return model
        }
        (self.context, self.environment, self.session, self.rows) = (context, environment, block.session, rows)
        editor = block.editor
        actionRange = block.actionRange
        (expectedFields, noteEntities) = (fields, entities)
        self.avatarPeers = rows.compactMap { ($0 as? PeerInfoActionRowItem)?.avatarPeer }
        self.footers = Dictionary(uniqueKeysWithValues: rows.enumerated().compactMap { i, r in (r as? PeerInfoEditFooterItem).map { (i, $0) } })
        (self.editing, self.editSession) = (editing, editSession)
        rows.forEach(PeerInfoCardAppearance.applyCardLayout(to:))
        super.init(size, height: 0, stableId: stableId, viewType: .singleItem, inset: PlatformEdgeInsets())
        PeerInfoCardAppearance.applyCardLayout(to: self)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        rows.filter { $0.width != width }.forEach { _ = $0.makeSize(width, oldWidth: oldWidth) }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    func record(peerText: PeerInfoProfileRowText, seedFromDraft: Bool, key: String, width: CGFloat, look: Value, coloured: Bool) -> Value {
        peerText.keepInfoLabels(Set(footers.values.map(\.kind.rawValue)))
        let colors = theme.colors
        var record = editor
        record["session"] = .int(session)
        record["draft"] = seedFromDraft ? editing?.draft() : nil
        record["key"] = .string(key)
        record["width"] = .double(Double(width))
        record["look"] = look
        record["coloured"] = .bool(coloured)
        record["plainList"] = .bool(colors.listBackground == colors.background)
        record["cornerRadius"] = .double(Double(PeerInfoCardAppearance.cardLayout.cornerRadius))
        if record["draft"] == nil && !noteEntities.isEmpty { record["noteEntities"] = ChatTextRecords.records(noteEntities) }
        let fieldCard = editor["cards"]?.asList?.dropLast(actionRange.isEmpty ? 0 : 1).last
        if let index = PeerInfoHeaderInk.record(fieldCard)["footerIndex"]?.asInt, let footer = footers[index] {
            record["footerRow"] = footer.record(index: index, text: peerText)
        }
        if !actionRange.isEmpty {
            record["actions"] = .list(actionRange.map { index in
                footers[index]?.record(index: index, text: peerText) ?? rows[index].editRecord(index: index)
            })
        }
        return .record(record)
    }
}
