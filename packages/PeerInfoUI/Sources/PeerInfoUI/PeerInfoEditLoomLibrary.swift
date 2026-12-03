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
    let placeholder: String
    let text: String
    let viewType: PeerInfoViewType
    var entities: [MessageTextEntity] = []

    func matchesLayout(of other: Self) -> Bool {
        section == other.section && id == other.id && placeholder == other.placeholder && viewType == other.viewType
    }

    private func text(in draft: PeerInfoEditDraft) -> String {
        switch (id, draft) {
        case let (.firstName, .names(draft)): return draft.editingFirstName ?? ""
        case let (.lastName, .names(draft)): return draft.editingLastName ?? ""
        case let (.note, .names(draft)): return draft.editingNotes?.text ?? ""
        case let (.title, .info(title, _)): return title ?? text
        case let (.about, .info(_, about)): return about
        default: return text
        }
    }

    func matchesDraft(_ draft: PeerInfoEditDraft) -> Bool {
        text == text(in: draft) && (id != .note || entities == draft.noteEntities)
    }

    func record(draft: PeerInfoEditDraft?) -> Value {
        var values: LoomRecord = [
            "id": .string(id.rawValue), "placeholder": .string(placeholder),
            "text": .string(draft.map(text(in:)) ?? text), "limit": .int(id == .note ? 128 : 255),
            "separator": .bool(viewType.hasBorder),
        ]
        PeerInfoEditActionRecords.addBackground(&values, viewType: viewType)
        if id == .note {
            values["entities"] = LoomRichText.records(draft?.noteEntities ?? entities)
        }
        return .record(values)
    }
}

struct PeerInfoEditCard {
    let section: Int
    let kind: String
    let fields: [PeerInfoEditField]
    var gapHeight: CGFloat = 0
    var footer: String? = nil
    var footerIndex: Int? = nil
    var rowRange: Range<Int>? = nil

    func matchesLayout(of other: Self) -> Bool {
        section == other.section && kind == other.kind && gapHeight == other.gapHeight && footer == other.footer && footerIndex == other.footerIndex && rowRange == other.rowRange && fields.count == other.fields.count &&
            zip(fields, other.fields).allSatisfy { $0.matchesLayout(of: $1) }
    }
}

protocol PeerInfoEditFieldProviding {
    var editField: PeerInfoEditField? { get }
    var editSectionGap: (section: Int, height: CGFloat)? { get }
    var editNotesFooter: (section: Int, text: String)? { get }
}

extension UserInfoEntry: PeerInfoEditFieldProviding {
    var editField: PeerInfoEditField? {
        switch self {
        case let .setFirstName(section, text, viewType):
            return PeerInfoEditField(section: section, id: .firstName, placeholder: L.peerInfo.firstNamePlaceholder, text: text, viewType: viewType)
        case let .setLastName(section, text, placeholder, viewType):
            return PeerInfoEditField(section: section, id: .lastName, placeholder: placeholder, text: text, viewType: viewType)
        case let .setNotes(section, note, placeholder, viewType):
            return PeerInfoEditField(section: section, id: .note, placeholder: placeholder, text: note.text, viewType: viewType, entities: note.entities)
        default:
            return nil
        }
    }

    var editSectionGap: (section: Int, height: CGFloat)? {
        guard case let .section(section) = self else { return nil }
        return (section, PeerInfoView<Context>.profileSectionSpacing)
    }

    var editNotesFooter: (section: Int, text: String)? {
        guard case let .setNotesInfo(section, text, _) = self else { return nil }
        return (section, text)
    }
}

protocol PeerInfoEditInfoRow {
    var editField: PeerInfoEditField? { get }
    var editInfoFooter: (section: Int, text: String)? { get }
}

extension GroupInfoEntry: PeerInfoEditInfoRow {
    var editField: PeerInfoEditField? {
        switch self {
        case let .setTitle(section, text, viewType):
            return PeerInfoEditField(section: section, id: .title, placeholder: L.peerInfo.groupTitlePleceholder, text: text, viewType: viewType)
        case let .groupDescriptionSetup(section, text, viewType):
            return PeerInfoEditField(section: section, id: .about, placeholder: L.peerInfo.aboutPlaceholder, text: text, viewType: viewType)
        default:
            return nil
        }
    }

    var editInfoFooter: (section: Int, text: String)? {
        guard case let .groupAboutDescription(section, _) = self else { return nil }
        return (section, L.peerInfo.setAboutDescription)
    }
}

extension ChannelInfoEntry: PeerInfoEditInfoRow {
    var editField: PeerInfoEditField? {
        switch self {
        case let .setTitle(section, text, viewType):
            return PeerInfoEditField(section: section.rawValue, id: .title, placeholder: L.peerInfo.channelTitlePleceholder, text: text, viewType: viewType)
        case let .aboutInput(section, text, viewType):
            return PeerInfoEditField(section: section.rawValue, id: .about, placeholder: L.peerInfo.aboutPlaceholder, text: text, viewType: viewType)
        default:
            return nil
        }
    }

    var editInfoFooter: (section: Int, text: String)? {
        guard case let .aboutDesc(section, _) = self else { return nil }
        return (section.rawValue, L.channel.descriptionHolderDescrpiton)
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
            var cards = [PeerInfoEditCard(section: first.section, kind: "names", fields: [first, last])]
            if includesNotes, end + 2 < entries.count,
               let gap = (entries[end] as? PeerInfoEditFieldProviding)?.editSectionGap, gap.section == first.section,
               let note = (entries[end + 1] as? PeerInfoEditFieldProviding)?.editField, note.id == .note,
               note.section == gap.section + 1,
               let footer = (entries[end + 2] as? PeerInfoEditFieldProviding)?.editNotesFooter, footer.section == note.section {
                cards.append(PeerInfoEditCard(section: note.section, kind: "notes", fields: [note], gapHeight: gap.height,
                                              footer: footer.text, footerIndex: end + 2 - index))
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
        let card = PeerInfoEditCard(section: footer.section, kind: "info", fields: fields, footer: footer.text, footerIndex: fields.count)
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
                case let .setNotesInfo(_, text, viewType):
                    return PeerInfoEditFooterItem(initialSize, stableId: row.stableId.hashValue, kind: .notesFooter,
                                                  text: text, viewType: viewType,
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
        let grayText = customTheme?.grayTextColor ?? colors.grayText
        let placeholder = grayText == colors.grayText ? "secondary" : PeerInfoLoomRowsItem.hex(grayText)
        let counterOverflow = customTheme?.redColor ?? colors.redUI
        let fill = customTheme?.backgroundColor ?? colors.background
        return .record([
            "session": .int(session),
            "cards": .list(cards.enumerated().map { index, card in
                var values: LoomRecord = ["id": .int(card.section), "kind": .string(card.kind), "fields": .list(card.fields.map { $0.record(draft: draft) })]
                if let rows = actionRows[index] {
                    values["rows"] = .list(rows)
                }
                if let footer = card.footer {
                    values["gapHeight"] = .double(Double(card.gapHeight))
                    values["footer"] = .string(footer)
                }
                if let index = card.footerIndex, let footer = fieldFooters[index] {
                    values["footerRow"] = footer
                }
                return .record(values)
            }),
            "shakeId": .string((cards.first?.kind == "info" ? PeerInfoEditFieldId.title : .firstName).rawValue),
            "emojiTint": .string(PeerInfoLoomRowsItem.hex(customTheme?.grayTextColor ?? colors.grayIcon)),
            "fill": .string(fill.alphaComponent == 0 ? "clear" : PeerInfoLoomRowsItem.hex(fill)),
            "fieldBackground": .string(fill.alphaComponent == 0 ? "#00000000" : "card"),
            "separator": .string(PeerInfoLoomRowsItem.hex(customTheme?.borderColor ?? colors.border)),
            "text": .string(PeerInfoLoomRowsItem.hex(customTheme?.textColor ?? colors.text)),
            "placeholder": .string(placeholder),
            "footerColor": .string(customTheme == nil && cards.first?.kind == "info" ? "listGray" : placeholder),
            "counterOverflow": .string(counterOverflow == colors.redUI ? "red" : PeerInfoLoomRowsItem.hex(counterOverflow)),
            "cornerRadius": .double(Double(PeerInfoCardAppearance.cardLayout.cornerRadius)),
        ])
    }
}
