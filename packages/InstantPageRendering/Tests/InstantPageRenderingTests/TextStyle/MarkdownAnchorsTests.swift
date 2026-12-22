import XCTest
@testable import InstantPageRendering

final class MarkdownAnchorsTests: XCTestCase {
    private func anchors(_ headings: [String]) -> [String?] {
        var anchors = MarkdownAnchors()
        return headings.map { anchors.anchor(for: $0) }
    }

    func testKeepsTheLettersOfTheHeading() {
        XCTAssertEqual(anchors(["Настройка", "Ёлка", "Café", "Über uns", "日本語", "हिन्दी"]).map { $0.map { Array($0.unicodeScalars) } },
                       ["настройка", "ёлка", "café", "über-uns", "日本語", "हिन्दी"].map { Array($0.unicodeScalars) })
    }

    func testReplacesEverySpaceAndDropsPunctuation() {
        XCTAssertEqual(anchors(["Build & Run", "my_function()", "Q&A", "What's new?", "v1.2 — beta", "pre-release", "C++"]),
                       ["build--run", "my_function", "qa", "whats-new", "v12--beta", "pre-release", "c"])
        XCTAssertEqual(anchors(["🚀 Getting started", "🚀", "..."]), ["-getting-started", nil, nil])
    }

    func testRepeatedHeadingsStayUnique() {
        XCTAssertEqual(anchors(["Usage", "Usage", "Usage"]), ["usage", "usage-1", "usage-2"])
        XCTAssertEqual(anchors(["Step", "Step 1", "Step", "Step"]), ["step", "step-1", "step-2", "step-3"])
        XCTAssertEqual(anchors(["Step", "Step", "Step 1"]), ["step", "step-1", "step-1-1"])
    }
}
