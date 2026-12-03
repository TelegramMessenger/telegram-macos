import XCTest
@testable import LocalAgent

final class AIAssistantPastedTextTests: LocalAgentTestCase {
    func testOnlyLongPastesBecomeTokens() {
        XCTAssertFalse(AIAssistantPastedText.isLong("one\ntwo\nthree"))
        XCTAssertTrue(AIAssistantPastedText.isLong((1 ... 8).map { "line \($0)" }.joined(separator: "\n")))
        XCTAssertFalse(AIAssistantPastedText.isLong(String(repeating: "a", count: 799)))
        XCTAssertTrue(AIAssistantPastedText.isLong(String(repeating: "a", count: 800)))
        XCTAssertFalse(AIAssistantPastedText.isLong(String(repeating: "\n", count: 20)), "blank lines alone are pasted as is")
    }

    func testTheTokenSaysWhichPasteAndHowBig() {
        let lines = (1 ... 44).map { "line \($0)" }.joined(separator: "\n") + "\n"
        XCTAssertEqual(AIAssistantPastedText.lineCount(lines), 44)
        let token = AIAssistantPastedText.token(id: 3, text: lines)
        XCTAssertEqual(token, unbreakable("[Pasted #3 · 44 lines]"))
        XCTAssertEqual(AIAssistantPastedText.tokenId(token), 3)
        XCTAssertEqual(AIAssistantPastedText.tokenTitle(token), "Pasted · 44 lines")
        XCTAssertEqual(AIAssistantPastedText.accessibilityLabel(lines), "Pasted text, 44 lines")
        XCTAssertEqual(AIAssistantPastedText.token(id: 1, text: String(repeating: "a", count: 850)), unbreakable("[Pasted #1 · ~850 chars]"))
        XCTAssertEqual(AIAssistantPastedText.token(id: 1, text: String(repeating: "a", count: 1234)), unbreakable("[Pasted #1 · ~1.2K chars]"))
        XCTAssertEqual(AIAssistantPastedText.token(id: 12, text: String(repeating: "a", count: 23456)), unbreakable("[Pasted #12 · ~23K chars]"))
        XCTAssertNil(AIAssistantPastedText.tokenId(token + " and more"), "only a whole token parses")
        XCTAssertNil(AIAssistantPastedText.tokenId(unbreakable("[Pasted 44 lines]")))
        XCTAssertNil(AIAssistantPastedText.tokenId("[Pasted #3 · 44 lines]"), "a token typed with plain spaces is just text")
        XCTAssertFalse(token.contains(" "), "a token never wraps onto two lines")
    }

    func testTokensExpandToTheirTextOnSendWithTheTextAroundThem() {
        let first = "alpha\nbeta"
        let second = "gamma"
        let message = "see " + AIAssistantPastedText.token(id: 1, text: first) + " and\n" + AIAssistantPastedText.token(id: 2, text: second) + "!"
        XCTAssertEqual(AIAssistantPastedText.expand(message, pastes: [1: first, 2: second]), "see alpha\nbeta and\ngamma!")
        XCTAssertEqual(AIAssistantPastedText.expand(message, pastes: [2: second]), "see " + unbreakable("[Pasted #1 · 2 lines]") + " and\ngamma!", "a token nobody pasted here stays as typed")
        XCTAssertEqual(AIAssistantPastedText.expand("no tokens", pastes: [1: first]), "no tokens")
        XCTAssertEqual(AIAssistantPastedText.expand("typed [Pasted #1 · 2 lines]", pastes: [1: first]), "typed [Pasted #1 · 2 lines]", "typing a token's words doesn't pull in the paste")
    }

    func testSplitChunksJoinBeforeTokensExpand() {
        let pasted = (1 ... 10).map { "row \($0)" }.joined(separator: "\n")
        let token = AIAssistantPastedText.token(id: 1, text: pasted)
        let whole = "head " + token + " tail"
        let cut = whole.index(whole.startIndex, offsetBy: 9)
        let joined = String(whole[..<cut]) + String(whole[cut...])
        XCTAssertEqual(AIAssistantPastedText.expand(joined, pastes: [1: pasted]), "head " + pasted + " tail")
    }

    private func unbreakable(_ text: String) -> String {
        return text.replacingOccurrences(of: " ", with: AIAssistantPastedText.space)
    }
}
