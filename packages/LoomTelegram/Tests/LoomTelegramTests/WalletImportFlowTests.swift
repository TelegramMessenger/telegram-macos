import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

/*
 Legacy behaviour of WalletImportPage / WalletImportController (master WalletImportController.swift), each covered below
 (the walletImport actions are stubbed here; WalletUITests asserts the free helpers they use: paste parsing, distribution, phrase validation and readiness):
 1. Header per mode: word-list sticker for import / secret phrase, word-check sticker for backup / verify; the Why link shows the backup-disabled alert. testImportModesButtonAndStickers
 2. Primary button title per mode (Import, Continue, Enable Backup) and enabled only while the phrase can be submitted. testImportModesButtonAndStickers, testVerificationModeMismatchesShakeFocusAndCompletion
 3. 12/24 segmented word count outside verification, focusing the first empty field. testWordCountToggleEditingAndSuggestions
 4. Each edit goes to the session (lowercase, separators advance, a typed digit picks a suggestion, multi-word text is distributed). testWordCountToggleEditingAndSuggestions
 5. Paste pill on word 1 while the clipboard has text and every field is empty; it pastes the clipboard phrase. testImportModesButtonAndStickers
 6. Suggestions bar for the focused field: a glass capsule next to the row (x 46 clamped to the sides, below the row or above it when the viewport has no room) with up to 3 chips that fill the field, or the Invalid word badge; hidden while the row is out of the viewport and on scroll. testSuggestionsPanelFollowsTheFocusedRow, testSuggestionsPanelFlipsAboveClampsAndHides, testSuggestionChipsAndInvalidBadge
 7. Return on a field: applies the first suggestion, shakes an empty or invalid word, moves on, submits after the last (returnKeyInvocation). testWordCountToggleEditingAndSuggestions, testFieldKeys
 8. Tab on a field: applies the first suggestion, or marks an invalid word and shakes it, else moves focus (tabKeyInvocation). testFieldKeys
 9. Backspace in an empty field after the first focuses the previous field, else edits (deleteKeyInvocation). testFieldKeys
 10. Cmd+V of a multi-word phrase into any field distributes it from that field; a single word pastes as usual (walletRecoveryPasteFilter). testPasteIntoField
 11. Failed checks shake the whole word card (number, field and border together) of every shaken field. testVerificationModeMismatchesShakeFocusAndCompletion
 12. Verification mismatch: red border on wrong words, focus the first one with its text selected (focusWordSelected), shake them; success completes. testVerificationModeMismatchesShakeFocusAndCompletion
 13. Completion closes the modal with the imported result for secret phrase and backup modes. testVerificationModeMismatchesShakeFocusAndCompletion
 14. Appearing and app activation refresh clipboard availability; closing ends the authorization flow and closes. testAppearRefreshesPasteboardAndCloseCancels
 15. After the last word is filled (suggestion, separator or Return) the field resigns focus (resignFocus). testVerificationModeMismatchesShakeFocusAndCompletion
*/
final class WalletImportFlowTests: XCTestCase {
    private final class Stubs {
        var calls: [String] = []
        var update: ((Value) -> Void)?
        var clipboardIsPhrase = false
    }

    private func word(_ index: Int, number: Int? = nil, filled: Bool = false, mismatched: Bool = false, invalid: Bool = false) -> Value {
        .record([
            "index": .int(index),
            "number": .int(number ?? (index + 1)),
            "empty": .bool(!filled),
            "mismatched": .bool(mismatched),
            "invalid": .bool(invalid),
        ])
    }

    private func state(mode: String = "importWallet", words: [Value]? = nil, displayNumbers: [Int]? = nil, showsPaste: Bool = false, canSubmit: Bool = false, suggestions: Value = .null) -> Value {
        let wordList = words ?? (0 ..< 12).map { word($0) }
        let numbers = displayNumbers ?? Array(1 ... wordList.count)
        return .record([
            "ready": .bool(true),
            "mode": .string(mode),
            "wordCount": .int(wordList.count),
            "displayNumbers": .list(numbers.map { .int($0) }),
            "words": .list(wordList),
            "showsPaste": .bool(showsPaste),
            "canSubmit": .bool(canSubmit),
            "suggestions": suggestions,
        ])
    }

    private func runtime(_ stubs: Stubs, initial: Value? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("WalletUI/Sources/WalletUI/Loom/wallet.import.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let first = initial ?? state()
        libraries.implementSource("walletImport.state") { _, _, update in
            update(first)
            stubs.update = update
            return {}
        }
        for name in ["setWordCount", "editWord", "applySuggestion", "paste", "pasteIntoWord", "submitWord", "markInvalid", "submit", "showSecretPhraseReason", "refreshPasteboard", "dismissSuggestions", "cancel"] {
            libraries.implementAction("walletImport." + name) { args, _ in
                stubs.calls.append(([name] + args.map { $0 == .null ? "nil" : $0.text }).joined(separator: " "))
            }
        }
        libraries.implement("walletImport.clipboardIsPhrase") { _ in
            .bool(stubs.clipboardIsPhrase)
        }
        libraries.implementAction("ui.focus") { args, _ in
            stubs.calls.append("focus " + args[0].text + (args.count > 1 && args[1].isTruthy ? " selectAll" : ""))
        }
        libraries.implementAction("ui.unfocus") { _, _ in stubs.calls.append("unfocus") }
        libraries.implementAction("ui.shakeWhole") { args, _ in stubs.calls.append("shakeWhole " + args[0].text) }
        libraries.implementAction("ui.pass") { _, _ in stubs.calls.append("pass") }
        libraries.implementAction("ui.done") { args, _ in
            stubs.calls.append(args.isEmpty ? "done" : "done " + args[0].text)
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "Wallet.ImportController.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["width"], .int(360))
        XCTAssertEqual(document.meta["modalBackground"], .string("card"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["sensitive"], .bool(true))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if found == nil && $0.style.id == id { found = $0 } }
        return found
    }

    private func elements(_ runtime: LoomRuntime, kind: NodeKind) -> [Element] {
        _ = runtime.flush()
        var found: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == kind { found.append($0) } }
        return found
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onTap, id), on: el)
        _ = runtime.flush()
    }

    func testImportModesButtonAndStickers() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: state(mode: "importWallet", showsPaste: true, canSubmit: false))
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Wallet.ImportController.Import"), "enabled": .bool(false)]))
        XCTAssertEqual(elements(runtime, kind: .media).map { $0.style.image }, ["lottie:wallet_word_list"])
        XCTAssertNotNil(element(runtime, "word_count_row"))
        XCTAssertNotNil(element(runtime, "paste"))
        XCTAssertNotNil(element(runtime, "word_0"))
        XCTAssertNotNil(element(runtime, "word_11"))

        try tap(runtime, "paste")
        XCTAssertEqual(stubs.calls, ["paste"])

        stubs.update?(state(mode: "enterRecoveryPhrase", canSubmit: true))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Wallet.ImportController.Continue"), "enabled": .bool(true)]))
        XCTAssertEqual(elements(runtime, kind: .media).map { $0.style.image }, ["lottie:wallet_word_list"])
        let why = try XCTUnwrap(element(runtime, "why_link"))
        runtime.perform(action: try XCTUnwrap(why.style.onLink), on: why, arguments: [.string("wallet://secret-phrase-why")])
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls.last, "showSecretPhraseReason")

        stubs.update?(state(mode: "enableBackup", canSubmit: false))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Wallet.ImportController.EnableBackup"), "enabled": .bool(false)]))
        XCTAssertEqual(elements(runtime, kind: .media).map { $0.style.image }, ["lottie:wallet_word_check"])
    }

    func testWordCountToggleEditingAndSuggestions() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        XCTAssertTrue(runtime.handle("select", [.string("word_count"), .int(1)]))
        XCTAssertEqual(stubs.calls, ["setWordCount 24"])
        XCTAssertTrue(runtime.handle("select", [.string("word_count"), .int(0)]))
        XCTAssertEqual(stubs.calls.last, "setWordCount 12")

        XCTAssertTrue(runtime.handle("wordInput", [.int(0)]))
        XCTAssertEqual(stubs.calls.last, "editWord 0")
        XCTAssertTrue(runtime.handle("wordSubmit", [.int(0)]))
        XCTAssertEqual(stubs.calls.last, "submitWord 0")

        stubs.update?(state(suggestions: suggestions(chips: 2)))
        _ = runtime.flush()
        let secondWord = try XCTUnwrap(element(runtime, "row_1"))
        XCTAssertTrue(runtime.handle("pickSuggestion", [.int(0), .int(2)]))
        XCTAssertEqual(stubs.calls.last, "applySuggestion 0 2")

        stubs.update?(state(suggestions: suggestions(invalid: true, chips: 0)))
        _ = runtime.flush()
        XCTAssertTrue(element(runtime, "row_1") === secondWord)
    }

    private func suggestions(index: Int = 0, invalid: Bool = false, chips: Int = 2) -> Value {
        .record(["index": .int(index), "invalid": .bool(invalid), "chips": .int(chips)])
    }

    private func place(_ runtime: LoomRuntime, rootY: Double, rowHeight: Double = 40, width: Double = 360, height: Double = 356, scrollY: Double = 0, panelWidth: Double = 200) {
        XCTAssertTrue(runtime.handle("insetsChanged", [.double(56), .double(0)]))
        runtime.set("rootBox", .record(["width": .double(width), "height": .double(height)]))
        runtime.set("scrollY", .double(scrollY))
        runtime.set("activeRow", .record(["rootY": .double(rootY), "height": .double(rowHeight)]))
        runtime.set("panelBox", .record(["width": .double(panelWidth)]))
        _ = runtime.flush()
    }

    func testSuggestionsPanelFollowsTheFocusedRow() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        XCTAssertNil(element(runtime, "suggestions"))
        stubs.update?(state(suggestions: suggestions(index: 2)))
        place(runtime, rootY: 120)
        let panel = try XCTUnwrap(element(runtime, "suggestions"))
        XCTAssertEqual(panel.style.offsetX, 46)
        XCTAssertEqual(panel.style.offsetY, 164)
        stubs.update?(state(suggestions: .null))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "suggestions"))
    }

    func testSuggestionsPanelFlipsAboveClampsAndHides() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: state(suggestions: suggestions()))
        place(runtime, rootY: 294)
        XCTAssertEqual(try XCTUnwrap(element(runtime, "suggestions")).style.offsetY, 252)

        place(runtime, rootY: 120, width: 225)
        XCTAssertEqual(try XCTUnwrap(element(runtime, "suggestions")).style.offsetX, 17)

        place(runtime, rootY: 70, scrollY: 0)
        XCTAssertEqual(try XCTUnwrap(element(runtime, "suggestions")).style.offsetY, 114)

        place(runtime, rootY: 330, height: 356)
        XCTAssertEqual(try XCTUnwrap(element(runtime, "suggestions")).style.offsetY, 288)

        place(runtime, rootY: 120, scrollY: 400)
        XCTAssertNil(element(runtime, "suggestions"))
        place(runtime, rootY: 500, scrollY: 0)
        XCTAssertNil(element(runtime, "suggestions"))
    }

    func testScrollingDismissesSuggestions() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: state(suggestions: suggestions()))
        let scroll = try XCTUnwrap(elements(runtime, kind: .scroll).first)
        runtime.perform(action: try XCTUnwrap(scroll.style.onChange), on: scroll, arguments: [.double(24)])
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls.last, "dismissSuggestions")

        stubs.calls.removeAll()
        stubs.update?(state())
        _ = runtime.flush()
        runtime.perform(action: try XCTUnwrap(scroll.style.onChange), on: scroll, arguments: [.double(48)])
        _ = runtime.flush()
        XCTAssertTrue(stubs.calls.isEmpty)
    }

    func testSuggestionChipsAndInvalidBadge() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: state(suggestions: suggestions(index: 1, chips: 3)))
        place(runtime, rootY: 120)
        XCTAssertNotNil(element(runtime, "suggestion_0"))
        XCTAssertNotNil(element(runtime, "suggestion_2"))
        XCTAssertNil(element(runtime, "suggestion_3"))
        XCTAssertNil(element(runtime, "suggestion_invalid"))
        XCTAssertEqual(["walletImport.suggestion.0", "walletImport.suggestion.1", "walletImport.suggestion.2"], (0 ..< 3).compactMap { element(runtime, "suggestion_\($0)")?.children.first?.style.secretText })
        XCTAssertTrue(["suggestion_0", "suggestion_1", "suggestion_2"].allSatisfy { element(runtime, $0)?.children.first?.style.text == "" })
        try tap(runtime, "suggestion_1")
        XCTAssertEqual(stubs.calls.last, "applySuggestion 1 2")

        stubs.update?(state(suggestions: suggestions(index: 1, invalid: true, chips: 0)))
        place(runtime, rootY: 120)
        let badge = try XCTUnwrap(element(runtime, "suggestion_invalid"))
        XCTAssertNil(badge.style.onTap)
        XCTAssertNil(element(runtime, "suggestion_0"))
    }

    func testVerificationModeMismatchesShakeFocusAndCompletion() throws {
        let stubs = Stubs()
        let verifyWords = [
            word(0, number: 3, filled: true, mismatched: false),
            word(1, number: 9, filled: true, mismatched: true),
            word(2, number: 12, filled: true, mismatched: true),
        ]
        let runtime = try runtime(stubs, initial: state(mode: "verify", words: verifyWords, displayNumbers: [3, 9, 12], canSubmit: true))
        XCTAssertNil(element(runtime, "word_count_row"))
        XCTAssertEqual(elements(runtime, kind: .media).map { $0.style.image }, ["lottie:wallet_word_check"])
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Wallet.ImportController.Continue"), "enabled": .bool(true)]))
        XCTAssertEqual(element(runtime, "row_0")?.style.borderWidth, 0)
        XCTAssertEqual(element(runtime, "row_1")?.style.borderWidth, 1)

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(stubs.calls, ["submit"])

        XCTAssertTrue(runtime.handle("focusWord", [.int(2)]))
        XCTAssertTrue(runtime.handle("focusWordSelected", [.int(1)]))
        XCTAssertTrue(runtime.handle("shakeWords", [.list([.int(1), .int(2)])]))
        XCTAssertEqual(stubs.calls, ["submit", "focus word_2", "focus word_1 selectAll", "shakeWhole row_1", "shakeWhole row_2"])
        XCTAssertTrue(runtime.handle("blur"))
        XCTAssertEqual(stubs.calls.last, "unfocus")
        stubs.calls.removeLast()

        XCTAssertTrue(runtime.handle("completed", [.bool(false)]))
        XCTAssertEqual(stubs.calls.count, 5)
        XCTAssertTrue(runtime.handle("completed", [.bool(true)]))
        XCTAssertEqual(stubs.calls.last, "done imported")
    }

    func testFieldKeys() throws {
        let stubs = Stubs()
        let words = [word(0, filled: true), word(1), word(2, filled: true, invalid: true)] + (3 ..< 12).map { word($0, filled: true) }
        let runtime = try runtime(stubs, initial: state(words: words, suggestions: suggestions(chips: 1)))

        XCTAssertTrue(runtime.handle("fieldKey", [.string("delete"), .string("word_1"), .bool(false)]))
        XCTAssertEqual(stubs.calls, ["focus word_0"])
        XCTAssertTrue(runtime.handle("fieldKey", [.string("delete"), .string("word_0"), .bool(false)]))
        XCTAssertTrue(runtime.handle("fieldKey", [.string("delete"), .string("word_2"), .bool(false)]))
        XCTAssertEqual(Array(stubs.calls.suffix(2)), ["pass", "pass"])

        XCTAssertTrue(runtime.handle("fieldKey", [.string("tab"), .string("word_0"), .bool(false)]))
        XCTAssertEqual(stubs.calls.last, "applySuggestion 0 1")
        XCTAssertTrue(runtime.handle("fieldKey", [.string("tab"), .string("word_2"), .bool(false)]))
        XCTAssertEqual(stubs.calls.last, "markInvalid 2")
        XCTAssertTrue(runtime.handle("fieldKey", [.string("tab"), .string("word_3"), .bool(false)]))
        XCTAssertEqual(stubs.calls.last, "pass")
        XCTAssertTrue(runtime.handle("fieldKey", [.string("tab"), .string("word_1"), .bool(false)]))
        XCTAssertEqual(stubs.calls.last, "pass")

        let before = stubs.calls.count
        XCTAssertTrue(runtime.handle("fieldKey", [.string("return"), .string("word_0"), .bool(true)]))
        XCTAssertTrue(runtime.handle("fieldKey", [.string("left"), .string("word_0"), .bool(false)]))
        XCTAssertTrue(runtime.handle("fieldKey", [.string("delete"), .string("paste"), .bool(false)]))
        XCTAssertEqual(Array(stubs.calls.suffix(from: before)), ["pass", "pass", "pass"])
    }

    func testPasteIntoField() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        stubs.clipboardIsPhrase = true
        XCTAssertTrue(runtime.handle("paste", [.string("word_4"), .string("")]))
        XCTAssertEqual(stubs.calls, ["pasteIntoWord 4"])
        stubs.clipboardIsPhrase = false
        XCTAssertTrue(runtime.handle("paste", [.string("word_4"), .string("")]))
        stubs.clipboardIsPhrase = true
        XCTAssertTrue(runtime.handle("paste", [.string("other"), .string("")]))
        XCTAssertEqual(stubs.calls, ["pasteIntoWord 4", "pass", "pass"])
    }

    func testWordFieldsAreSecretAndNoWordIsInState() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, initial: state(suggestions: suggestions(chips: 3)))
        let fields = elements(runtime, kind: .textField)
        XCTAssertEqual(fields.map { $0.style.secretField }, (0 ..< 12).map { "walletImport.word.\($0)" })
        XCTAssertTrue(fields.allSatisfy { $0.style.binding == nil && $0.style.text.isEmpty })
        guard case let .record(data)? = runtime.value(of: "data"), case let .list(words)? = data["words"], case let .record(first)? = words.first else {
            return XCTFail("data.words")
        }
        XCTAssertEqual(Set(first.dictionary.keys), ["index", "number", "empty", "mismatched", "invalid"])
        guard case let .record(shown)? = data["suggestions"] else { return XCTFail("data.suggestions") }
        XCTAssertEqual(Set(shown.dictionary.keys), ["index", "invalid", "chips"])
    }

    func testAppearRefreshesPasteboardAndCloseCancels() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertTrue(runtime.handle("reappear"))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(stubs.calls, ["refreshPasteboard", "refreshPasteboard", "cancel", "done"])
    }
}
