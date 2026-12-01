import AppKit
import XCTest
@testable import HarnessCore

final class DictationPasteTests: XCTestCase {
    private func snapshot(_ type: String, _ bytes: [UInt8]) -> DictationClipboardSnapshot {
        DictationClipboardSnapshot(items: [[DictationClipboardFlavor(type: type, data: Data(bytes))]])
    }

    func testRapidPastesKeepTheOriginalClipboardForTheLatestRestore() {
        var restore = DictationClipboardRestore()
        let original = snapshot("public.png", [1, 2, 3])
        let first = restore.register(previous: original, previousChangeCount: 10, insertedChangeCount: 12)
        let second = restore.register(previous: snapshot("public.utf8-plain-text", Array("first".utf8)), previousChangeCount: 12, insertedChangeCount: 14)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(restore.original, original)
        XCTAssertEqual(restore.lastChangeCount, 14)
        XCTAssertNil(restore.take(generation: first, changeCount: 14))
        XCTAssertEqual(restore.original, original)
        XCTAssertEqual(restore.take(generation: second, changeCount: 14), original)
        XCTAssertNil(restore.original)
        XCTAssertNil(restore.lastChangeCount)
    }

    func testAKeptPasteLeavesNothingToRestore() {
        var restore = DictationClipboardRestore()
        let pending = restore.register(previous: snapshot("public.utf8-plain-text", Array("before".utf8)), previousChangeCount: 10, insertedChangeCount: 12)
        restore.keep()
        XCTAssertNotEqual(restore.generation, pending)
        XCTAssertNil(restore.original)
        XCTAssertNil(restore.lastChangeCount)
        let now = snapshot("public.utf8-plain-text", Array("kept dictation".utf8))
        _ = restore.register(previous: now, previousChangeCount: 12, insertedChangeCount: 14)
        XCTAssertEqual(restore.original, now)
    }

    func testAClipboardChangedAfterThePasteDropsTheOriginal() {
        var restore = DictationClipboardRestore()
        let generation = restore.register(previous: snapshot("public.png", [9]), previousChangeCount: 3, insertedChangeCount: 4)
        XCTAssertNil(restore.take(generation: generation, changeCount: 5))
        XCTAssertNil(restore.original)
        XCTAssertNil(restore.lastChangeCount)
        let next = restore.register(previous: snapshot("public.png", [7]), previousChangeCount: 5, insertedChangeCount: 6)
        XCTAssertEqual(restore.take(generation: next, changeCount: 6), snapshot("public.png", [7]))
    }

    func testAConcealedSnapshotIsNeverKept() {
        let secret = DictationClipboardSnapshot(items: [[
            DictationClipboardFlavor(type: "public.utf8-plain-text", data: Data("hunter2".utf8)),
            DictationClipboardFlavor(type: DictationClipboardSnapshot.concealedType, data: Data())
        ]])
        XCTAssertTrue(secret.isConcealed)
        XCTAssertNil(secret.restorable)
        var restore = DictationClipboardRestore()
        let generation = restore.register(previous: secret.restorable, previousChangeCount: 1, insertedChangeCount: 2)
        XCTAssertNil(restore.take(generation: generation, changeCount: 2))
        XCTAssertFalse(snapshot("public.png", [1]).isConcealed)
    }

    func testSkipsRegenerableSystemTranslations() {
        XCTAssertFalse(DictationClipboard.shouldPreserve(flags: 1 << 8, hasAuthoritative: true))
        XCTAssertTrue(DictationClipboard.shouldPreserve(flags: 0, hasAuthoritative: true))
        XCTAssertTrue(DictationClipboard.shouldPreserve(flags: 1 << 8, hasAuthoritative: false))
    }

    func testRejectedCommitDoesNotWritePasteOrRestore() {
        var steps: [String] = []
        XCTAssertThrowsError(try DictationClipboard.commitPrepared(prepare: { steps.append("prepare") }, commit: {
            steps.append("commit")
            return false
        }, paste: { (_: Void) in
            steps.append("write")
        })) { error in
            XCTAssertEqual(error as? DictationPasteError, .cancelled)
        }
        XCTAssertEqual(steps, ["prepare", "commit"])
    }

    func testFailedPreparationDoesNotCommitOrWrite() {
        XCTAssertThrowsError(try DictationClipboard.commitPrepared(prepare: { () throws -> Void in throw DictationPasteError.clipboardChanged }, commit: {
            XCTFail("failed preparation must stay cancellable")
            return true
        }, paste: { (_: Void) in
            XCTFail("failed preparation must not touch the clipboard")
        })) { error in
            XCTAssertEqual(error as? DictationPasteError, .clipboardChanged)
        }
    }

    func testSequentialPastesSettleBeforeTheNextWrite() throws {
        var steps: [String] = []
        for _ in 0 ..< 2 {
            try DictationClipboard.complete(post: { steps.append("post") }, scheduleRestore: { steps.append("restore") }, wait: { delay in
                XCTAssertEqual(delay, DictationClipboard.settleDelay)
                steps.append("settle")
            })
        }
        XCTAssertEqual(steps, ["post", "restore", "settle", "post", "restore", "settle"])
    }

    func testAFailedPostStillSchedulesTheRestoreWithoutSettling() {
        var steps: [String] = []
        XCTAssertThrowsError(try DictationClipboard.complete(post: {
            steps.append("post")
            throw DictationPasteError.event
        }, scheduleRestore: { steps.append("restore") }, wait: { _ in steps.append("settle") }))
        XCTAssertEqual(steps, ["post", "restore"])
    }

    func testThePreparedSnapshotIsUsedOnlyWhileTheChangeCountMatches() throws {
        let prepared = DictationPreparedClipboard(changeCount: 4, snapshot: snapshot("public.png", [1]))
        var captures = 0
        let fresh = snapshot("public.png", [2])
        let reused = try DictationClipboard.snapshotForPaste(prepared: prepared, changeCount: { 4 }, capture: {
            captures += 1
            return fresh
        })
        XCTAssertEqual(reused.snapshot, prepared.snapshot)
        XCTAssertEqual(reused.changeCount, 4)
        XCTAssertEqual(captures, 0)
        let recaptured = try DictationClipboard.snapshotForPaste(prepared: prepared, changeCount: { 5 }, capture: {
            captures += 1
            return fresh
        })
        XCTAssertEqual(recaptured.snapshot, fresh)
        XCTAssertEqual(captures, 1)
        var count = 5
        XCTAssertThrowsError(try DictationClipboard.snapshotForPaste(prepared: nil, changeCount: {
            count += 1
            return count
        }, capture: { fresh })) { error in
            XCTAssertEqual(error as? DictationPasteError, .clipboardChanged)
        }
    }

    func testClipboardSnapshotPreservesMultipleItemsAndFormats() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let expected: [[(String, [UInt8])]] = [
            [("org.telegram.fixture.text", Array("text".utf8)), ("org.telegram.fixture.rich", Array("rich text".utf8))],
            [("org.telegram.fixture.image", [1, 2, 3, 4])]
        ]
        let items = expected.map { types -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, bytes) in types {
                XCTAssertTrue(item.setData(Data(bytes), forType: NSPasteboard.PasteboardType(type)))
            }
            return item
        }
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects(items))
        let name = pasteboard.name.rawValue
        let captured = try DictationClipboard.capture(pasteboardNamed: name)
        XCTAssertEqual(captured.items.map { $0.map(\.type) }, expected.map { $0.map(\.0) })
        pasteboard.clearContents()
        try DictationClipboard.restore(captured, pasteboardNamed: name)
        XCTAssertEqual(try DictationClipboard.capture(pasteboardNamed: name), captured)
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 2)
        XCTAssertEqual(pasteboard.pasteboardItems?.last?.data(forType: NSPasteboard.PasteboardType("org.telegram.fixture.image")), Data([1, 2, 3, 4]))
    }

    func testDetectsTheChromiumMajorVersionFromTheBundleFramework() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-chromium-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func bundle(_ name: String, _ frameworks: [(String, [String])]) throws -> URL {
            let bundle = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            for (framework, versions) in frameworks {
                for version in versions {
                    let path = bundle.appendingPathComponent("Contents/Frameworks").appendingPathComponent(framework).appendingPathComponent("Versions").appendingPathComponent(version)
                    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
                }
            }
            return bundle
        }
        let chrome = try bundle("Google Chrome.app", [("Google Chrome Framework.framework", ["155.0.8059.40"])])
        let helium = try bundle("Helium.app", [("Helium Framework.framework", ["156.0.8078.48"])])
        let staged = try bundle("Brave Browser.app", [("Brave Browser Framework.framework", ["156.1.88.10", "157.1.89.2"])])
        let fixed = try bundle("Microsoft Edge.app", [("Microsoft Edge Framework.framework", ["157.0.8103.15"])])
        let older = try bundle("Chromium.app", [("Chromium Framework.framework", ["154.0.7999.1"])])
        let electron = try bundle("Slack.app", [("Electron Framework.framework", ["A", "Current"]), ("Squirrel.framework", ["155.0.0.0"])])
        let safari = try bundle("Safari.app", [])
        XCTAssertEqual(DictationChromium.majorVersions(bundle: chrome), [155])
        XCTAssertEqual(DictationChromium.majorVersions(bundle: staged).sorted(), [156, 157])
        for affected in [chrome, helium, staged] {
            XCTAssertTrue(DictationChromium.hasClipboardRace(bundle: affected), affected.path)
        }
        for unaffected in [fixed, older, electron, safari, root.appendingPathComponent("Missing.app")] {
            XCTAssertFalse(DictationChromium.hasClipboardRace(bundle: unaffected), unaffected.path)
        }
    }

    func testChromiumVersionsNeedFourNumericComponents() {
        XCTAssertEqual(DictationChromium.majorVersion("155.0.8059.84"), 155)
        XCTAssertEqual(DictationChromium.majorVersion("156.1.88.10"), 156)
        for version in ["A", "Current", "155", "155.0.8059", "155.0.8059.84.1", "155.0.x.1", "155..8059.1"] {
            XCTAssertNil(DictationChromium.majorVersion(version), version)
        }
    }

    func testRoutesFollowThePressTimeAppAndTheGuards() {
        let notes = DictationPasteApp(pid: 10, bundleIdentifier: "com.apple.Notes")
        let safari = DictationPasteApp(pid: 11, bundleIdentifier: "com.apple.Safari")
        let me = DictationPasteApp(pid: 12, bundleIdentifier: "org.telegram.agent-harness", isTeleharness: true)
        func route(_ mode: DictationPasteMode = .continue, press: DictationPasteApp? = notes, front: DictationPasteApp? = notes, secureAtPress: Bool = false, secureNow: Bool = false, trusted: Bool = true, desktop: Bool = false) -> DictationPasteRoute {
            DictationPasteRules.route(mode: mode, press: press, front: front, secureAtPress: secureAtPress, secureNow: secureNow, trusted: trusted, agentDesktopKey: desktop)
        }
        XCTAssertEqual(route(), .paste)
        XCTAssertEqual(route(front: safari), .paste)
        XCTAssertEqual(route(front: me), .reactivate(notes))
        XCTAssertEqual(route(press: me, front: me), .paste)
        XCTAssertEqual(route(press: me, front: me, desktop: true), .copy(DictationPasteRules.agentDesktopMessage))
        XCTAssertEqual(route(front: me, desktop: true), .reactivate(notes))
        XCTAssertEqual(route(trusted: false), .copy(DictationPasteRules.copiedMessage))
        XCTAssertEqual(route(.copyOnly), .copy(DictationPasteRules.copiedMessage))
        XCTAssertEqual(route(secureAtPress: true), .secureField)
        XCTAssertEqual(route(secureNow: true, trusted: false), .secureField)
        XCTAssertTrue(DictationPasteRules.resetsContinuation(press: notes, front: safari))
        XCTAssertFalse(DictationPasteRules.resetsContinuation(press: notes, front: notes))
        XCTAssertEqual(DictationPasteOutcome.secureField.message, "Password field — not pasted")
    }

    func testContinuationJoinsOnlyWhileNothingElseHappened() {
        let continuation = DictationContinuation(revision: 7, inserted: "Because if I don't do that,")
        XCTAssertEqual(DictationContinuation.previous(continuation, mode: .continue, revision: 7), "Because if I don't do that,")
        XCTAssertNil(DictationContinuation.previous(continuation, mode: .continue, revision: 8))
        XCTAssertNil(DictationContinuation.previous(continuation, mode: .standalone, revision: 7))
        XCTAssertNil(DictationContinuation.previous(nil, mode: .continue, revision: 7))
        XCTAssertEqual(DictationPasteRules.text("And if you see it.", continuing: "Because if I don't do that,"), " and if you see it.")
        XCTAssertEqual(DictationPasteRules.text("And if you see it.", continuing: nil), "And if you see it.")
    }
}

final class DictationKeystrokesTests: XCTestCase {
    func testPostedKeystrokesCarryTheMarker() {
        let breaker = DictationEventTap.chordBreakerEvents(flags: ShortcutFlags.option)
        for event in (DictationKeystrokes.pasteEvents(vKeyCode: 9) ?? []) + (DictationKeystrokes.typingEvents("hi\nthere") ?? []) + breaker {
            XCTAssertEqual(event.getIntegerValueField(.eventSourceUserData), DictationEventTap.marker)
        }
        XCTAssertEqual(DictationEventTap.marker, 0x0056_4f49_4345)
    }

    func testCommandVPressesAndReleasesCommandAroundV() {
        XCTAssertEqual(DictationKeystrokes.pasteSpecs(vKeyCode: 9), [
            DictationKeySpec(code: 0x37, down: true, flags: ShortcutFlags.command),
            DictationKeySpec(code: 9, down: true, flags: ShortcutFlags.command),
            DictationKeySpec(code: 9, down: false, flags: ShortcutFlags.command),
            DictationKeySpec(code: 0x37, down: false, flags: 0)
        ])
        let events = DictationKeystrokes.pasteEvents(vKeyCode: 47) ?? []
        XCTAssertEqual(events.map { $0.getIntegerValueField(.keyboardEventKeycode) }, [0x37, 47, 47, 0x37])
        XCTAssertEqual(events.map { $0.flags.contains(.maskCommand) }, [true, true, true, false])
    }

    func testShortcutModifierEventsTrackPhysicalFlagTransitions() {
        XCTAssertEqual(DictationKeystrokes.shortcutSpecs(keyCode: 19, modifiers: [(ShortcutFlags.control, 59)]), [
            DictationKeySpec(code: 59, down: true, flags: ShortcutFlags.control),
            DictationKeySpec(code: 19, down: true, flags: ShortcutFlags.control),
            DictationKeySpec(code: 19, down: false, flags: ShortcutFlags.control),
            DictationKeySpec(code: 59, down: false, flags: 0)
        ])
    }

    func testTypingSplitsTextIntoTwentyUnitEventsWithoutSplittingSurrogatePairs() {
        func text(_ value: String) -> DictationStroke {
            .text(Array(value.utf16))
        }
        XCTAssertEqual(DictationKeystrokes.strokes(""), [])
        XCTAssertEqual(DictationKeystrokes.strokes("hello"), [text("hello")])
        XCTAssertEqual(DictationKeystrokes.strokes("abcdefghijklmnopqrstuvwxyz"), [text("abcdefghijklmnopqrst"), text("uvwxyz")])
        XCTAssertEqual(DictationKeystrokes.strokes("abcdefghijklmnopqrs😀z"), [text("abcdefghijklmnopqrs"), text("😀z")])
        XCTAssertEqual(DictationKeystrokes.strokes("😀😀😀😀😀😀😀😀😀😀😀"), [text("😀😀😀😀😀😀😀😀😀😀"), text("😀")])
        for stroke in DictationKeystrokes.strokes(String(repeating: "é漢😀a", count: 40)) {
            guard case .text(let units) = stroke else {
                return XCTFail("unexpected line break")
            }
            XCTAssertLessThanOrEqual(units.count, DictationKeystrokes.maxUnicodeUnits)
            XCTAssertNotNil(String(utf16CodeUnits: units, count: units.count).unicodeScalars.first)
            XCTAssertFalse(UTF16.isLeadSurrogate(units.last ?? 0))
        }
    }

    func testTypingSendsEachLineBreakAsOneShiftReturn() {
        func text(_ value: String) -> DictationStroke {
            .text(Array(value.utf16))
        }
        XCTAssertEqual(DictationKeystrokes.strokes("one\ntwo\r\nthree\rfour\n\n"), [
            text("one"), .lineBreak, text("two"), .lineBreak, text("three"), .lineBreak, text("four"), .lineBreak, .lineBreak
        ])
        XCTAssertEqual(DictationKeystrokes.lineBreakSpecs, [
            DictationKeySpec(code: 0x38, down: true, flags: ShortcutFlags.shift),
            DictationKeySpec(code: 0x24, down: true, flags: ShortcutFlags.shift),
            DictationKeySpec(code: 0x24, down: false, flags: ShortcutFlags.shift),
            DictationKeySpec(code: 0x38, down: false, flags: 0)
        ])
        let events = DictationKeystrokes.typingEvents("ab\nc") ?? []
        XCTAssertEqual(events.count, 2 + 4 + 2)
        XCTAssertEqual(events.first?.getIntegerValueField(.keyboardEventKeycode), 0)
        XCTAssertEqual((events.first?.flags.rawValue ?? 1) & ShortcutFlags.modifiers, 0)
    }

    func testCommandShortcutsResolveAgainstTheCommandLayer() {
        let dvorakQwertyCommand = DictationKeyLayout(plain: DictationKeyLayout.collect([("v", 47), (".", 9)]), command: DictationKeyLayout.collect([("v", 9), (".", 47)]))
        XCTAssertEqual(dvorakQwertyCommand.keyCode(for: "v", command: true), 9)
        XCTAssertEqual(dvorakQwertyCommand.keyCode(for: "V", command: true), 9)
        XCTAssertEqual(dvorakQwertyCommand.keyCode(for: "v", command: false), 47)
        XCTAssertEqual(dvorakQwertyCommand.commandV, 9)
        let nonLatin = DictationKeyLayout(plain: DictationKeyLayout.collect([("м", 9), ("v", 9)]), command: DictationKeyLayout.collect([("м", 9)]))
        XCTAssertEqual(nonLatin.keyCode(for: "v", command: true), 9)
        XCTAssertNil(nonLatin.keyCode(for: "x", command: true))
        XCTAssertEqual(DictationKeyLayout().commandV, 9)
    }

    func testNonLatinLayoutsGetShortcutLettersWithoutReplacingActiveKeys() {
        var codes = DictationKeyLayout.collect([("ж", 41), ("v", 12)])
        DictationKeyLayout.fillMissingASCIILetters(&codes, from: DictationKeyLayout.collect([("v", 9), ("c", 8), ("c", 88), ("1", 18)]))
        XCTAssertEqual(codes["ж"], 41)
        XCTAssertEqual(codes["v"], 12)
        XCTAssertEqual(codes["c"], 8)
        XCTAssertNil(codes["1"])
        XCTAssertEqual(DictationKeyLayout.collect([("2", 19), ("2", 84)])["2"], 19)
    }

    func testBuildingTheLayoutPrefersTheCommandLayerAndFillsLatinLetters() {
        let russian: [UInt16: String] = [9: "м", 8: "с", 0: "ф"]
        let russianCommand: [UInt16: String] = [9: "м"]
        var asked = 0
        let layout = DictationKeyLayout.build(translate: { code, state in
            state == DictationKeyLayout.commandModifierState ? russianCommand[code] : russian[code]
        }, asciiCapable: {
            asked += 1
            return DictationKeyLayout.collect([("v", 9), ("c", 8), ("a", 0)])
        })
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(layout.commandV, 9)
        XCTAssertEqual(layout.plain["м"], 9)
        XCTAssertEqual(layout.plain["c"], 8)
        XCTAssertEqual(DictationKeyLayout.commandModifierState, 1)
        let dvorak: [UInt16: String] = [47: "v", 9: "."]
        let dvorakCommand: [UInt16: String] = [9: "v", 47: "."]
        let qwertyCommand = DictationKeyLayout.build(translate: { code, state in
            state == DictationKeyLayout.commandModifierState ? dvorakCommand[code] : dvorak[code]
        }, asciiCapable: { nil })
        XCTAssertEqual(qwertyCommand.commandV, 9)
        XCTAssertEqual(qwertyCommand.keyCode(for: "v", command: false), 47)
    }

    func testModifiersHeldCoverCommandControlOptionAndShiftOnly() {
        XCTAssertFalse(DictationKeystrokes.modifiersHeld(0))
        XCTAssertFalse(DictationKeystrokes.modifiersHeld(ShortcutFlags.function | 0x10000))
        for flag in [ShortcutFlags.command, ShortcutFlags.control, ShortcutFlags.option, ShortcutFlags.shift] {
            XCTAssertTrue(DictationKeystrokes.modifiersHeld(flag))
        }
    }
}
