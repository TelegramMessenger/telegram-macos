import Cocoa
import HostedRows
import InputDataUI
import InputTextView
import Localization
import LoomCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

enum PeerInfoEditFieldId: String {
    case firstName
    case lastName
    case note
    case title
    case about
}

enum PeerInfoEditPeerKind: String {
    case user
    case bot
    case group
    case channel
}

enum PeerInfoEditDraft {
    case names(UserInfoEditingState)
    case info(title: String?, about: String)

    var noteEntities: [MessageTextEntity] {
        guard case let .names(draft) = self else { return [] }
        return draft.editingNotes?.entities ?? []
    }
}

struct PeerInfoEditField {
    let section: Int
    let id: PeerInfoEditFieldId
    var peerKind: PeerInfoEditPeerKind? = nil
    let text: String
    let viewType: PeerInfoViewType
    var entities: [MessageTextEntity] = []

    func matchesLayout(of other: Self) -> Bool {
        section == other.section && id == other.id && peerKind == other.peerKind && viewType == other.viewType
    }

    private func seedText(from draft: PeerInfoEditDraft?) -> String? {
        switch (id, draft) {
        case let (.firstName, .names(draft)): return draft.editingFirstName
        case let (.lastName, .names(draft)): return draft.editingLastName
        case let (.note, .names(draft)): return draft.editingNotes?.text
        case let (.title, .info(title, _)): return title
        case let (.about, .info(_, about)): return about
        default: return text
        }
    }

    func matchesDraft(_ draft: PeerInfoEditDraft) -> Bool {
        let matchesText = seedText(from: draft).map { $0 == text } ?? (id == .title || text.isEmpty)
        return matchesText && (id != .note || entities == draft.noteEntities)
    }

    func record(draft: PeerInfoEditDraft?) -> Value {
        let seed = seedText(from: draft)
        var values: LoomRecord = [
            "id": .string(id.rawValue), "text": seed.map(Value.string) ?? .null,
            "position": .string(viewType == .legacy ? "legacy" : viewType.position.rawValue),
        ]
        if id == .title, seed == nil { values["peerTitle"] = .string(text) }
        if let peerKind { values["peerKind"] = .string(peerKind.rawValue) }
        if id == .note {
            values["entities"] = LoomRichText.records(draft?.noteEntities ?? entities)
        }
        return .record(values)
    }
}

struct PeerInfoEditCard {
    let section: Int
    let fields: [PeerInfoEditField]
    var gapHeight: CGFloat? = nil
    var peerKind: PeerInfoEditPeerKind? = nil
    var footerIndex: Int? = nil
    var rowRange: Range<Int>? = nil

    func matchesLayout(of other: Self) -> Bool {
        section == other.section && gapHeight == other.gapHeight && peerKind == other.peerKind && footerIndex == other.footerIndex && rowRange == other.rowRange && fields.count == other.fields.count &&
            zip(fields, other.fields).allSatisfy { $0.matchesLayout(of: $1) }
    }
}

protocol PeerInfoEditFieldProviding {
    var editField: PeerInfoEditField? { get }
    var editSectionGap: (section: Int, height: CGFloat)? { get }
    var editNotesFooterSection: Int? { get }
}

extension UserInfoEntry: PeerInfoEditFieldProviding {
    var editField: PeerInfoEditField? {
        switch self {
        case let .setFirstName(section, text, viewType):
            return PeerInfoEditField(section: section, id: .firstName, text: text, viewType: viewType)
        case let .setLastName(section, text, isBot, viewType):
            return PeerInfoEditField(section: section, id: .lastName, peerKind: isBot ? .bot : .user, text: text, viewType: viewType)
        case let .setNotes(section, note, viewType):
            return PeerInfoEditField(section: section, id: .note, text: note.text, viewType: viewType, entities: note.entities)
        default:
            return nil
        }
    }

    var editSectionGap: (section: Int, height: CGFloat)? {
        guard case let .section(section) = self else { return nil }
        return (section, PeerInfoView<Context>.profileSectionSpacing)
    }

    var editNotesFooterSection: Int? {
        guard case let .setNotesInfo(section, _) = self else { return nil }
        return section
    }
}

protocol PeerInfoEditInfoRow {
    var editField: PeerInfoEditField? { get }
    var editInfoFooter: (section: Int, peer: PeerInfoEditPeerKind)? { get }
}

extension GroupInfoEntry: PeerInfoEditInfoRow {
    var editField: PeerInfoEditField? {
        switch self {
        case let .setTitle(section, text, viewType):
            return PeerInfoEditField(section: section, id: .title, peerKind: .group, text: text, viewType: viewType)
        case let .groupDescriptionSetup(section, text, viewType):
            return PeerInfoEditField(section: section, id: .about, text: text, viewType: viewType)
        default:
            return nil
        }
    }

    var editInfoFooter: (section: Int, peer: PeerInfoEditPeerKind)? {
        guard case let .groupAboutDescription(section, _) = self else { return nil }
        return (section, .group)
    }
}

extension ChannelInfoEntry: PeerInfoEditInfoRow {
    var editField: PeerInfoEditField? {
        switch self {
        case let .setTitle(section, text, viewType):
            return PeerInfoEditField(section: section.rawValue, id: .title, peerKind: .channel, text: text, viewType: viewType)
        case let .aboutInput(section, text, viewType):
            return PeerInfoEditField(section: section.rawValue, id: .about, text: text, viewType: viewType)
        default:
            return nil
        }
    }

    var editInfoFooter: (section: Int, peer: PeerInfoEditPeerKind)? {
        guard case let .aboutDesc(section, _) = self else { return nil }
        return (section.rawValue, .channel)
    }
}

extension PeerInfoLoomEditEntry {
    static func replace<Context: AccountContextProtocol>(_ entries: [PeerInfoEntry], arguments: PeerInfoArguments<Context>, view: PeerView) -> [PeerInfoEntry] {
        let environment = (arguments.context as? LoomUIContextProviding)?.loomUI
        if let state = arguments.state as? GroupInfoState {
            let info = replaceInfo(entries, enabled: true, editing: state.editingState != nil,
                                   environment: environment, session: arguments.loomEditSession)
            return foldActions(info, enabled: state.editingState != nil, theme: nil,
                               environment: environment, session: arguments.loomEditSession)
        }
        if let state = arguments.state as? ChannelInfoState {
            let info = replaceInfo(entries, enabled: true, editing: state.editingState != nil,
                                   environment: environment, session: arguments.loomEditSession)
            return foldActions(info, enabled: state.editingState != nil, theme: nil,
                               environment: environment, session: arguments.loomEditSession)
        }
        guard (arguments.state as? UserInfoState)?.editingState != nil,
              let peer = peerViewMainPeer(view) as? TelegramUser,
              peer.id != arguments.context.peerId,
              arguments.peerId == peer.id else { return entries }
        let isContact = PeerInfoHeadItem<Context>.usesContactEditor(for: view)
        let contactEditTheme: PeerInfoRowTheme?
        if isContact {
            let edge = PeerInfoHeadItem<Context>.nameColor(peer) == nil ? nil : PeerInfoHeadItem<Context>.profileGradient(for: peer, context: arguments.context, dark: theme.colors.isDark).last
            contactEditTheme = PeerInfoCardAppearance.contactEditTheme(edge: edge)
        } else {
            contactEditTheme = nil
        }
        let names = replace(entries, enabled: true, editing: true, peer: peer, isContact: isContact,
                            theme: contactEditTheme, environment: environment, session: arguments.loomEditSession)
        let eligible = peer.botInfo.map { $0.flags.contains(.canEdit) } ?? isContact
        return foldActions(names, enabled: eligible, theme: contactEditTheme, environment: environment,
                           session: arguments.loomEditSession, contactEditPeer: contactEditTheme == nil ? nil : peer)
    }

    static func replace(_ entries: [PeerInfoEntry], enabled: Bool, editing: Bool, peer: TelegramUser, isContact: Bool,
                        theme: PeerInfoRowTheme?, environment: LoomUIEnvironment?, session: Int) -> [PeerInfoEntry] {
        guard enabled, editing,
              peer.botInfo.map({ $0.flags.contains(.canEdit) }) ?? isContact else { return entries }
        return fold(entries, includesNotes: isContact, theme: theme, environment: environment, session: session,
                    contactEditPeer: theme == nil ? nil : peer)
    }

    static func fold(_ entries: [PeerInfoEntry], includesNotes: Bool, theme: PeerInfoRowTheme?, environment: LoomUIEnvironment?,
                     session: Int, contactEditPeer: TelegramUser? = nil) -> [PeerInfoEntry] {
        for index in entries.indices.dropLast() {
            guard let first = (entries[index] as? PeerInfoEditFieldProviding)?.editField, first.id == .firstName,
                  let last = (entries[index + 1] as? PeerInfoEditFieldProviding)?.editField, last.id == .lastName,
                  first.section == last.section else { continue }
            var end = index + 2
            var cards = [PeerInfoEditCard(section: first.section, fields: [first, last])]
            if includesNotes, end + 2 < entries.count,
               let gap = (entries[end] as? PeerInfoEditFieldProviding)?.editSectionGap, gap.section == first.section,
               let note = (entries[end + 1] as? PeerInfoEditFieldProviding)?.editField, note.id == .note,
               note.section == gap.section + 1,
               (entries[end + 2] as? PeerInfoEditFieldProviding)?.editNotesFooterSection == note.section {
                cards.append(PeerInfoEditCard(section: note.section, fields: [note], gapHeight: gap.height,
                                              footerIndex: end + 2 - index))
                end += 3
            }
            let range = index ..< end
            let block = PeerInfoLoomEditEntry(session: session, rows: Array(entries[range]), cards: cards,
                                             contactEditTheme: theme, environment: environment, contactEditPeer: contactEditPeer)
            var result = entries
            result.replaceSubrange(range, with: [block])
            return result
        }
        return entries
    }

    static func replaceInfo(_ entries: [PeerInfoEntry], enabled: Bool, editing: Bool,
                            environment: LoomUIEnvironment?, session: Int) -> [PeerInfoEntry] {
        guard enabled, editing,
              let start = entries.firstIndex(where: { ($0 as? PeerInfoEditInfoRow)?.editField != nil }) else { return entries }
        let fields = entries[start...].prefix(while: { ($0 as? PeerInfoEditInfoRow)?.editField != nil })
            .compactMap { ($0 as? PeerInfoEditInfoRow)?.editField }
        let footerIndex = start + fields.count
        guard fields.map(\.id) == [.title, .about] || fields.count == 1,
              footerIndex < entries.count,
              let footer = (entries[footerIndex] as? PeerInfoEditInfoRow)?.editInfoFooter,
              fields.allSatisfy({ $0.section == footer.section }) else { return entries }

        let range = start...footerIndex
        let card = PeerInfoEditCard(section: footer.section, fields: fields, peerKind: footer.peer, footerIndex: fields.count)
        let block = PeerInfoLoomEditEntry(session: session, rows: Array(entries[range]), cards: [card],
                                         contactEditTheme: nil, environment: environment)
        var result = entries
        result.replaceSubrange(range, with: [block])
        return result
    }
}

struct PeerInfoEditEditing {
    let draft: () -> PeerInfoEditDraft?
    private let update: (PeerInfoEditDraft, PeerInfoEditFieldId, String, Value?) -> Void

    init(draft: @escaping () -> UserInfoEditingState?, updateEditingNames: @escaping (UserInfoEditingState) -> Void) {
        self.draft = { draft().map(PeerInfoEditDraft.names) }
        self.update = { draft, id, text, entities in
            guard case let .names(current) = draft else { return }
            switch id {
            case .firstName:
                updateEditingNames(current.withUpdatedEditingFirstNameText(text))
            case .lastName:
                updateEditingNames(current.withUpdatedEditingLastNameText(text))
            case .note:
                let note = CachedUserData.Note(text: text, entities: LoomRichText.messageEntities(text, entities))
                updateEditingNames(current.withUpdatedEditingNotesText(note))
            case .title, .about:
                break
            }
        }
    }

    init(session: Int, currentSession: @escaping () -> Int?, infoDraft: @escaping () -> PeerInfoEditDraft?,
         updateTitle: @escaping (String) -> Void, updateAbout: @escaping (String) -> Void) {
        self.draft = {
            guard currentSession() == session else { return nil }
            return infoDraft()
        }
        self.update = { _, id, text, _ in
            switch id {
            case .title: updateTitle(text)
            case .about: updateAbout(text)
            case .firstName, .lastName, .note: break
            }
        }
    }

    init?<Context: AccountContextProtocol>(_ arguments: PeerInfoArguments<Context>, session: Int) {
        if let arguments = arguments as? UserInfoArguments<Context> {
            self.init(draft: { [weak arguments] in
                guard let arguments, let state = arguments.state as? UserInfoState,
                      arguments.acceptsLoomEditInput(session: session, savingData: state.savingData) else { return nil }
                return state.editingState
            }, updateEditingNames: { [weak arguments] draft in
                arguments?.updateEditingNames(firstName: draft.editingFirstName, lastName: draft.editingLastName,
                                              notes: draft.editingNotes, refreshRows: false)
            })
        } else if let arguments = arguments as? GroupInfoArguments<Context> {
            self.init(session: session, currentSession: { [weak arguments] in arguments?.loomEditSession }, infoDraft: { [weak arguments] in
                guard let arguments, let state = arguments.state as? GroupInfoState,
                      arguments.acceptsLoomEditInput(session: session, savingData: state.savingData),
                      let draft = state.editingState else { return nil }
                return .info(title: draft.editingName, about: draft.editingDescriptionText)
            }, updateTitle: { [weak arguments] in arguments?.updateEditingName($0, refreshRows: false) },
               updateAbout: { [weak arguments] in arguments?.updateEditingDescriptionText($0, refreshRows: false) })
        } else if let arguments = arguments as? ChannelInfoArguments<Context> {
            self.init(session: session, currentSession: { [weak arguments] in arguments?.loomEditSession }, infoDraft: { [weak arguments] in
                guard let arguments, let state = arguments.state as? ChannelInfoState,
                      arguments.acceptsLoomEditInput(session: session, savingData: state.savingData),
                      let draft = state.editingState else { return nil }
                return .info(title: draft.editingName, about: draft.editingDescriptionText)
            }, updateTitle: { [weak arguments] in arguments?.updateEditingName($0, refreshRows: false) },
               updateAbout: { [weak arguments] in arguments?.updateEditingDescriptionText($0, refreshRows: false) })
        } else {
            return nil
        }
    }

    func input(id: PeerInfoEditFieldId, text: String, entities: Value?) {
        guard let current = draft() else { return }
        update(current, id, text, entities)
    }
}

extension PeerInfoEditSession {
    func observeCancellation<T, E>(_ signal: Signal<T, E>, cancelled: @escaping () -> Void) -> Signal<T, E> {
        withState(signal |> deliverOnMainQueue, { Atomic(value: false) }, error: { _, terminated in
            _ = terminated.swap(true)
        }, completed: { terminated in
            _ = terminated.swap(true)
        }, disposed: { terminated in
            guard !terminated.swap(true) else { return }
            DispatchQueue.main.async(execute: cancelled)
        })
    }
}

enum PeerInfoEditLoomLibrary {
    static func rowModels<Context: AccountContextProtocol>(
        _ rows: [PeerInfoEntry],
        initialSize: NSSize,
        arguments: PeerInfoArguments<Context>,
        contactEditTheme: PeerInfoRowTheme?
    ) -> [PeerInfoRowItem] {
        rows.map { row -> PeerInfoRowItem in
            let field = (row as? PeerInfoEditFieldProviding)?.editField ?? (row as? PeerInfoEditInfoRow)?.editField
            if let field, field.id != .note {
                return PeerInfoEditFieldModel(initialSize, stableId: row.stableId.hashValue, field: field)
            }
            if let group = row as? GroupInfoEntry<Context> {
                switch group {
                case let .forumInfo(_, text, viewType):
                    return PeerInfoEditFooterItem(initialSize, stableId: row.stableId.hashValue,
                                                  kind: .topicsFooter, text: text, viewType: viewType)
                case let .groupAboutDescription(_, viewType):
                    return PeerInfoEditFooterItem(initialSize, stableId: row.stableId.hashValue, kind: .aboutFooter,
                                                  text: L.peerInfo.setAboutDescription, viewType: viewType)
                default:
                    break
                }
            }
            if let channel = row as? ChannelInfoEntry<Context> {
                switch channel {
                case let .discussionDesc(_, viewType):
                    return PeerInfoEditFooterItem(initialSize, stableId: row.stableId.hashValue, kind: .discussionFooter,
                                                  text: L.peerInfo.discussionDesc, viewType: viewType)
                case let .aboutDesc(_, viewType):
                    return PeerInfoEditFooterItem(initialSize, stableId: row.stableId.hashValue, kind: .aboutFooter,
                                                  text: L.channel.descriptionHolderDescrpiton, viewType: viewType)
                default:
                    break
                }
            }
            let item: HostedRowItem
            if let row = row as? UserInfoEntry<Context>, let arguments = arguments as? UserInfoArguments<Context> {
                switch row {
                case let .setPhotoInfo(_, text, viewType):
                    return PeerInfoEditFooterItem(initialSize, stableId: row.stableId.hashValue, kind: .photoFooter,
                                                  text: text, viewType: viewType, textColor: contactEditTheme?.grayTextColor ?? theme.colors.listGrayText)
                case let .botEditInfo(_, viewType):
                    return PeerInfoEditFooterItem(initialSize, stableId: row.stableId.hashValue, kind: .botFooter,
                                                  text: L.peerInfo.botEditInfo, viewType: viewType,
                                                  linkAction: { _ in arguments.openBotfather() })
                case let .setNotesInfo(_, viewType):
                    return PeerInfoEditFooterItem(initialSize, stableId: row.stableId.hashValue, kind: .notesFooter,
                                                  text: L.peerInfo.notesDescription, viewType: viewType,
                                                  textColor: contactEditTheme?.grayTextColor ?? theme.colors.listGrayText,
                                                  linkAction: { _ in })
                default:
                    break
                }
                item = row.item(initialSize: initialSize, arguments: arguments, contactEditTheme: contactEditTheme)
            } else {
                item = row.item(initialSize: initialSize, arguments: arguments)
            }
            return item as? PeerInfoRowItem ?? PeerInfoRowItem(initialSize, height: 0, stableId: row.stableId.hashValue, viewType: .separator)
        }
    }

    static func record(session: Int, cards: [PeerInfoEditCard], draft: PeerInfoEditDraft?, presentation: TelegramPresentationTheme,
                       customTheme: PeerInfoRowTheme? = nil, actionRows: [Int: [Value]] = [:], fieldFooters: [Int: Value] = [:]) -> Value {
        let colors = presentation.colors
        let palette: Value = .record([
            "text": .string(PeerInfoLoomRowsItem.hex(colors.text)),
            "border": .string(PeerInfoLoomRowsItem.hex(colors.border)),
            "grayIcon": .string(PeerInfoLoomRowsItem.hex(colors.grayIcon)),
            "backgroundAlpha": .double(Double(colors.background.alphaComponent)),
        ])
        let customPalette = customTheme.map { custom in
            Value.record([
                "text": .string(PeerInfoLoomRowsItem.hex(custom.textColor)),
                "border": .string(PeerInfoLoomRowsItem.hex(custom.borderColor)),
                "grayText": .string(PeerInfoLoomRowsItem.hex(custom.grayTextColor)),
                "matchesGrayText": .bool(custom.grayTextColor == colors.grayText),
                "red": .string(PeerInfoLoomRowsItem.hex(custom.redColor)),
                "matchesRedUI": .bool(custom.redColor == colors.redUI),
                "backgroundAlpha": .double(Double(custom.backgroundColor.alphaComponent)),
            ])
        }
        return .record([
            "session": .int(session),
            "cards": .list(cards.enumerated().map { index, card in
                var values: LoomRecord = ["id": .int(card.section), "fields": .list(card.fields.map { $0.record(draft: draft) })]
                if let peer = card.peerKind {
                    values["peerKind"] = .string(peer.rawValue)
                }
                if card.rowRange != nil {
                    values["rows"] = .list(actionRows[index] ?? [])
                }
                if let gapHeight = card.gapHeight {
                    values["gapHeight"] = .double(Double(gapHeight))
                }
                if let index = card.footerIndex, let footer = fieldFooters[index] {
                    values["footerRow"] = footer
                }
                return .record(values)
            }),
            "palette": palette,
            "customPalette": customPalette ?? .null,
            "plainList": .bool(theme.colors.listBackground == theme.colors.background),
            "cornerRadius": .double(Double(PeerInfoCardAppearance.cardLayout.cornerRadius)),
        ])
    }
}
