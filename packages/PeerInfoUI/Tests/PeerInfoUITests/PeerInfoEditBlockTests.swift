import Foundation
import HostedRows
import InputDataUI
import InputView
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerInfoUI

final class PeerInfoEditBlockTests: PeerInfoInstalledTestCase {
    private func row(_ index: Int, _ action: PeerInfoEditActionKind? = nil, field: PeerInfoEditField? = nil, section: Int = 0, metadata: LoomRecord = [:],
                     content: PeerInfoEntry.Content = .init { HostedRowItem($1, stableId: $0.stableId) }) -> PeerInfoEntry {
        var input = metadata
        if let field { input = ["id": .string(field.id.rawValue), "text": .string(field.text), "peer": field.peerKind.map(Value.string) ?? .null] }
        return PeerInfoEntry(placement: .init(section: field?.section ?? section, position: field?.viewType ?? .legacy, id: index, order: index, action: action, input: input, noteEntities: field?.entities ?? []),
                             content: content)
    }

    private func fold(_ entries: [PeerInfoEntry], enabled: Bool = true, includesNotes: Bool = false, environment: LoomUIEnvironment?, session: Int) -> [PeerInfoEntry] {
        PeerInfoEditBlock.fold(entries, enabled: enabled, includesNotes: includesNotes, environment: environment, session: session) { HostedRowItem($2, stableId: $1) }
    }

    private func block(_ entry: PeerInfoEntry?) -> PeerInfoEditBlock? { entry?.content.facts.first as? PeerInfoEditBlock }

    private func records(_ value: Value?) -> [LoomRecord] { (value?.asList ?? []).map { PeerInfoHeaderInk.record($0) } }

    private func ids(_ entries: some Sequence<PeerInfoEntry>) -> [Int] { entries.compactMap { block($0) == nil ? $0.placement.id : nil } }

    private func editUser(bot: Bool = false, canEdit: Bool = true, coloured: Bool = false) -> TelegramUser {
        testUser(id: 7_770_401, firstName: bot ? "Lab Bot" : "Alice", lastName: bot ? nil : "Cooper",
                 botInfo: bot ? BotUserInfo(flags: canEdit ? [.canEdit] : [], inlinePlaceholder: nil) : nil,
                 flags: coloured ? [.isPremium] : [], nameColor: coloured ? .preset(.blue) : nil, profileColor: coloured ? .blue : nil)
    }

    private func replaceNames(_ entries: [PeerInfoEntry], peer: TelegramUser, isContact: Bool, environment: LoomUIEnvironment?, session: Int) -> [PeerInfoEntry] {
        fold(entries, enabled: peer.botInfo.map { $0.flags.contains(.canEdit) } ?? isContact, includesNotes: isContact, environment: environment, session: session)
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
        rows.append(row(3, section: 1, metadata: ["infoFooter": channel ? "channel" : "group"], content: .init {
            PeerInfoEditFooterItem($1, stableId: $0.stableId, kind: .aboutFooter, text: "Edit **description**", viewType: .textBottomItem)
        }))
        return rows
    }

    func testEditFoldsCoverNamesNotesInfoActionsAndRejectBrokenRuns() throws {
        let env = testLightEnvironment()
        for bot in [false, true] {
            let rows = nameEntries(bot: bot)
            let folded = replaceNames(rows, peer: editUser(bot: bot), isContact: !bot, environment: env, session: 4)
            let block = try XCTUnwrap(self.block(folded[1]))
            XCTAssertEqual(folded.count, 3)
            XCTAssertEqual(ids(block.rows), [103, 104])
            XCTAssertEqual(records(records(block.editor["cards"])[0]["fields"]).map { $0["peerKind"]?.asString }, [nil, bot ? "bot" : "user"])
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
        func fieldIDs(_ block: PeerInfoEditBlock?) -> [[String?]] {
            records(block?.editor["cards"]).map { records($0["fields"]).map { $0["id"]?.asString } }
        }
        XCTAssertEqual(fieldIDs(coloured), [["firstName", "lastName"], ["note"]])
        XCTAssertEqual(records(coloured.editor["cards"])[1]["footerIndex"]?.asInt, 4)
        XCTAssertEqual(records(coloured.editor["cards"])[1]["gapHeight"]?.asDouble, 16)
        XCTAssertEqual(fieldIDs(block(fold(withNotes, includesNotes: false, environment: env, session: 4)[1])), [["firstName", "lastName"]])
        for pos in 3 ... 5 {
            var broken = withNotes; broken.insert(row(160), at: pos)
            XCTAssertEqual(fieldIDs(block(fold(broken, includesNotes: true, environment: env, session: 4)[1])), [["firstName", "lastName"]])
        }
        XCTAssertEqual(fieldIDs(block(fold(Array(withNotes.dropLast(2)), includesNotes: true, environment: env, session: 4)[1])), [["firstName", "lastName"]])

        for (channel, title, about) in [(false, "Group", "About"), (false, "Group", nil), (false, nil, "About"), (true, "Channel", "About"), (true, "Channel", nil), (true, nil, "About")] {
            let info = infoRows(title: title, about: about, channel: channel)
            let res = fold([row(0)] + info + [row(4)], enabled: true, environment: env, session: 7)
            let block = try XCTUnwrap(self.block(res[1]))
            XCTAssertEqual(res.count, 3)
            XCTAssertEqual(records(records(block.editor["cards"])[0]["fields"]).map { $0["text"]?.asString }, [title, about].filter { $0 != nil })
            XCTAssertEqual(records(block.editor["cards"])[0]["peerKind"]?.asString, info.last?.placement.input?["infoFooter"]?.asString)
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
        XCTAssertEqual(ids(blocks[0].rows[blocks[0].actionRange]), [200, 201, 202])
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
        XCTAssertEqual(block(fold(pair, enabled: true, environment: env, session: 1).first)?.actionRange, 0 ..< 2)
    }

    func testEntryEqualityInputRoutingAndFooterAccessibility() throws {
        let env = testLightEnvironment()
        func editBlock(_ rows: [PeerInfoEntry], at index: Int = 0, session: Int = 1) throws -> PeerInfoEditBlock {
            try XCTUnwrap(block(fold(rows, includesNotes: true, environment: env, session: session)[index]))
        }
        let names = try editBlock(nameEntries(), at: 1)
        XCTAssertEqual(names, try editBlock(nameEntries(firstName: "Alicia", lastName: ""), at: 1))
        XCTAssertFalse(try names == editBlock(nameEntries(), at: 1, session: 2) || names == editBlock(nameEntries(bot: true), at: 1))

        let info = infoRows(title: "Channel", about: "About", channel: true)
        let original = try editBlock(info)
        XCTAssertEqual(original, try editBlock(infoRows(title: "Typed", about: "Typed", channel: true)))
        XCTAssertFalse(try original == editBlock(info, session: 2) || original == editBlock(infoRows(title: "Channel", about: nil, channel: true)))
        var differentFooter = info; differentFooter[2].placement.input?["infoFooter"] = "group"
        XCTAssertNotEqual(original, try editBlock(differentFooter))

        for bot in [false, true] {
            let note: CachedUserData.Note? = bot ? nil : .init(text: "Note", entities: [MessageTextEntity(range: 0 ..< 4, type: .Italic)])
            let draft = UserInfoEditingState(editingFirstName: bot ? "Lab Bot" : "Alice", editingLastName: bot ? "Bot desc" : "Cooper", editingNotes: note)
            let entries = nameEntries(firstName: draft.editingFirstName ?? "", lastName: draft.editingLastName ?? "", bot: bot)
            let notes = notesEntries("Note", entities: [MessageTextEntity(range: 0 ..< 4, type: .Bold)])
            let block = try editBlock(bot ? entries : Array(entries.dropLast()) + notes, at: 1)
            let arguments = testUserArgs(peerId: editUser(bot: bot).id, state: UserInfoState(editingState: draft))
            arguments.beginLoomEditSession()
            let page = testPage()
            defer { withExtendedLifetime(page) {} }
            page.peerInfoMerge(peerInfoInsert([block.item(1, page.bounds.size, arguments)]))
            let view = try XCTUnwrap(page.screen?.platformView)
            XCTAssertTrue(view.dispatch("input", ["firstName", "New name"]) && view.dispatch("input", ["lastName", ""]))
            XCTAssertEqual((arguments.state as? UserInfoState)?.editingState, .init(editingFirstName: "New name", editingLastName: "", editingNotes: note))
            if !bot {
                let saved = testPage()
                let item = PeerInfoLoomEditItem(saved.bounds.size, stableId: 1, context: arguments.context, environment: env, block: block, editing: nil)
                saved.peerInfoMerge(peerInfoInsert([item]))
                XCTAssertEqual(saved.screen?.slotValue("noteEntities"), [.record(["type": "bold", "offset": 0, "length": 4])])
                XCTAssertEqual(view.value(of: "noteEntities"), [.record(["type": "italic", "offset": 0, "length": 4])])
                XCTAssertTrue(view.dispatch("input", ["note", "🙂 Update", [.record(["type": "bold", "offset": 3, "length": 6]), .record(["type": "italic", "offset": 9, "length": 1])]]))
                XCTAssertEqual((arguments.state as? UserInfoState)?.editingState?.editingNotes, .init(text: "🙂 Update", entities: [MessageTextEntity(range: 3 ..< 9, type: .Bold)]))
            }
        }
        var draftTitle: String?; var draftAbout = "About from draft"; var session = 7; var isEditing = true; var writes: [[String]] = []
        let editing = PeerInfoEditEditing(draft: {
            session == 7 && isEditing ? .record(["title": draftTitle.map(Value.string) ?? .null, "about": .string(draftAbout)]) : nil
        }, input: { id, text, _ in
            guard session == 7 && isEditing else { return }
            if id == .title { draftTitle = text; writes.append(["title", text]) }
            else if id == .about { draftAbout = text; writes.append(["about", text]) }
        })
        let reset = row(4, .row, content: .init { PeerInfoActionRowItem($1, stableId: $0.stableId, role: ["title": "Reset"], viewType: .singleItem) })
        let diagnostics = LoomDiagnostics(), active = PeerInfoEditSession(id: session)
        let page = diagnostics.withRecording { testPage() }
        let item = PeerInfoLoomEditItem(page.bounds.size, stableId: 1, context: EntryTestContext(), environment: env,
                                        block: try editBlock(info + [reset], session: session), editing: editing, editSession: active)
        page.peerInfoMerge(peerInfoInsert([item]))
        let view = try XCTUnwrap(page.screen?.platformView)
        let edit = PeerInfoHeaderInk.record(records(view.value(of: "rows")).first?["edit"])
        let footer = PeerInfoHeaderInk.record(edit["footerRow"]), action = records(edit["actions"]).first
        XCTAssertEqual([footer["id"], footer["index"], footer["markdown"], footer["plain"]], ["a2", 2, "Edit **description**", "Edit description"])
        XCTAssertEqual([action?["id"], action?["index"], action?["name"]], ["a3", 3, "Reset"])
        XCTAssertEqual(view.value(of: "title"), "Channel")
        XCTAssertEqual(view.value(of: "about"), "About from draft")
        view.updateNow()
        let short = item.height
        for (text, grows) in [(String(repeating: "Long description ", count: 12), true), ("Short", false)] {
            view.set("about", .string(text))
            XCTAssertTrue(view.dispatch("input", ["about", .string(text)]))
            view.updateNow()
            XCTAssertEqual(item.height > short, grows)
            XCTAssertEqual(item.height, try XCTUnwrap(view.pageRect(id: PeerInfoLoomPage.cardNS(1) + "body")).height)
        }
        writes = []
        XCTAssertTrue(view.dispatch("input", ["title", "Updated"]) && view.dispatch("input", ["about", ""]))
        active.hasPendingLoomSubmission = true
        page.peerInfoReload(row: 0, animated: false)
        var updates: [Value?] = []
        diagnostics.onEntry = { if $0.kind == "handled", $0.name == "updatePage" || $0.name == "updateEdit" { updates.append($0.arguments?.first) } }
        page.peerInfoMerge(peerInfoInsert([]))
        diagnostics.onEntry = nil
        if LoomDiagnostics.isAvailable { XCTAssertEqual(updates, [page.rowsValue()]) }
        XCTAssertEqual(view.value(of: "editSaving"), .bool(true))
        XCTAssertEqual(view.value(of: "editGradientSession"), .int(session))
        view.dispatch("input", ["title", "While saving"])
        XCTAssertTrue(active.finishSubmission())
        page.peerInfoMerge(peerInfoInsert([]))
        XCTAssertEqual(view.value(of: "editSaving"), .bool(false))
        isEditing = false; view.dispatch("input", ["title", "After cancel"])
        isEditing = true; session += 1; view.dispatch("input", ["about", "Old session"])
        withExtendedLifetime(page) { XCTAssertEqual(writes, [["title", "Updated"], ["about", ""]]) }
        XCTAssertNil(editing.draft())

        let footerRow = PeerInfoEditFooterItem(CGSize(width: 280, height: 200), stableId: 3, kind: .aboutFooter, text: "🙂 **Open** settings", viewType: .textBottomItem)
        _ = footerRow.makeSize(280); _ = footerRow.record(index: 0)
        let copy = footerRow.selectionText(NSRange(location: 3, length: 4))
        XCTAssertEqual(copy?.text, "Open"); XCTAssertEqual(copy?.attributes, [.bold(0 ..< 4)])
        let otherFooter = PeerInfoEditFooterItem(CGSize(width: 280, height: 200), stableId: 3, kind: .aboutFooter, text: "Other", viewType: .textBottomItem)
        _ = otherFooter.makeSize(280); _ = otherFooter.record(index: 0)
        XCTAssertNil(otherFooter.selectionText(nil))
        XCTAssertNil(otherFooter.selectionText(NSRange(location: 3, length: 4)))
        XCTAssertNil(footerRow.selectionText(nil))
        XCTAssertEqual(footerRow.selectionText(NSRange(location: 8, length: 8))?.text, "settings")
        for (md, text, role, children) in [("[BotFather](botfather)", "BotFather", PlatformAccessibilityRole.link as PlatformAccessibilityRole?, false),
                                           ("**Open** [BotFather](botfather) to edit.", "Open BotFather to edit.", nil, true), ("**Open** settings", "Open settings", .staticText, false)] {
            let item = PeerInfoEditFooterItem(CGSize(width: 185, height: 250), stableId: 1, kind: .botFooter, text: md, viewType: .textBottomItem, linkAction: { _ in })
            guard case let .record(record) = item.record(index: 0) else { return XCTFail() }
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
