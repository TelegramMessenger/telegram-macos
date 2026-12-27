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
    private func row(_ index: Int, _ action: PeerInfoEditActionKind? = nil, field: PeerInfoEditField? = nil, section: Int = 0, metadata: LoomRecord = [:]) -> PeerInfoEntry {
        var input = metadata
        if let field { input = ["id": .string(field.id.rawValue), "text": .string(field.text), "peer": field.peerKind.map(Value.string) ?? .null] }
        return PeerInfoEntry(placement: .init(section: field?.section ?? section, position: field?.viewType ?? .legacy, id: index, order: index, action: action, input: input, noteEntities: field?.entities ?? []),
                             content: .init { HostedRowItem($1, stableId: $0.stableId) })
    }

    private func fold(_ entries: [PeerInfoEntry], enabled: Bool = true, includesNotes: Bool = false, environment: LoomUIEnvironment?, session: Int) -> [PeerInfoEntry] {
        PeerInfoEditBlock.fold(entries, enabled: enabled, includesNotes: includesNotes, environment: environment, session: session) { HostedRowItem($2, stableId: $1) }
    }

    private func block(_ entry: PeerInfoEntry?) -> PeerInfoEditBlock? { entry?.content.facts.first as? PeerInfoEditBlock }

    private func ids(_ entries: some Sequence<PeerInfoEntry>) -> [Int] { entries.compactMap { block($0) == nil ? $0.placement.id : nil } }

    private func editUser(bot: Bool = false, canEdit: Bool = true, coloured: Bool = false) -> TelegramUser {
        testUser(id: 7_770_401, firstName: bot ? "Lab Bot" : "Alice", lastName: bot ? nil : "Cooper",
                 botInfo: bot ? BotUserInfo(flags: canEdit ? [.canEdit] : [], inlinePlaceholder: nil) : nil,
                 flags: coloured ? [.isPremium] : [], nameColor: coloured ? .preset(.blue) : nil, profileColor: coloured ? .blue : nil)
    }

    private func replaceNames(_ entries: [PeerInfoEntry], peer: TelegramUser, isContact: Bool, environment: LoomUIEnvironment?, session: Int) -> [PeerInfoEntry] {
        fold(entries, enabled: peer.botInfo.map { $0.flags.contains(.canEdit) } ?? isContact, includesNotes: isContact, environment: environment, session: session)
    }

    private func namesEditing(_ get: @escaping () -> UserInfoEditingState, _ set: @escaping (UserInfoEditingState) -> Void) -> PeerInfoEditEditing {
        PeerInfoEditEditing(draft: { PeerInfoEditEditing.namesDraft(get()) }, input: { id, text, entities in
            var d = get()
            if id == .firstName { d.editingFirstName = text } else if id == .lastName { d.editingLastName = text } else if id == .note { d.editingNotes = .init(text: text, entities: ChatTextRecords.messageEntities(text, entities)) }
            set(d)
        })
    }

    private func nameEntries(firstName: String = "Alice", lastName: String = "Cooper", bot: Bool = false) -> [PeerInfoEntry] {
        [row(100), row(103, field: .init(section: 0, id: .firstName, text: firstName, viewType: .firstItem)),
         row(104, field: .init(section: 0, id: .lastName, peerKind: bot ? "bot" : "user", text: lastName, viewType: .lastItem)), row(200)]
    }

    private func notesEntries(_ text: String, entities: [MessageTextEntity] = []) -> [PeerInfoEntry] {
        [row(1_000, metadata: ["height": .double(16)]),
         row(105, field: .init(section: 1, id: .note, text: text, viewType: .singleItem, entities: entities)),
         row(106, section: 1, metadata: ["notesFooter": true])]
    }

    private func infoRows(title: String?, about: String?, channel: Bool = false) -> [PeerInfoEntry] {
        var rows: [PeerInfoEntry] = []
        if let title { rows.append(row(1, field: .init(section: 1, id: .title, peerKind: channel ? "channel" : "group", text: title, viewType: about == nil ? .singleItem : .firstItem))) }
        if let about { rows.append(row(2, field: .init(section: 1, id: .about, text: about, viewType: title == nil ? .singleItem : .lastItem))) }
        rows.append(row(3, section: 1, metadata: ["infoFooter": channel ? "channel" : "group"]))
        return rows
    }

    func testEditFoldsCoverNamesNotesInfoActionsAndRejectBrokenRuns() throws {
        UITestBootstrap.install()
        let env = testLightEnvironment()
        for bot in [false, true] {
            let rows = nameEntries(bot: bot)
            let folded = replaceNames(rows, peer: editUser(bot: bot), isContact: !bot, environment: env, session: 4)
            let block = try XCTUnwrap(self.block(folded[1]))
            XCTAssertEqual(folded.count, 3)
            XCTAssertEqual(ids(block.rows), [103, 104])
            XCTAssertEqual(block.cards[0].fields.map(\.peerKind), [nil, bot ? "bot" : "user"])
            XCTAssertEqual(folded[1].stableId, AnyHashable(60_000))
            XCTAssertTrue(folded[1] < rows[3] && !(folded[1] < rows[0]))
            XCTAssertEqual(replaceNames([rows[0], rows[1], rows[3], rows[2]], peer: editUser(bot: bot), isContact: !bot, environment: env, session: 4).count, 4)
        }
        let rows = nameEntries()
        XCTAssertNil(block(replaceNames(rows, peer: editUser(), isContact: true, environment: nil, session: 0)[1])?.environment)
        for peer in [editUser(coloured: true), editUser(), editUser(bot: true, canEdit: false)] {
            XCTAssertEqual(replaceNames(rows, peer: peer, isContact: false, environment: env, session: 0).count, rows.count)
        }
        let withNotes = Array(rows.prefix(3)) + notesEntries("Lab note") + [rows[3]]
        let coloured = try XCTUnwrap(block(replaceNames(withNotes, peer: editUser(coloured: true), isContact: true, environment: env, session: 4)[1]))
        XCTAssertEqual(coloured.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName], [.note]])
        XCTAssertEqual(coloured.cards[1].footerIndex, 4)
        XCTAssertEqual(coloured.cards[1].gapHeight, 16)
        XCTAssertEqual(block(fold(withNotes, includesNotes: false, environment: env, session: 4)[1])?.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName]])
        for pos in 3 ... 5 {
            var broken = withNotes; broken.insert(row(160), at: pos)
            XCTAssertEqual(block(fold(broken, includesNotes: true, environment: env, session: 4)[1])?.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName]])
        }
        XCTAssertEqual(block(fold(Array(withNotes.dropLast(2)), includesNotes: true, environment: env, session: 4)[1])?.cards.map { $0.fields.map(\.id) }, [[.firstName, .lastName]])

        for (channel, title, about) in [(false, "Group", "About"), (false, "Group", nil), (false, nil, "About"), (true, "Channel", "About"), (true, "Channel", nil), (true, nil, "About")] {
            let info = infoRows(title: title, about: about, channel: channel)
            let res = fold([row(0)] + info + [row(4)], enabled: true, environment: env, session: 7)
            let block = try XCTUnwrap(self.block(res[1]))
            XCTAssertEqual(res.count, 3)
            XCTAssertEqual(block.cards[0].fields.map(\.text), [title, about].compactMap { $0 })
            XCTAssertEqual(block.cards[0].peerKind, info.last?.placement.input?["infoFooter"]?.asString)
        }
        let full = infoRows(title: "Channel", about: "About", channel: true)
        var wrongSection = full; wrongSection[2].placement.section = 2
        let u = row(4)
        XCTAssertNil(block(fold(full, enabled: true, environment: nil, session: 7).first)?.environment)
        for (bad, enabled) in [(full, false), ([full[0], u, full[1], full[2]], true), ([full[0], full[1], u, full[2]], true), (Array(full.dropLast()), true), (wrongSection, true), (infoRows(title: nil, about: nil, channel: true), true)] {
            XCTAssertFalse(fold(bad, enabled: enabled, environment: env, session: 7).contains { block($0) != nil })
        }

        let actions: [PeerInfoEntry] = [
            row(200, .gap), row(201, .row), row(202, .row),
            row(203, .standaloneFooter), row(204, .gap), row(205, .row),
            row(206, .gap), row(207),
        ]
        let combined = replaceNames(Array(rows.dropLast()) + actions, peer: editUser(), isContact: true, environment: env, session: 2)
        let blocks = combined.compactMap { block($0) }
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(ids(blocks[0].rows[try XCTUnwrap(blocks[0].cards[1].rowRange)]), [200, 201, 202])
        XCTAssertTrue(blocks[1].isStandaloneFooter)
        XCTAssertEqual(ids(blocks[2].rows), [205])
        XCTAssertEqual(ids(combined), [100, 204, 206, 207])
        let footerOnly: [PeerInfoEntry] = [row(1), row(2, .standaloneFooter), row(3)]
        let footer = try XCTUnwrap(block(fold(footerOnly, enabled: true, environment: env, session: 1)[1]))
        XCTAssertTrue(footer.isStandaloneFooter)
        XCTAssertEqual(fold(footerOnly, environment: env, session: 1)[1].stableId, footerOnly[1].stableId)
        let pair: [PeerInfoEntry] = [row(1, .row), row(2, .row)]
        XCTAssertEqual(fold(pair, enabled: false, environment: env, session: 1).count, 2)
        XCTAssertNil(block(fold(pair, enabled: true, environment: nil, session: 1).first)?.environment)
        XCTAssertEqual(block(fold(pair, enabled: true, environment: env, session: 1).first)?.cards.first?.rowRange, 0 ..< 2)
    }

    func testEntryEqualityInputRoutingAndFooterAccessibility() throws {
        UITestBootstrap.install()
        let env = testLightEnvironment()
        func nameBlock(_ rows: [PeerInfoEntry], session: Int = 1) throws -> PeerInfoEditBlock {
            try XCTUnwrap(block(replaceNames(rows, peer: editUser(), isContact: true, environment: env, session: session)[1]))
        }
        let names = try nameBlock(nameEntries())
        XCTAssertEqual(names, try nameBlock(nameEntries(firstName: "Alicia", lastName: "")))
        XCTAssertFalse(try names == nameBlock(nameEntries(), session: 2) || names == nameBlock(nameEntries(bot: true)))

        func infoBlock(_ rows: [PeerInfoEntry], session: Int = 1) throws -> PeerInfoEditBlock {
            try XCTUnwrap(block(fold(rows, enabled: true, environment: env, session: session).first))
        }
        let info = infoRows(title: "Channel", about: "About", channel: true)
        let original = try infoBlock(info)
        XCTAssertEqual(original, try infoBlock(infoRows(title: "Typed", about: "Typed", channel: true)))
        XCTAssertFalse(try original == infoBlock(info, session: 2) || original == infoBlock(infoRows(title: "Channel", about: nil, channel: true)))
        var differentFooter = info; differentFooter[2].placement.input?["infoFooter"] = "group"
        XCTAssertNotEqual(original, try infoBlock(differentFooter))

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
        let card = PeerInfoEditCard(section: 1, fields: info.compactMap(\.editField), peerKind: info.last?.placement.input?["infoFooter"]?.asString)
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
            guard case let .record(record) = item.record(index: 0, text: PeerInfoProfileRowText()) else { return XCTFail() }
            XCTAssertEqual(record["plain"]?.asString, text)
            XCTAssertEqual(record["wholeLink"], .bool(role == .link))
            XCTAssertEqual(item.exposesLinks, children); XCTAssertEqual(item.linkValues.count, role == .staticText ? 0 : 1)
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
        let session = PeerInfoEditSession(id: 1)
        let cancelled = expectation(description: "a terminal outcome is not a cancelled request")
        cancelled.isInverted = true
        var completed = false, failed = false, answer: (() -> Void)?
        let slow = Signal<Never, UpdateError> { end in answer = end.putCompletion; return EmptyDisposable }
        let first = session.observeCancellation(PeerInfoEditSession.saving([.complete(), .complete()]), cancelled: { cancelled.fulfill() }).start(completed: { completed = true })
        let second = session.observeCancellation(PeerInfoEditSession.saving([.fail(.generic), slow]), cancelled: { cancelled.fulfill() }).start(error: { _ in failed = true })
        XCTAssertTrue(completed && !failed, "a refusal waits for the other request"); answer?()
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
