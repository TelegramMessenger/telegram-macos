import WalletRules
import XCTest

final class WalletRecoveryPhraseTests: XCTestCase {
    private func importState(_ count: Int = 12) -> WalletImportState {
        .init(words: Array(repeating: "", count: count))
    }

    func testRecoveryPasteSelectsTwelveOrTwentyFourFields() {
        for count in [12, 24] {
            var state = importState()
            state.suggestions = .init(index: 0, words: ["old"])
            let words = (0..<count).map { "word\($0)" }
            let result = walletDistributeRecoveryWords(&state, index: 4, words: words, verification: false)
            XCTAssertEqual(result, .inserted(0..<count))
            XCTAssertEqual(state.words, words)
            XCTAssertNil(state.suggestions)
        }
    }

    func testInvalidRecoveryPasteLeavesWordsAndClearsSuggestions() {
        var state = importState()
        state.suggestions = .init(index: 0, words: ["old"])
        XCTAssertEqual(walletDistributeRecoveryWords(&state, index: 0, words: ["one", "two"], verification: false), .invalidCount)
        XCTAssertEqual(state.words.count, 12)
        XCTAssertTrue(state.words.allSatisfy(\.isEmpty))
        XCTAssertNil(state.suggestions)
    }

    func testVerificationPasteTruncatesAndClearsMismatches() {
        var state = WalletImportState(words: ["", "", ""])
        state.mismatchedIndices = [1, 2]
        XCTAssertEqual(walletDistributeRecoveryWords(&state, index: 1, words: ["a", "b", "c"], verification: true), .inserted(1..<3))
        XCTAssertEqual(state.words, ["", "a", "b"])
        XCTAssertTrue(state.mismatchedIndices.isEmpty)
        XCTAssertEqual(walletDistributeRecoveryWords(&state, index: 0, words: ["first"], verification: true), .inserted(0..<1))
    }

    func testPhraseValidationDistinguishesVerificationFromImport() {
        var state = importState()
        XCTAssertFalse(walletIsPhraseValid(state, verification: true, isMnemonicWord: { _ in true }))
        state.words = [" alpha ", "beta"]
        XCTAssertTrue(walletIsPhraseValid(state, verification: true, isMnemonicWord: { _ in false }))
        XCTAssertFalse(walletIsPhraseValid(state, verification: false, isMnemonicWord: { $0 == "beta" }))
        state.words = ["alpha", "beta"]
        XCTAssertTrue(walletIsPhraseValid(state, verification: false, isMnemonicWord: { _ in true }))
        state.isImporting = true
        XCTAssertFalse(walletIsPhraseValid(state, verification: false, isMnemonicWord: { _ in true }))
    }

    func testEmptyVerificationPasteDoesNotClearSuggestions() {
        var state = importState()
        state.suggestions = .init(index: 0, words: ["alpha"])
        XCTAssertEqual(walletDistributeRecoveryWords(&state, index: 0, words: [], verification: true), .unchanged)
        XCTAssertEqual(state.suggestions?.words, ["alpha"])
    }

    func testImportWaitsForASettledAndIdleWallet() {
        let state = WalletImportState(words: ["alpha", "beta"])
        func canSubmit(settled: Bool, busy: Bool, known: Bool = true) -> Bool {
            walletCanSubmitImport(state, isSettled: settled, isBusy: busy, isMnemonicWord: { _ in known })
        }
        XCTAssertTrue(canSubmit(settled: true, busy: false))
        XCTAssertFalse(canSubmit(settled: false, busy: false))
        XCTAssertFalse(canSubmit(settled: true, busy: true))
        XCTAssertFalse(canSubmit(settled: true, busy: false, known: false))
    }

    func testResizingKeepsTheWordsThatStillFit() {
        var state = WalletImportState(words: (0..<24).map { "word\($0)" })
        state.mismatchedIndices = [3, 11, 12, 23]
        state.suggestions = .init(index: 0, words: ["old"])
        state.resize(to: 12)
        XCTAssertEqual(state.words, (0..<12).map { "word\($0)" })
        XCTAssertEqual(state.mismatchedIndices, [3, 11])
        XCTAssertNil(state.suggestions)
        state.resize(to: 24)
        XCTAssertEqual(state.words, (0..<12).map { "word\($0)" } + Array(repeating: "", count: 12))
    }

    func testFillingAWordClearsItsMismatchOnly() {
        var state = importState(3)
        state.mismatchedIndices = [0, 1]
        state.fill("alpha", at: 1)
        XCTAssertEqual(state.words, ["", "alpha", ""])
        XCTAssertEqual(state.mismatchedIndices, [0])
        let before = state
        state.fill("beta", at: 3)
        XCTAssertEqual(state, before)
    }

    func testSuggestionsStopAtACompleteWordAndReportUnknownOnes() {
        let list = ["able", "about", "above", "zoo"]
        func suggest(_ word: String) -> WalletWordSuggestions? {
            walletWordSuggestions(for: word, at: 2, matches: { prefix in list.filter { $0.hasPrefix(prefix) } }, isMnemonicWord: list.contains)
        }
        XCTAssertNil(suggest(" "))
        XCTAssertNil(suggest("ZOO "))
        XCTAssertEqual(suggest("Abo"), .init(index: 2, words: ["about", "above"]))
        XCTAssertEqual(suggest("zo"), .init(index: 2, words: ["zoo"]))
        XCTAssertEqual(suggest("xyz"), .init(index: 2, words: []))
    }
}
