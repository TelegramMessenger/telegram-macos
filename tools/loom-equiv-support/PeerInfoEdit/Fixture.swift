import AppKit
import LoomCore
import LoomTelegram

public enum PeerEditExample: String, CaseIterable {
    case empty, unknown, emptyActions, oneTitle, oneAbout, group, channel, customInfo
    case contact, bot, plainList, missingNotes, manyRows, counterThreshold, counterLimit

    public var input: [Value] {
        switch self {
        case .oneAbout: return ["about", "", []]
        case .group, .channel, .customInfo, .oneTitle: return ["title", "Edited", []]
        case .contact: return ["note", "Edit", [.record(["offset": 0, "length": 4, "type": "bold"])]]
        default: return ["firstName", "", []]
        }
    }

    public func library(longName: String, rtl: String) -> LoomLibraries {
        let library = LoomLibraries([LoomTelegramLibraries.peerEdit])
        library.implementSource("peerEdit.state") { _, call, push in
            let session = 7
            var cards: [PeerInfoEditCard] = []
            var draft: PeerInfoEditDraft?
            var palette: PeerInfoRowTheme?
            theme.colors.listBackground = self == .plainList ? theme.colors.background : .lightGray
            switch self {
            case .empty: break
            case .unknown:
                cards = [fieldlessCard(section: 0)]
            case .emptyActions:
                cards = [fieldlessCard(section: 0, rows: 0..<0)]
            case .group, .channel, .customInfo, .oneTitle, .oneAbout:
                var entries: [PeerInfoEntry]
                if self == .channel {
                    entries = [ChannelInfoEntry.setTitle(.info, rtl, .firstItem),
                               ChannelInfoEntry.aboutInput(.info, longName, .lastItem),
                               ChannelInfoEntry.aboutDesc(.info, .textBottomItem)]
                } else {
                    entries = []
                    if self != .oneAbout { entries.append(GroupInfoEntry.setTitle(0, "", self == .oneTitle ? .singleItem : .firstItem)) }
                    if self != .oneTitle { entries.append(GroupInfoEntry.groupDescriptionSetup(0, longName, self == .oneAbout ? .singleItem : .lastItem)) }
                    entries.append(GroupInfoEntry.groupAboutDescription(0, .textBottomItem))
                }
                draft = .info(title: nil, about: rtl)
                if self == .customInfo {
                    palette = PeerInfoRowTheme(backgroundColor: .white, grayTextColor: theme.colors.grayText,
                                               redColor: theme.colors.redUI)
                }
                cards = PeerInfoLoomEditEntry.replaceInfo(entries, enabled: true, editing: true, environment: nil, session: session)
                    .compactMap { $0 as? PeerInfoLoomEditEntry }.flatMap(\.cards)
            default:
                let first: String
                switch self {
                case .counterThreshold: first = String(repeating: "a", count: 170)
                case .counterLimit: first = String(repeating: "a", count: 255)
                default: first = longName
                }
                let notes = Note(text: rtl, entities: [.record(["type": "bold", "offset": 0, "length": 2])])
                let hasNotes = self == .contact || self == .plainList || self == .missingNotes
                let entries = fixtureUserRows(view: .init(isBot: self == .bot, peerIsContact: hasNotes),
                                              state: .init(editingState: .init(editingFirstName: first, editingLastName: rtl, editingNotes: notes)),
                                              positions: [self == .bot ? .legacy : .firstItem, self == .plainList ? .innerItem : .lastItem])
                if hasNotes {
                    palette = self == .contact ? PeerInfoRowTheme() : nil
                    draft = .names(.init(editingFirstName: self == .missingNotes ? nil : first, editingLastName: nil,
                                         editingNotes: self == .missingNotes ? nil : notes))
                }
                cards = PeerInfoLoomEditEntry.fold(entries, includesNotes: self != .bot, theme: palette, environment: nil, session: session)
                    .compactMap { $0 as? PeerInfoLoomEditEntry }.flatMap(\.cards)
            }
            var actionRows: [Int: [Value]] = [:]
            if self == .contact {
                actionRows[cards.count] = [.record(["id": "a5", "kind": "action", "index": 5, "height": 44,
                                                    "label": "Edit photo", "title": .record(["spans": [.record(["text": "Edit photo"])], "w": 80, "h": 16])])]
                cards.append(fieldlessCard(section: 3, rows: 5..<6))
            }
            var fieldFooters: [Int: Value] = [:]
            if self == .oneAbout || self == .missingNotes, let index = cards.last?.footerIndex {
                fieldFooters[index] = .record(["id": "shaped", "height": 23, "textX": 14, "textY": 5,
                                               "textWidth": 150, "textHeight": 16, "exposesLinks": true,
                                               "spans": [.record(["text": .string(rtl), "link": "notes"])]])
            }
            let value = PeerInfoEditLoomLibrary.record(session: session, cards: cards, draft: draft, presentation: theme,
                                                       customTheme: palette, actionRows: actionRows, fieldFooters: fieldFooters)
            guard case var .record(data) = value else { preconditionFailure() }
            data["key"] = "c7/"
            data["width"] = 300
            data["coloured"] = .bool(self == .contact)
            data["cardFill"] = "#ffffffff"
            let fields = (data["cards"]?.asList ?? []).flatMap { card -> [Value] in
                guard case let .record(values) = card else { return [] }
                return values["fields"]?.asList ?? []
            }
            push(.record(["session": .int(session), "fields": .list(fields)]))
            var editRow: LoomRecord = ["id": 7, "media": "peerinfo-row:7", "height": 540, "x": 10, "edit": .record(data)]
            if self == .emptyActions { editRow["ax"] = .record(["label": "Edit", "role": "button"]) }
            var rows: [Value] = [.record(editRow)]
            if self == .manyRows {
                rows += (8...166).map { id in
                    .record(["id": .int(id), "media": .string("peerinfo-row:\(id)"), "height": .int(44), "gap": .bool(id.isMultiple(of: 8))])
                }
            }
            call.send("updatePage", [.list(rows), .null])
            return {}
        }
        return library
    }
}
