import Colors
import Foundation
import HostedRows
import InputDataUI
import InputView
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import XCTest
@testable import PeerInfoUI

final class PeerInfoEditBlockTests: XCTestCase {
    private struct Row: PeerInfoEntry, PeerInfoEditRow {
        let index: Int
        var editActionKind: PeerInfoEditActionKind? = nil
        var editField: PeerInfoEditField? = nil
        var section: Int = 0
        var metadata: LoomRecord = [:]
        var sectionId: Int { editField?.section ?? section }
        var editInput: LoomRecord? { editField.map { ["id": .string($0.id.rawValue)] } ?? metadata }
        var footerPeer: String? { metadata["infoFooter"]?.asString }
        var stableId: AnyHashable { AnyHashable(index) }
        func isEqual(to entry: PeerInfoEntry) -> Bool { entry.stableId == stableId }
        func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool { index < ((entry as? Row)?.index ?? Int.max) }
        func item<Context: AccountContextProtocol>(initialSize: CGSize, arguments: PeerInfoArguments<Context>) -> HostedRowItem { HostedRowItem(initialSize, stableId: index) }
    }

    private func editUser(bot: Bool = false, canEdit: Bool = true, coloured: Bool = false) -> TelegramUser {
        testUser(id: 7_770_401, firstName: bot ? "Lab Bot" : "Alice", lastName: bot ? nil : "Cooper",
                 botInfo: bot ? BotUserInfo(flags: canEdit ? [.canEdit] : [], inlinePlaceholder: nil) : nil,
                 flags: coloured ? [.isPremium] : [], nameColor: coloured ? .preset(.blue) : nil, profileColor: coloured ? .blue : nil)
    }

    private func replaceNames(_ entries: [PeerInfoEntry], peer: TelegramUser, isContact: Bool, theme: PeerInfoRowTheme?, environment: LoomUIEnvironment?, session: Int) -> [PeerInfoEntry] {
        PeerInfoLoomEditEntry.fold(entries, enabled: peer.botInfo.map { $0.flags.contains(.canEdit) } ?? isContact, includesNotes: isContact, theme: theme, environment: environment, session: session, contactEditPeer: theme == nil ? nil : peer)
    }

    private func namesEditing(_ get: @escaping () -> UserInfoEditingState, _ set: @escaping (UserInfoEditingState) -> Void) -> PeerInfoEditEditing {
        PeerInfoEditEditing(draft: { PeerInfoEditEditing.namesDraft(get()) }, input: { id, text, entities in
            var d = get()
            if id == .firstName { d.editingFirstName = text } else if id == .lastName { d.editingLastName = text } else if id == .note { d.editingNotes = .init(text: text, entities: LoomInputRichText.messageEntities(text, entities)) }
            set(d)
        })
    }

    private func nameEntries(firstName: String = "Alice", lastName: String = "Cooper", bot: Bool = false) -> [Row] {
        [Row(index: 100), Row(index: 103, editField: .init(section: 0, id: .firstName, text: firstName, viewType: .firstItem)),
         Row(index: 104, editField: .init(section: 0, id: .lastName, peerKind: bot ? "bot" : "user", text: lastName, viewType: .lastItem)), Row(index: 200)]
    }

    private func notesEntries(_ text: String, entities: [MessageTextEntity] = []) -> [Row] {
        [Row(index: 1_000, metadata: ["height": .double(16)]),
         Row(index: 105, editField: .init(section: 1, id: .note, text: text, viewType: .singleItem, entities: entities)),
         Row(index: 106, section: 1, metadata: ["notesFooter": true])]
    }

    private func infoRows(title: String?, about: String?, channel: Bool = false) -> [Row] {
        var rows: [Row] = []
        if let title { rows.append(Row(index: 1, editField: .init(section: 1, id: .title, peerKind: channel ? "channel" : "group", text: title, viewType: about == nil ? .singleItem : .firstItem))) }
        if let about { rows.append(Row(index: 2, editField: .init(section: 1, id: .about, text: about, viewType: title == nil ? .singleItem : .lastItem))) }
        rows.append(Row(index: 3, section: 1, metadata: ["infoFooter": channel ? "channel" : "group"]))
        return rows
    }

    func testEditFoldsCoverNamesNotesInfoActionsAndRejectBrokenRuns() throws {
        UITestBootstrap.install()
        let env = testLightEnvironment()
        for bot in [false, true] {
            let rows = nameEntries(bot: bot)
            let folded = replaceNames(rows, peer: editUser(bot: bot), isContact: !bot, theme: nil, environment: env, session: 4)
            let block = try XCTUnwrap(folded[1] as? PeerInfoLoomEditEntry)
            XCTAssertEqual(folded.count, 3)
            XCTAssertEqual(block.rows.compactMap { ($0 as? Row)?.index }, [103, 104])
            XCTAssertEqual(block.cards[0].fields.map(\.peerKind), [nil, bot ? "bot" : "user"])
            XCTAssertEqual(block.stableId, AnyHashable(60_000))
            XCTAssertTrue(block.isOrderedBefore(rows[3]) && !block.isOrderedBefore(rows[0]))
            XCTAssertEqual(replaceNames([rows[0], rows[1], rows[3], rows[2]], peer: editUser(bot: bot), isContact: !bot, theme: nil, environment: env, session: 4).count, 4)
        }
        let rows = nameEntries()
        XCTAssertNil((replaceNames(rows, peer: editUser(), isContact: true, theme: nil, environment: nil, session: 0)[1] as? PeerInfoLoomEditEntry)?.environment)
        for (peer, editTheme) in [(editUser(coloured: true), PeerInfoCardAppearance.contactEditTheme(edge: PlatformColor(0x0000ff))), (editUser(), nil), (editUser(bot: true, canEdit: false), nil)] {
            XCTAssertEqual(replaceNames(rows, peer: peer, isContact: false, theme: editTheme, environment: env, session: 0).count, rows.count)
        }
        let withNotes = Array(rows.prefix(3)) + notesEntries("Lab note") + [rows[3]]
        let editTheme = PeerInfoCardAppearance.contactEditTheme(edge: PlatformColor(0x0000ff))
        let coloured = try XCTUnwrap(replaceNames(withNotes, peer: editUser(coloured: true), isContact: true, theme: editTheme, environment: env, session: 4)[1] as? PeerInfoLoomEditEntry)
        XCTAssertEqual(coloured.contactEditTheme, editTheme)
        XCTAssertEqual(coloured.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName], [.note]])
        XCTAssertEqual(coloured.cards[1].footerIndex, 4)
        XCTAssertEqual(coloured.cards[1].gapHeight, 16)
        XCTAssertEqual((PeerInfoLoomEditEntry.fold(withNotes, includesNotes: false, theme: nil, environment: env, session: 4)[1] as? PeerInfoLoomEditEntry)?.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName]])
        for pos in 3 ... 5 {
            var broken = withNotes; broken.insert(Row(index: 160), at: pos)
            XCTAssertEqual((PeerInfoLoomEditEntry.fold(broken, includesNotes: true, theme: nil, environment: env, session: 4)[1] as? PeerInfoLoomEditEntry)?.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName]])
        }
        XCTAssertEqual((PeerInfoLoomEditEntry.fold(Array(withNotes.dropLast(2)), includesNotes: true, theme: nil, environment: env, session: 4)[1] as? PeerInfoLoomEditEntry)?.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName]])

        for (channel, title, about) in [(false, "Group", "About"), (false, "Group", nil), (false, nil, "About"), (true, "Channel", "About"), (true, "Channel", nil), (true, nil, "About")] {
            let info = infoRows(title: title, about: about, channel: channel)
            let res = PeerInfoLoomEditEntry.fold([Row(index: 0)] + info + [Row(index: 4)], enabled: true, environment: env, session: 7)
            let block = try XCTUnwrap(res[1] as? PeerInfoLoomEditEntry)
            XCTAssertEqual(res.count, 3)
            XCTAssertEqual(block.cards[0].fields.map(\.text), [title, about].compactMap { $0 })
            XCTAssertEqual(block.cards[0].peerKind, info.last?.footerPeer)
        }
        let full = infoRows(title: "Channel", about: "About", channel: true)
        var wrongSection = full; wrongSection[2].section = 2
        let u = Row(index: 4)
        XCTAssertNil((PeerInfoLoomEditEntry.fold(full, enabled: true, environment: nil, session: 7).first as? PeerInfoLoomEditEntry)?.environment)
        for (bad, enabled) in [(full, false), ([full[0], u, full[1], full[2]], true), ([full[0], full[1], u, full[2]], true), (Array(full.dropLast()), true), (wrongSection, true), (infoRows(title: nil, about: nil, channel: true), true)] {
            XCTAssertFalse(PeerInfoLoomEditEntry.fold(bad, enabled: enabled, environment: env, session: 7).contains { $0 is PeerInfoLoomEditEntry })
        }

        let actions: [PeerInfoEntry] = [
            Row(index: 200, editActionKind: .gap), Row(index: 201, editActionKind: .row), Row(index: 202, editActionKind: .row),
            Row(index: 203, editActionKind: .standaloneFooter), Row(index: 204, editActionKind: .gap), Row(index: 205, editActionKind: .row),
            Row(index: 206, editActionKind: .gap), Row(index: 207),
        ]
        let combined = replaceNames(Array(rows.dropLast()) + actions, peer: editUser(), isContact: true, theme: nil, environment: env, session: 2)
        let blocks = combined.compactMap { $0 as? PeerInfoLoomEditEntry }
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[0].rows[try XCTUnwrap(blocks[0].cards[1].rowRange)].compactMap { ($0 as? Row)?.index }, [200, 201, 202])
        XCTAssertTrue(blocks[1].isStandaloneFooter)
        XCTAssertEqual(blocks[2].rows.compactMap { ($0 as? Row)?.index }, [205])
        XCTAssertEqual(combined.compactMap { ($0 as? Row)?.index }, [100, 204, 206, 207])
        let footerOnly: [PeerInfoEntry] = [Row(index: 1), Row(index: 2, editActionKind: .standaloneFooter), Row(index: 3)]
        let footer = try XCTUnwrap(PeerInfoLoomEditEntry.fold(footerOnly, enabled: true, theme: nil, environment: env, session: 1)[1] as? PeerInfoLoomEditEntry)
        XCTAssertTrue(footer.isStandaloneFooter && footer.stableId == footerOnly[1].stableId)
        let pair: [PeerInfoEntry] = [Row(index: 1, editActionKind: .row), Row(index: 2, editActionKind: .row)]
        XCTAssertEqual(PeerInfoLoomEditEntry.fold(pair, enabled: false, theme: nil, environment: env, session: 1).count, 2)
        XCTAssertNil((PeerInfoLoomEditEntry.fold(pair, enabled: true, theme: nil, environment: nil, session: 1).first as? PeerInfoLoomEditEntry)?.environment)
        XCTAssertEqual((PeerInfoLoomEditEntry.fold(pair, enabled: true, theme: nil, environment: env, session: 1).first as? PeerInfoLoomEditEntry)?.cards.first?.rowRange, 0 ..< 2)
    }

    func testEntryEqualityInputRoutingAndFooterAccessibility() throws {
        UITestBootstrap.install()
        let env = testLightEnvironment()
        func nameBlock(_ rows: [Row], session: Int = 1) throws -> PeerInfoLoomEditEntry {
            try XCTUnwrap(replaceNames(rows, peer: editUser(), isContact: true, theme: nil, environment: env, session: session)[1] as? PeerInfoLoomEditEntry)
        }
        let names = try nameBlock(nameEntries())
        XCTAssertTrue(try names.isEqual(to: nameBlock(nameEntries(firstName: "Alicia", lastName: ""))))
        XCTAssertFalse(try names.isEqual(to: nameBlock(nameEntries(), session: 2)) || names.isEqual(to: nameBlock(nameEntries(bot: true))))

        func infoBlock(_ rows: [Row], session: Int = 1) throws -> PeerInfoLoomEditEntry {
            try XCTUnwrap(PeerInfoLoomEditEntry.fold(rows, enabled: true, environment: env, session: session).first as? PeerInfoLoomEditEntry)
        }
        let info = infoRows(title: "Channel", about: "About", channel: true)
        let original = try infoBlock(info)
        XCTAssertTrue(try original.isEqual(to: infoBlock(infoRows(title: "Typed", about: "Typed", channel: true))))
        XCTAssertFalse(try original.isEqual(to: infoBlock(info, session: 2)) || original.isEqual(to: infoBlock(infoRows(title: "Channel", about: nil, channel: true))))
        var differentFooter = info; differentFooter[2].metadata["infoFooter"] = "group"
        XCTAssertFalse(try original.isEqual(to: infoBlock(differentFooter)))

        let document = try PeerInfoLoomPage.source.bundledDocument()
        for bot in [false, true] {
            let note: CachedUserData.Note? = bot ? nil : .init(text: "Note", entities: [MessageTextEntity(range: 0 ..< 4, type: .Italic)])
            var draft = UserInfoEditingState(editingFirstName: bot ? "Lab Bot" : "Alice", editingLastName: bot ? "Bot desc" : "Cooper", editingNotes: note)
            let nameCard = PeerInfoEditCard(section: 0, fields: nameEntries(firstName: draft.editingFirstName ?? "", lastName: draft.editingLastName ?? "", bot: bot).compactMap(\.editField))
            let noteField = PeerInfoEditField(section: 1, id: .note, text: "Note", viewType: .singleItem, entities: [MessageTextEntity(range: 0 ..< 4, type: .Bold)])
            let cards = bot ? [nameCard] : [nameCard, PeerInfoEditCard(section: 1, fields: [noteField], gapHeight: 16)]
            let runtime = PeerInfoEditPageRuntime.make(document, record: PeerInfoLoomEditItem.makeRecord(session: 1, cards: cards, draft: PeerInfoEditEditing.namesDraft(draft), presentation: theme), editing: namesEditing({ draft }, { draft = $0 }))
            XCTAssertTrue(runtime.handle("input", ["firstName", "New name"]) && runtime.handle("input", ["lastName", ""]))
            XCTAssertEqual(draft, .init(editingFirstName: "New name", editingLastName: "", editingNotes: note))
            if !bot {
                XCTAssertEqual(runtime.value(of: "noteEntities"), [.record(["type": "italic", "offset": 0, "length": 4])])
                XCTAssertTrue(runtime.handle("input", ["note", "🙂 Update", [.record(["type": "bold", "offset": 3, "length": 6]), .record(["type": "italic", "offset": 9, "length": 1])]]))
                XCTAssertEqual(draft.editingNotes, .init(text: "🙂 Update", entities: [MessageTextEntity(range: 3 ..< 9, type: .Bold)]))
            }
        }
        let card = PeerInfoEditCard(section: 1, fields: info.compactMap(\.editField), peerKind: info.last?.footerPeer)
        var draftTitle: String?; var draftAbout = "About from draft"; var session = 7; var isEditing = true; var writes: [[String]] = []
        let editing = PeerInfoEditEditing(draft: {
            session == 7 && isEditing ? .record(["title": draftTitle.map(Value.string) ?? .null, "about": .string(draftAbout)]) : nil
        }, input: { id, text, _ in
            guard session == 7 && isEditing else { return }
            if id == .title { draftTitle = text; writes.append(["title", text]) }
            else if id == .about { draftAbout = text; writes.append(["about", text]) }
        })
        let runtime = PeerInfoEditPageRuntime.make(document, record: PeerInfoLoomEditItem.makeRecord(session: session, cards: [card], draft: editing.draft(), presentation: theme), editing: editing)
        runtime.activateSources()
        XCTAssertEqual(runtime.value(of: "title"), "Channel")
        XCTAssertEqual(runtime.value(of: "about"), "About from draft")
        XCTAssertTrue(runtime.handle("input", ["title", "Updated"]) && runtime.handle("input", ["about", ""]))
        isEditing = false; _ = runtime.handle("input", ["title", "After cancel"])
        isEditing = true; session += 1; _ = runtime.handle("input", ["about", "Old session"])
        XCTAssertEqual(writes, [["title", "Updated"], ["about", ""]])
        XCTAssertNil(editing.draft())

        LinkHooks.install(LinkHooks(callbackLink: { link, _ in link }, globalLinkExecutor: { TextViewInteractions() }, openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { link, _ in link }))
        let registry = PeerInfoProfileRowText()
        let footerRow = PeerInfoEditFooterItem(CGSize(width: 280, height: 200), stableId: 3, kind: .aboutFooter, text: "🙂 **Open** settings", viewType: .textBottomItem)
        _ = footerRow.makeSize(280); _ = footerRow.record(index: 0, text: registry)
        let copy = registry.selectedText(footerRow, proposed: NSRange(location: 3, length: 4))
        XCTAssertEqual(copy?.text, "Open"); XCTAssertEqual(copy?.attributes, [.bold(0 ..< 4)])
        let otherFooter = PeerInfoEditFooterItem(CGSize(width: 280, height: 200), stableId: 3, kind: .aboutFooter, text: "Other", viewType: .textBottomItem)
        _ = otherFooter.makeSize(280); _ = otherFooter.record(index: 0, text: registry)
        XCTAssertNil(registry.selectedText(otherFooter, proposed: nil))
        for (md, text, role, children) in [("[BotFather](botfather)", "BotFather", PlatformAccessibilityRole.link as PlatformAccessibilityRole?, false),
                                           ("**Open** [BotFather](botfather) to edit.", "Open BotFather to edit.", nil, true), ("**Open** settings", "Open settings", .staticText, false)] {
            let item = PeerInfoEditFooterItem(CGSize(width: 185, height: 250), stableId: 1, kind: .botFooter, text: md, viewType: .textBottomItem, linkAction: { _ in })
            XCTAssertEqual(item.accessibilityLabel, text); XCTAssertEqual(item.accessibilityRole, role)
            XCTAssertEqual(item.accessibilityIncludesChildren, children); XCTAssertEqual(item.linkValues.count, role == .staticText ? 0 : 1)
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
                if current === original { XCTAssertTrue(original.finishSubmission()) }
                cancelled.fulfill()
            }).start())
            return modalOperation
        }
        let subscription = outer.start(completed: { controllerCompleted = true })
        modalOperation.dispose()
        modalOperation.dispose()
        wait(for: [cancelled], timeout: 1)
        XCTAssertFalse(controllerCompleted || original.hasPendingLoomSubmission || original.finishSubmission())
        current = newer
        newer.hasPendingLoomSubmission = true
        subscription.dispose()
        XCTAssertTrue(current === newer && newer.hasPendingLoomSubmission)
    }

    func testNaturalSaveCompletionAndFailureDoNotDispatchCancellation() {
        enum SaveError { case failed }
        let session = PeerInfoEditSession(id: 1)
        let cancelled = expectation(description: "a terminal outcome is not a cancelled request")
        cancelled.isInverted = true
        var completed = false; var failed = false
        let first = session.observeCancellation(Signal<Void, SaveError>.complete(), cancelled: { cancelled.fulfill() }).start(completed: { completed = true })
        let second = session.observeCancellation(Signal<Void, SaveError>.fail(.failed), cancelled: { cancelled.fulfill() }).start(error: { _ in failed = true })
        first.dispose(); second.dispose()
        wait(for: [cancelled], timeout: 0.1)
        XCTAssertTrue(completed && failed)
    }

    func testPendingSessionsRejectInput() {
        let session = PeerInfoEditSession(id: 1)
        XCTAssertTrue(session.acceptsInput(savingData: false))
        XCTAssertFalse(session.acceptsInput(savingData: true))
        session.hasPendingLoomSubmission = true
        XCTAssertFalse(session.acceptsInput(savingData: false))
        XCTAssertTrue(session.finishSubmission() && session.acceptsInput(savingData: false))
    }

    func testRecoveryKeepsAnInterveningNonTextResponder() {
        final class Button: LoomFocusTarget {}
        final class FocusWindow: LoomHostWindow {
            let frame = CGRect.zero, backingScaleFactor: CGFloat = 1
            let windowNumber = 1, isKeyWindow = true
            var focusTarget: LoomFocusTarget?
            init(_ target: LoomFocusTarget?) { focusTarget = target }
            func convertPoint(toScreen point: CGPoint) -> CGPoint { point }
            func convertPoint(fromScreen point: CGPoint) -> CGPoint { point }
            func makeKeyAndOrderFront(_ sender: Any?) {}
        }
        for initial in [nil, Button()] {
            let window = FocusWindow(initial), button = Button()
            let origin = PeerInfoEditFocusOrigin(window)
            XCTAssertTrue(origin.matches(window))
            XCTAssertFalse(origin.matches(FocusWindow(initial)))
            window.focusTarget = button
            XCTAssertFalse(origin.matches(window))
            XCTAssertTrue(window.focusTarget === button)
        }
    }
}
