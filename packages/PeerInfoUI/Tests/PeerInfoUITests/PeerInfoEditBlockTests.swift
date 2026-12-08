import XCTest
import AppKit
import InputDataUI
import InputTextView
import InputView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import HostedRows
import TGUIKit
@testable import PeerInfoUI

final class PeerInfoEditBlockTests: XCTestCase {
    private struct Row: PeerInfoEntry, PeerInfoEditFieldProviding, PeerInfoEditInfoRow, PeerInfoEditActionEntry {
        let index: Int
        var editActionKind: PeerInfoEditActionKind? = nil
        var editField: PeerInfoEditField? = nil
        var editSectionGap: (section: Int, height: CGFloat)? = nil
        var editNotesFooterSection: Int? = nil
        var editInfoFooter: (section: Int, peer: PeerInfoEditPeerKind)? = nil

        var stableId: PeerInfoEntryStableId { IntPeerInfoEntryStableId(value: index) }
        func isEqual(to entry: PeerInfoEntry) -> Bool { entry.stableId.isEqual(to: stableId) }
        func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool {
            index < ((entry as? Row)?.index ?? Int.max)
        }
        func item<Context: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<Context>) -> HostedRowItem {
            HostedRowItem(initialSize, stableId: index)
        }
    }

    private final class Measurer: TextMeasurer {
        private let textSystem = TextSystem(theme: .light)

        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            textSystem.measureText(element, maxWidth: maxWidth)
        }
        func imageSize(_ element: Element) -> CGSize { .zero }
        func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? {
            LoomRichInputControl.isRich(element) ? LoomRichInputControl.measure(element, maxWidth: maxWidth) : LoomInputControl.measure(element, maxWidth: maxWidth)
        }
    }

    private let notesFooter = "only visible to you"
    private let notesGap: CGFloat = 16

    private func user(bot: Bool = false, canEdit: Bool = true, coloured: Bool = false) -> TelegramUser {
        TelegramUser(
            id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_770_401)),
            accessHash: nil, firstName: bot ? "Lab Bot" : "Alice", lastName: bot ? nil : "Cooper",
            username: nil, phone: nil, photo: [],
            botInfo: bot ? BotUserInfo(flags: canEdit ? [.canEdit] : [], inlinePlaceholder: nil) : nil,
            restrictionInfo: nil, flags: coloured ? [.isPremium] : [], emojiStatus: nil, usernames: [], storiesHidden: nil,
            nameColor: coloured ? .preset(.blue) : nil,
            backgroundEmojiId: nil, profileColor: coloured ? .blue : nil, profileBackgroundEmojiId: nil,
            subscriberCount: nil, verificationIconFileId: nil
        )
    }

    private func entries(firstName: String = "Alice", lastName: String = "Cooper", bot: Bool = false) -> [Row] {
        [
            Row(index: 100),
            Row(index: 103, editField: PeerInfoEditField(section: 0, id: .firstName, text: firstName, viewType: .firstItem)),
            Row(index: 104, editField: PeerInfoEditField(section: 0, id: .lastName, peerKind: bot ? .bot : .user, text: lastName, viewType: .lastItem)),
            Row(index: 200),
        ]
    }

    private func notesCard(_ text: String, entities: [MessageTextEntity] = []) -> PeerInfoEditCard {
        let field = PeerInfoEditField(section: 1, id: .note, text: text, viewType: .singleItem, entities: entities)
        return PeerInfoEditCard(section: 1, fields: [field], gapHeight: notesGap)
    }

    private func notesEntries(_ text: String, entities: [MessageTextEntity] = []) -> [Row] {
        return [
            Row(index: 1_000, editSectionGap: (0, notesGap)),
            Row(index: 105, editField: notesCard(text, entities: entities).fields[0]),
            Row(index: 106, editNotesFooterSection: 1),
        ]
    }

    func testReplacementFoldsOnlyContiguousNamesForContactAndEditableBot() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        for bot in [false, true] {
            let rows = entries(bot: bot)
            let result = PeerInfoLoomEditEntry.replace(rows, enabled: true, editing: true, peer: user(bot: bot), isContact: !bot, theme: nil, environment: environment, session: 4)
            XCTAssertEqual(result.count, 3)
            let block = try XCTUnwrap(result[1] as? PeerInfoLoomEditEntry)
            XCTAssertTrue(result[0].isEqual(to: rows[0]))
            XCTAssertTrue(result[2].isEqual(to: rows[3]))
            XCTAssertEqual(block.rows.compactMap { ($0 as? Row)?.index }, [103, 104])
            XCTAssertEqual(block.cards[0].fields.map(\.id), [.firstName, .lastName])
            XCTAssertEqual(block.cards[0].fields.map(\.peerKind), [nil, bot ? .bot : .user])
            XCTAssertTrue(block.stableId.isEqual(to: IntPeerInfoEntryStableId(value: 60_000)))
            XCTAssertTrue(block.isOrderedBefore(rows[3]))
            XCTAssertFalse(block.isOrderedBefore(rows[0]))
            let split = [rows[0], rows[1], rows[3], rows[2]]
            XCTAssertEqual(PeerInfoLoomEditEntry.replace(split, enabled: true, editing: true, peer: user(bot: bot), isContact: !bot, theme: nil, environment: environment, session: 4).count, split.count)
        }
    }

    func testReplacementFoldsWithoutEnvironmentAndRequiresEligibleEditingPeer() throws {
        UITestBootstrap.install()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let rows = entries()
        let nilEnvResult = PeerInfoLoomEditEntry.replace(rows, enabled: true, editing: true, peer: user(), isContact: true, theme: nil, environment: nil, session: 0)
        XCTAssertEqual(nilEnvResult.count, 3)
        let nilEnvBlock = try XCTUnwrap(nilEnvResult[1] as? PeerInfoLoomEditEntry)
        XCTAssertNil(nilEnvBlock.environment)

        let cases: [(Bool, Bool, TelegramUser, Bool, PeerInfoRowTheme?, LoomUIEnvironment?)] = [
            (false, true, user(), true, nil, environment),
            (true, false, user(), true, nil, environment),
            (false, true, user(coloured: true), true, PeerInfoCardAppearance.contactEditTheme(edge: .blue), environment),
            (true, false, user(coloured: true), true, PeerInfoCardAppearance.contactEditTheme(edge: .blue), environment),
            (true, true, user(coloured: true), false, PeerInfoCardAppearance.contactEditTheme(edge: .blue), environment),
            (true, true, user(), false, nil, environment),
            (true, true, user(bot: true, canEdit: false), false, nil, environment),
        ]
        for (enabled, editing, peer, contact, theme, environment) in cases {
            let result = PeerInfoLoomEditEntry.replace(rows, enabled: enabled, editing: editing, peer: peer, isContact: contact, theme: theme, environment: environment, session: 0)
            XCTAssertEqual(result.count, rows.count)
            XCTAssertTrue(zip(result, rows).allSatisfy { $0.isEqual(to: $1) })
        }
    }

    func testFieldBackgroundAndSeparatorMatchEveryRowPosition() throws {
        UITestBootstrap.install()
        let document = try PeerInfoLoomPage.source.bundledDocument()
        let positions: [PeerInfoViewType] = [.legacy, .firstItem, .innerItem, .lastItem, .singleItem]
        let radius = Double(PeerInfoCardAppearance.cardLayout.cornerRadius)
        for position in positions {
            let field = PeerInfoEditField(section: 0, id: .title, peerKind: .group, text: "", viewType: position)
            let record = PeerInfoEditLoomLibrary.record(session: 1, cards: [PeerInfoEditCard(section: 0, fields: [field])],
                                                       draft: nil, presentation: theme)
            let runtime = PeerInfoEditPageRuntime.make(document, record: record, editing: nil)
            var row: Element?
            runtime.root.forEachDescendant { if $0.style.id == "row:title" { row = $0 } }
            var corners: LoomRecord?
            var hasSeparator = false
            try XCTUnwrap(row).forEachDescendant { element in
                if case let .record(values) = element.style.corners { corners = values }
                if element.style.id == "infoSeparator" { hasSeparator = true }
            }
            let top = position == .firstItem || position == .singleItem ? radius : 0
            let bottom = position == .lastItem || position == .singleItem ? radius : 0
            let actual = try XCTUnwrap(corners)
            XCTAssertEqual(actual["topLeading"]?.asDouble, top)
            XCTAssertEqual(actual["topTrailing"]?.asDouble, top)
            XCTAssertEqual(actual["bottomLeading"]?.asDouble, bottom)
            XCTAssertEqual(actual["bottomTrailing"]?.asDouble, bottom)
            XCTAssertEqual(actual["curve"]?.asString, top > 0 && bottom > 0 ? "" : "path")
            XCTAssertEqual(hasSeparator, position.hasBorder)
        }
    }

    func testColouredContactFoldsAndRendersLegacyAppearanceColours() throws {
        UITestBootstrap.install()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let names = entries(firstName: String(repeating: "a", count: 256))
        let rows = Array(names.prefix(3)) + notesEntries("") + [names[3]]
        let colors = theme.colors
        let edge = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.7, alpha: 1)
        let appearance = PeerInfoCardAppearance(edge: edge)
        for coloured in [false, true] {
            let editTheme = PeerInfoCardAppearance.contactEditTheme(edge: coloured ? edge : nil)
            let result = PeerInfoLoomEditEntry.replace(rows, enabled: true, editing: true, peer: user(coloured: coloured), isContact: true,
                                                       theme: editTheme, environment: environment, session: 4)
            XCTAssertEqual(result.count, 3)
            let block = try XCTUnwrap(result.dropFirst().first as? PeerInfoLoomEditEntry)
            XCTAssertEqual(block.contactEditTheme, editTheme)
            XCTAssertEqual(block.rows.compactMap { ($0 as? Row)?.index }, [103, 104, 1_000, 105, 106])
            XCTAssertEqual(block.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName], [.note]])
            XCTAssertEqual(result.dropFirst(2).compactMap { ($0 as? Row)?.index }, [200])
            let record = PeerInfoEditLoomLibrary.record(session: block.session, cards: block.cards, draft: nil, presentation: theme, customTheme: block.contactEditTheme)
            let runtime = PeerInfoEditPageRuntime.make(try PeerInfoLoomPage.source.bundledDocument(), record: record, editing: nil)
            runtime.activateSources()
            _ = runtime.flush()
            var elements: [String: Element] = [:]
            var overflow: Element?
            runtime.root.forEachDescendant { element in
                elements[element.style.id] = element
                if element.style.text == "-1" { overflow = element }
            }
            let field = try XCTUnwrap(elements["firstName"])
            let label = PeerInfoLoomRowsItem.hex(coloured ? appearance.label : colors.grayText)
            XCTAssertEqual(field.style.foreground, ColorRef(string: PeerInfoLoomRowsItem.hex(coloured ? .white : colors.text)))
            XCTAssertEqual(field.style.background, ColorRef(string: coloured ? "#00000000" : "card"))
            XCTAssertEqual(field.style.tint, ColorRef(string: coloured ? label : "secondary"))
            XCTAssertEqual(elements["notesFooter"]?.style.foreground, field.style.tint)
            XCTAssertEqual(elements["namesSeparator"]?.style.foreground,
                           ColorRef(string: PeerInfoLoomRowsItem.hex(coloured ? appearance.separator : colors.border)))
            guard case let .record(options)? = elements["note"]?.style.rich else { return XCTFail("Expected rich note options") }
            XCTAssertEqual(options["emojiTint"], .string(label))
            XCTAssertEqual(try XCTUnwrap(overflow).style.foreground, ColorRef(string: coloured ? PeerInfoLoomRowsItem.hex(.white) : "red"))
        }
    }

    func testContactNotesFoldRequiresTheWholeConsecutiveRun() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let names = entries()
        let notes = notesEntries("Lab note")
        let rows = Array(names.prefix(3)) + notes + [names[3]]
        func fold(_ rows: [Row], bot: Bool = false) throws -> (PeerInfoLoomEditEntry, [PeerInfoEntry]) {
            let result = PeerInfoLoomEditEntry.fold(rows, includesNotes: !bot, theme: nil, environment: environment, session: 4)
            return (try XCTUnwrap(result[1] as? PeerInfoLoomEditEntry), [result[0]] + result.dropFirst(2))
        }
        let (block, untouched) = try fold(rows)
        XCTAssertEqual(block.rows.compactMap { ($0 as? Row)?.index }, [103, 104, 1_000, 105, 106])
        XCTAssertEqual(block.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName], [.note]])
        XCTAssertEqual(block.cards[1].fields.map(\.id), [.note])
        XCTAssertEqual(block.cards[1].footerIndex, 4)
        XCTAssertEqual(block.cards[1].gapHeight, notesGap)
        XCTAssertEqual(untouched.compactMap { ($0 as? Row)?.index }, [100, 200])
        let updatedRows = Array(names.prefix(3)) + notesEntries("Draft", entities: [MessageTextEntity(range: 0..<5, type: .Bold)]) + [names[3]]
        XCTAssertTrue(try block.isEqual(to: fold(updatedRows).0))

        let (bot, botUntouched) = try fold(rows, bot: true)
        XCTAssertEqual(bot.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName]])
        XCTAssertEqual(botUntouched.compactMap { ($0 as? Row)?.index }, [100, 1_000, 105, 106, 200])
        for position in 3...5 {
            var split = rows
            split.insert(Row(index: 160), at: position)
            let (namesOnly, untouched) = try fold(split)
            XCTAssertEqual(namesOnly.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName]])
            XCTAssertEqual(untouched.compactMap { ($0 as? Row)?.index }, [100] + split.dropFirst(3).map(\.index))
        }
        let (namesOnly, incomplete) = try fold(Array(rows.dropLast(2)))
        XCTAssertEqual(namesOnly.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName]])
        XCTAssertEqual(incomplete.compactMap { ($0 as? Row)?.index }, [100, 1_000, 105])
    }

    func testEntryEqualityTracksSessionAndPlaceholderButIgnoresTypedText() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        func block(_ rows: [Row], session: Int = 1) throws -> PeerInfoLoomEditEntry {
            let result = PeerInfoLoomEditEntry.replace(rows, enabled: true, editing: true, peer: user(), isContact: true, theme: nil, environment: environment, session: session)
            return try XCTUnwrap(result[1] as? PeerInfoLoomEditEntry)
        }
        let original = try block(entries())
        XCTAssertTrue(try original.isEqual(to: block(entries(firstName: "Alicia", lastName: ""))))
        XCTAssertFalse(try original.isEqual(to: block(entries(), session: 2)))
        XCTAssertFalse(try original.isEqual(to: block(entries(bot: true))))
    }

    func testLibraryInputPreservesOtherNameDescriptionAndContactNote() throws {
        UITestBootstrap.install()
        let document = try PeerInfoLoomPage.source.bundledDocument()
        for bot in [false, true] {
            let note: CachedUserData.Note? = bot ? nil : .init(text: "Met at the lab", entities: [])
            var draft = UserInfoEditingState(editingFirstName: bot ? "Lab Bot" : "Alice", editingLastName: bot ? "Bot description" : "Cooper", editingNotes: note)
            let record = PeerInfoEditLoomLibrary.record(session: 0, cards: cards(bot: bot, draft: draft), draft: .names(draft), presentation: theme)
            let editing = PeerInfoEditEditing(draft: { draft }, updateEditingNames: { draft = $0 })
            let runtime = PeerInfoEditPageRuntime.make(document, record: record, editing: editing)
            runtime.activateSources()
            _ = runtime.flush()
            XCTAssertTrue(runtime.handle("input", ["firstName", "New name"]))
            XCTAssertEqual(draft, .init(editingFirstName: "New name", editingLastName: bot ? "Bot description" : "Cooper", editingNotes: note))
            XCTAssertTrue(runtime.handle("input", ["lastName", ""]))
            XCTAssertEqual(draft, .init(editingFirstName: "New name", editingLastName: "", editingNotes: note))
        }
    }

    func testNoteInputUsesCurrentNamesAndConvertsEntityRanges() throws {
        UITestBootstrap.install()
        let originalEntities = [MessageTextEntity(range: 0..<4, type: .Bold)]
        let notes = notesCard("Note", entities: originalEntities)
        let noteField = notes.fields[0]
        let changedEntities = [MessageTextEntity(range: 0..<4, type: .Italic)]
        var draft = UserInfoEditingState(editingFirstName: "Alicia", editingLastName: "Cooper-Smith",
                                         editingNotes: .init(text: "Note", entities: changedEntities))
        let cards = cards(bot: false, draft: draft) + [notes]
        XCTAssertFalse(noteField.matchesDraft(.names(draft)))
        XCTAssertEqual(noteField.record(draft: nil), .record([
            "id": "note", "text": "Note", "position": "single",
            "entities": [.record(["type": "bold", "offset": 0, "length": 4])],
        ]))
        let record = PeerInfoEditLoomLibrary.record(session: 1, cards: cards, draft: .names(draft), presentation: theme)
        let editing = PeerInfoEditEditing(draft: { draft }, updateEditingNames: { draft = $0 })
        let runtime = PeerInfoEditPageRuntime.make(try PeerInfoLoomPage.source.bundledDocument(), record: record, editing: editing)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "note"), "Note")
        XCTAssertEqual(runtime.value(of: "noteEntities"), [.record(["type": "italic", "offset": 0, "length": 4])])

        let text = "🙂 Update"
        let entities: Value = [.record(["type": "bold", "offset": 3, "length": 6]), .record(["type": "italic", "offset": 9, "length": 1])]
        XCTAssertTrue(runtime.handle("input", ["note", .string(text), entities]))
        XCTAssertEqual(draft, .init(editingFirstName: "Alicia", editingLastName: "Cooper-Smith",
                                    editingNotes: .init(text: text, entities: [MessageTextEntity(range: 3..<9, type: .Bold)])))
        XCTAssertTrue(runtime.handle("input", ["note", "", []]))
        XCTAssertEqual(draft, .init(editingFirstName: "Alicia", editingLastName: "Cooper-Smith", editingNotes: .init(text: "", entities: [])))
    }

    func testLegacyModelSumMatchesLoomHeightBeforeInput() throws {
        UITestBootstrap.install()
        let document = try PeerInfoLoomPage.source.bundledDocument()
        let size = NSSize(width: 420, height: 900)
        let width = PeerInfoCardAppearance.cardWidth(for: size.width)
        for bot in [false, true] {
            let draft = UserInfoEditingState(editingFirstName: bot ? "Lab Bot" : "Alice",
                                             editingLastName: bot ? String(repeating: "About the bot. ", count: 10) : "")
            let cards = cards(bot: bot, draft: draft)
            let models = inputModels(cards[0], size: size)
            let record = PeerInfoEditLoomLibrary.record(session: 0, cards: cards, draft: .names(draft), presentation: theme)
            let runtime = PeerInfoEditPageRuntime.make(document, record: record, editing: nil)
            runtime.activateSources()
            _ = runtime.flush()
            LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: width, height: size.height))
            var measuredCard: Element?
            runtime.root.forEachDescendant { if $0.style.id == "names" { measuredCard = $0 } }
            let modelHeight = PeerInfoLoomEditItem.modelHeight(models)
            XCTAssertEqual(try XCTUnwrap(measuredCard).frame.height, modelHeight)
            XCTAssertEqual(PeerInfoEditPageRuntime.contentHeight(runtime), modelHeight)
        }
    }

    func testLegacyModelSumMatchesEmptyAndTwoLineNotes() throws {
        UITestBootstrap.install()
        let document = try PeerInfoLoomPage.source.bundledDocument()
        let size = NSSize(width: 420, height: 900)
        let width = PeerInfoCardAppearance.cardWidth(for: size.width)
        let contactTheme = PeerInfoCardAppearance.contactEditTheme(edge: nil)
        let draft = UserInfoEditingState(editingFirstName: "Alice", editingLastName: "Cooper")
        let names = cards(bot: false, draft: draft)[0]
        let nameModels = inputModels(names, size: size)
        let gap = PeerInfoRowItem(size, height: notesGap, viewType: .separator)
        let footer = PeerInfoSectionTextItem.make(size, stableId: "footer", text: .markdown(notesFooter, linkHandler: { _ in }),
                                                  viewType: .textBottomItem, textColor: contactTheme.grayTextColor)
        _ = footer.makeSize(size.width, oldWidth: 0)

        for text in ["", "First line\nSecond line"] {
            let notes = notesCard(text)
            let field = notes.fields[0]
            let noteInsets = field.viewType.innerInset
            let legacyTextWidth = width - noteInsets.left - noteInsets.right - 4 - 24
            let input = NSAttributedString(string: text, attributes: [.font: NSFont.normal(.text)])
            let legacyHeight = max(16, InputTextView.rawTextHeight(for: input, width: legacyTextWidth)) + noteInsets.top + noteInsets.bottom
            let noteModel = PeerInfoRowItem(size, height: legacyHeight, viewType: field.viewType)
            let record = PeerInfoEditLoomLibrary.record(session: 0, cards: [names, notes], draft: nil, presentation: theme)
            let runtime = PeerInfoEditPageRuntime.make(document, record: record, editing: nil, environment: DefaultEnvironment(strings: ["PeerInfo.NotesDescription": notesFooter]))
            runtime.activateSources()
            _ = runtime.flush()
            LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: width, height: size.height))
            var measured: [String: CGRect] = [:]
            runtime.root.forEachDescendant { measured[$0.style.id] = $0.frame }
            XCTAssertEqual(measured["note"]?.width, legacyTextWidth)
            XCTAssertEqual(measured["row:note"]?.height, noteModel.height)
            XCTAssertEqual(measured["notesFooter"]?.height, footer.height)
            XCTAssertEqual(PeerInfoEditPageRuntime.contentHeight(runtime), PeerInfoLoomEditItem.modelHeight(nameModels + [gap, noteModel, footer]))
        }
    }

    func testNativeNoteCounterAndEmojiKeepLegacyPositionsAndColours() throws {
        UITestBootstrap.install()
        let document = try PeerInfoLoomPage.source.bundledDocument()
        let names = cards(bot: false, draft: .init())[0]
        for (length, coloured) in [83, 84, 128, 129].flatMap({ length in [(length, false), (length, true)] }) {
            let text = "A\n" + String(repeating: "b", count: length - 2)
            let notes = notesCard(text)
            let editTheme = coloured ? PeerInfoCardAppearance.contactEditTheme(edge: .blue) : nil
            let record = PeerInfoEditLoomLibrary.record(session: 0, cards: [names, notes], draft: nil, presentation: theme, customTheme: editTheme)
            let runtime = PeerInfoEditPageRuntime.make(document, record: record, editing: nil)
            runtime.activateSources()
            _ = runtime.flush()
            LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 380, height: 900))
            var noteField: Element?
            runtime.root.forEachDescendant { if $0.style.id == "note" { noteField = $0 } }
            let element = try XCTUnwrap(noteField)
            let control = LoomRichInputControl(element, changed: { _ in })
            _ = control.frame(for: element.frame)
            let loomTheme = LoomTheme(colors: ["secondary": theme.colors.grayText.cgColor], fontSizes: [:], isDark: false)
            control.update(element, theme: loomTheme, animated: false)
            control.view.frame = control.frame(for: element.frame)
            let counter = try XCTUnwrap(control.view.subviews.compactMap { $0 as? TextViewLabel }.first)
            let emoji = try XCTUnwrap(control.view.subviews.compactMap { $0 as? ImageButton }.first)
            let input = try XCTUnwrap(control.view.subviews.compactMap { $0 as? UITextView }.first)
            XCTAssertEqual(input.inputTheme.grayTextColor, theme.inputTheme.grayTextColor)

            XCTAssertEqual(counter.isHidden, length == 83 || length == 128)
            if !counter.isHidden {
                XCTAssertEqual(counter.attributedString?.string, "\(128 - length)")
                XCTAssertEqual(counter.attributedString?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                               length > 128 ? theme.colors.redUI : theme.colors.grayText)
                XCTAssertEqual(counter.frame.maxX, control.view.bounds.maxX)
                XCTAssertEqual(counter.frame.maxY, element.frame.height + 5)
            }
            XCTAssertEqual(emoji.frame.maxX, control.view.bounds.maxX)
            XCTAssertEqual(emoji.frame.minY + control.view.frame.minY, element.frame.minY - 3)
        }
    }

    private func infoRows(title: String?, about: String?, channel: Bool = false) -> [Row] {
        var rows: [Row] = []
        if let title {
            let field = PeerInfoEditField(section: 1, id: .title, peerKind: channel ? .channel : .group,
                                          text: title, viewType: about == nil ? .singleItem : .firstItem)
            rows.append(Row(index: 1, editField: field))
        }
        if let about {
            let field = PeerInfoEditField(section: 1, id: .about,
                                          text: about, viewType: title == nil ? .singleItem : .lastItem)
            rows.append(Row(index: 2, editField: field))
        }
        rows.append(Row(index: 3, editInfoFooter: (1, channel ? .channel : .group)))
        return rows
    }

    func testInfoFoldCoversGroupSupergroupAndChannelFieldRuns() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        for (channel, title, about) in [(false, "Basic group", "About"), (false, "Supergroup", "About"),
                                        (false, "Group", nil), (false, nil, "About"),
                                        (true, "Channel", "About"), (true, "Channel", nil), (true, nil, "About")] {
            let rows = infoRows(title: title, about: about, channel: channel)
            let result = PeerInfoLoomEditEntry.replaceInfo([Row(index: 0)] + rows + [Row(index: 4)], enabled: true, editing: true,
                                                            environment: environment, session: 7)
            XCTAssertEqual(result.count, 3)
            XCTAssertEqual((result.first as? Row)?.index, 0)
            XCTAssertEqual((result.last as? Row)?.index, 4)
            let block = try XCTUnwrap(result.dropFirst().first as? PeerInfoLoomEditEntry)
            XCTAssertEqual(block.session, 7)
            XCTAssertEqual(block.cards.count, 1)
            XCTAssertEqual(block.rows.compactMap { ($0 as? Row)?.index }, rows.map(\.index))
            XCTAssertEqual(block.cards[0].fields.map(\.id), rows.compactMap { $0.editField?.id })
            XCTAssertEqual(block.cards[0].fields.map(\.text), [title, about].compactMap { $0 })
            XCTAssertEqual(block.cards[0].peerKind, rows.last?.editInfoFooter?.peer)
            XCTAssertEqual(block.cards[0].footerIndex, block.cards[0].fields.count)
        }
    }

    func testInfoFoldRejectsInterruptedRunsAndFoldsWithoutEnvironment() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let full = infoRows(title: "Channel", about: "About", channel: true)
        let footerOnly = infoRows(title: nil, about: nil, channel: true)
        var wrongSection = full
        wrongSection[2].editInfoFooter?.section = 2
        let unrelated = Row(index: 4)

        let nilEnvResult = PeerInfoLoomEditEntry.replaceInfo(full, enabled: true, editing: true, environment: nil, session: 7)
        let nilEnvBlock = try XCTUnwrap(nilEnvResult.first as? PeerInfoLoomEditEntry)
        XCTAssertNil(nilEnvBlock.environment)

        let cases: [([Row], Bool, Bool, LoomUIEnvironment?)] = [
            (full, false, true, environment),
            (full, true, false, environment),
            ([full[0], unrelated, full[1], full[2]], true, true, environment),
            ([full[0], full[1], unrelated, full[2]], true, true, environment),
            (Array(full.dropLast()), true, true, environment),
            (wrongSection, true, true, environment),
            (footerOnly, true, true, environment),
        ]
        for (rows, enabled, editing, environment) in cases {
            let result = PeerInfoLoomEditEntry.replaceInfo(rows, enabled: enabled, editing: editing,
                                                            environment: environment, session: 7)
            XCTAssertEqual(result.compactMap { ($0 as? Row)?.index }, rows.map(\.index))
            XCTAssertFalse(result.contains { $0 is PeerInfoLoomEditEntry })
        }
    }

    func testInfoEntryEqualityIgnoresDraftTextAndTracksSessionFieldLayoutAndFooter() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        func block(_ rows: [Row], session: Int = 1) throws -> PeerInfoLoomEditEntry {
            let result = PeerInfoLoomEditEntry.replaceInfo(rows, enabled: true, editing: true,
                                                            environment: environment, session: session)
            return try XCTUnwrap(result.first as? PeerInfoLoomEditEntry)
        }
        let rows = infoRows(title: "Channel", about: "About", channel: true)
        let original = try block(rows)
        XCTAssertTrue(try original.isEqual(to: block(infoRows(title: "Typed title", about: "Typed about", channel: true))))
        XCTAssertFalse(try original.isEqual(to: block(rows, session: 2)))
        XCTAssertFalse(try original.isEqual(to: block(infoRows(title: "Channel", about: nil, channel: true))))
        var differentFooter = rows
        differentFooter[2].editInfoFooter?.peer = .group
        XCTAssertFalse(try original.isEqual(to: block(differentFooter)))
    }

    func testInfoInputRoutesToTitleAndDescriptionWritersAndIgnoresOldSessions() throws {
        UITestBootstrap.install()
        let document = try PeerInfoLoomPage.source.bundledDocument()
        for channel in [false, true] {
            let rows = infoRows(title: "Peer display title", about: "Entry description", channel: channel)
            let card = PeerInfoEditCard(section: 1, fields: rows.compactMap(\.editField), peerKind: rows.last?.editInfoFooter?.peer)
            var draftTitle: String?
            var draftAbout = "About from draft"
            var session = 7
            var isEditing = true
            var writes: [[String]] = []
            let editing = PeerInfoEditEditing(session: 7, currentSession: { session },
                                              infoDraft: { isEditing ? .info(title: draftTitle, about: draftAbout) : nil },
                                              updateTitle: {
                                                  draftTitle = $0
                                                  writes.append(["title", $0])
                                              }, updateAbout: {
                                                  draftAbout = $0
                                                  writes.append(["about", $0])
                                              })
            let record = PeerInfoEditLoomLibrary.record(session: session, cards: [card], draft: editing.draft(), presentation: theme)
            let runtime = PeerInfoEditPageRuntime.make(document, record: record, editing: editing)
            runtime.activateSources()
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "title"), "Peer display title")
            XCTAssertEqual(runtime.value(of: "about"), "About from draft")
            XCTAssertTrue(runtime.handle("input", ["title", "Updated title"]))
            XCTAssertEqual(draftAbout, "About from draft")
            XCTAssertTrue(runtime.handle("input", ["about", ""]))
            XCTAssertEqual(draftTitle, "Updated title")
            XCTAssertEqual(draftAbout, "")
            XCTAssertEqual(writes, [["title", "Updated title"], ["about", ""]])
            XCTAssertEqual(card.fields.first?.record(draft: editing.draft()), .record([
                "id": "title", "peerKind": channel ? "channel" : "group", "text": "Updated title", "position": "first",
            ]))
            isEditing = false
            _ = runtime.handle("input", ["title", "After cancel"])
            isEditing = true
            session += 1
            _ = runtime.handle("input", ["about", "From an old session"])
            XCTAssertEqual(writes.count, 2)
            XCTAssertNil(editing.draft())
        }
    }

    func testInfoModelHeightMatchesLoomBeforeRenderAndAfterMultilineInput() throws {
        UITestBootstrap.install()
        let document = try PeerInfoLoomPage.source.bundledDocument()
        let size = NSSize(width: 420, height: 900)
        let loomSize = CGSize(width: PeerInfoCardAppearance.cardWidth(for: size.width), height: size.height)
        let oneLine = "First line"
        let threeLines = "First line\nSecond line\nThird line"
        let strings = ["PeerInfo.SetAboutDescription": "You can provide an optional description for your group.",
                       "Channel.DescriptionHolderDescrpiton": "You can provide an optional description for your channel."]
        let environment = DefaultEnvironment(strings: strings)
        for channel in [false, true] {
            func card(_ text: String) -> PeerInfoEditCard {
                let rows = infoRows(title: "Lab title", about: text, channel: channel)
                return PeerInfoEditCard(section: 1, fields: rows.compactMap(\.editField), peerKind: rows.last?.editInfoFooter?.peer)
            }
            let layout = LayoutEngine(measurer: Measurer())
            var heights: [CGFloat] = []
            var oneLineRuntime: LoomRuntime?
            for text in [oneLine, threeLines] {
                let info = card(text)
                let footer = PeerInfoSectionTextItem.make(size, stableId: "footer", text: environment.localized(channel ? "Channel.DescriptionHolderDescrpiton" : "PeerInfo.SetAboutDescription"), viewType: .textBottomItem)
                PeerInfoCardAppearance.applyCardLayout(to: footer)
                _ = footer.makeSize(size.width, oldWidth: 0)
                let models: [PeerInfoRowItem] = inputModels(info, size: size) + [footer]
                let record = PeerInfoEditLoomLibrary.record(session: 0, cards: [info], draft: nil, presentation: theme)
                let runtime = PeerInfoEditPageRuntime.make(document, record: record, editing: nil, environment: environment)
                runtime.activateSources()
                _ = runtime.flush()
                layout.layout(runtime.root, in: loomSize)
                var measured: [String: Element] = [:]
                runtime.root.forEachDescendant { measured[$0.style.id] = $0 }
                let modelHeight = PeerInfoLoomEditItem.modelHeight(models)
                heights.append(modelHeight)
                XCTAssertEqual(PeerInfoEditPageRuntime.contentHeight(runtime), modelHeight)
                XCTAssertEqual(measured["row:title"]?.frame.height, models[0].height)
                XCTAssertEqual(measured["row:about"]?.frame.height, models[1].height)
                XCTAssertEqual(measured["infoFooter"]?.frame.height, footer.height)
                if text == oneLine { oneLineRuntime = runtime }
            }
            XCTAssertGreaterThan(heights[1], heights[0])
            let runtime = try XCTUnwrap(oneLineRuntime)
            var about: Element?
            runtime.root.forEachDescendant { if $0.style.id == "about" { about = $0 } }
            runtime.writeBinding(try XCTUnwrap(about), .string(threeLines))
            _ = runtime.flush()
            layout.layout(runtime.root, in: loomSize)
            XCTAssertEqual(PeerInfoEditPageRuntime.contentHeight(runtime), heights[1])
        }
    }

    func testMountedSaveCancellationCleansUpTheOriginalSessionOnlyOnce() {
        let original = PeerInfoEditSession(id: 1)
        let newer = PeerInfoEditSession(id: 2)
        original.hasPendingLoomSubmission = true
        let modalOperation = MetaDisposable()
        let cancelled = expectation(description: "progress disposes its inner operation")
        var controllerCompleted = false
        var current = original
        let inner = Signal<Void, NoError> { _ in EmptyDisposable }
        let outer = Signal<Void, NoError> { _ in
            modalOperation.set(original.observeCancellation(inner, cancelled: {
                if current === original {
                    XCTAssertTrue(original.finishSubmission())
                }
                cancelled.fulfill()
            }).start())
            return modalOperation
        }
        let subscription = outer.start(completed: { controllerCompleted = true })
        modalOperation.dispose()
        modalOperation.dispose()
        wait(for: [cancelled], timeout: 1)
        XCTAssertFalse(controllerCompleted)
        XCTAssertFalse(original.hasPendingLoomSubmission)
        XCTAssertFalse(original.finishSubmission())
        current = newer
        newer.hasPendingLoomSubmission = true
        subscription.dispose()
        XCTAssertTrue(current === newer)
        XCTAssertTrue(newer.hasPendingLoomSubmission)
    }

    func testNaturalSaveCompletionAndFailureDoNotDispatchCancellation() {
        enum SaveError { case failed }
        let session = PeerInfoEditSession(id: 1)
        let cancelled = expectation(description: "a terminal outcome is not a cancelled request")
        cancelled.isInverted = true
        var completed = false
        var failed = false
        let success: Signal<Void, SaveError> = .complete()
        let failure: Signal<Void, SaveError> = .fail(.failed)
        let first = session.observeCancellation(success, cancelled: { cancelled.fulfill() }).start(completed: { completed = true })
        let second = session.observeCancellation(failure, cancelled: { cancelled.fulfill() }).start(error: { _ in failed = true })
        first.dispose()
        second.dispose()
        wait(for: [cancelled], timeout: 0.1)
        XCTAssertTrue(completed)
        XCTAssertTrue(failed)
    }

    func testPendingSessionsRejectInput() {
        let session = PeerInfoEditSession(id: 1)
        XCTAssertTrue(session.acceptsInput(savingData: false))
        XCTAssertFalse(session.acceptsInput(savingData: true))
        session.hasPendingLoomSubmission = true
        XCTAssertFalse(session.acceptsInput(savingData: false))
        XCTAssertTrue(session.finishSubmission())
        XCTAssertTrue(session.acceptsInput(savingData: false))
    }

    func testRecoveryKeepsAnInterveningNonTextResponder() {
        UITestBootstrap.install()
        final class FocusableButton: NSButton {
            override var acceptsFirstResponder: Bool { true }
        }
        let window = NSWindow(contentRect: NSMakeRect(-12000, -12000, 120, 80), styleMask: [.borderless], backing: .buffered, defer: false)
        let button = FocusableButton(frame: NSMakeRect(0, 0, 50, 25))
        window.contentView?.addSubview(button)
        let origin = PeerInfoEditFocusOrigin(window)
        XCTAssertTrue(origin.matches(window))
        XCTAssertTrue(window.makeFirstResponder(button))
        XCTAssertTrue(window.firstResponder === button)
        XCTAssertFalse(origin.matches(window))
    }

    private func cards(bot: Bool, draft: UserInfoEditingState) -> [PeerInfoEditCard] {
        let fields = entries(firstName: draft.editingFirstName ?? "", lastName: draft.editingLastName ?? "", bot: bot).compactMap(\.editField)
        return [PeerInfoEditCard(section: 0, fields: fields)]
    }

    private func inputModels(_ card: PeerInfoEditCard, size: NSSize) -> [PeerInfoEditFieldModel] {
        card.fields.map { field in
            let item = PeerInfoEditFieldModel(size, stableId: field.id.rawValue, field: field)
            PeerInfoCardAppearance.applyCardLayout(to: item)
            return item
        }
    }

    func testEditActionRunsKeepTheFooterBetweenBlocks() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let names = Array(entries().dropLast())
        let actions: [PeerInfoEntry] = [
            Row(index: 200, editActionKind: .gap),
            Row(index: 201, editActionKind: .row),
            Row(index: 202, editActionKind: .row),
            Row(index: 203, editActionKind: .standaloneFooter),
            Row(index: 204, editActionKind: .gap),
            Row(index: 205, editActionKind: .row),
            Row(index: 206, editActionKind: .gap),
            Row(index: 207),
        ]
        let folded = PeerInfoLoomEditEntry.replace(names, enabled: true, editing: true, peer: user(), isContact: true, theme: nil, environment: environment, session: 2)
        let result = PeerInfoLoomEditEntry.foldActions(folded + actions, enabled: true, theme: nil, environment: environment, session: 2)
        let blocks = result.compactMap { $0 as? PeerInfoLoomEditEntry }
        XCTAssertEqual(blocks.count, 3)
        let block = try XCTUnwrap(blocks.first)
        XCTAssertEqual(block.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName], []])
        let range = try XCTUnwrap(block.cards[1].rowRange)
        XCTAssertEqual(block.rows[range].compactMap { ($0 as? Row)?.index }, [200, 201, 202])
        XCTAssertTrue(blocks[1].isStandaloneFooter)
        XCTAssertEqual(blocks[1].rows.compactMap { ($0 as? Row)?.index }, [203])
        XCTAssertEqual(blocks[2].rows.compactMap { ($0 as? Row)?.index }, [205])
        XCTAssertEqual(result.compactMap { ($0 as? Row)?.index }, [100, 204, 206, 207])
    }

    func testEditActionFoldHandlesStandaloneFooterAndMissingEnvironment() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let footerOnly: [PeerInfoEntry] = [Row(index: 1), Row(index: 2, editActionKind: .standaloneFooter), Row(index: 3)]
        let wrapped = PeerInfoLoomEditEntry.foldActions(footerOnly, enabled: true, theme: nil, environment: environment, session: 1)
        XCTAssertEqual(wrapped.count, 3)
        let footer = try XCTUnwrap(wrapped[1] as? PeerInfoLoomEditEntry)
        XCTAssertTrue(footer.isStandaloneFooter)
        XCTAssertTrue(footer.stableId.isEqual(to: footerOnly[1].stableId))
        let rows: [PeerInfoEntry] = [Row(index: 1, editActionKind: .row), Row(index: 2, editActionKind: .row)]
        XCTAssertEqual(PeerInfoLoomEditEntry.foldActions(rows, enabled: false, theme: nil, environment: environment, session: 1).count, 2)
        let nilEnv = PeerInfoLoomEditEntry.foldActions(rows, enabled: true, theme: nil, environment: nil, session: 1)
        XCTAssertEqual(nilEnv.count, 1)
        let nilEnvBlock = try XCTUnwrap(nilEnv.first as? PeerInfoLoomEditEntry)
        XCTAssertNil(nilEnvBlock.environment)
        let folded = PeerInfoLoomEditEntry.foldActions(rows, enabled: true, theme: nil, environment: environment, session: 1)
        XCTAssertEqual(folded.count, 1)
        XCTAssertEqual((folded.first as? PeerInfoLoomEditEntry)?.cards.first?.rowRange, 0 ..< 2)
    }
}
