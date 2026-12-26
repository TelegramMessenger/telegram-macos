import Foundation
@testable import DocumentTextCore
import XCTest

final class DocumentMarkdownPreparationTests: XCTestCase {
    func testFencedCodePreservesLiteralFormulas() throws {
        let tilde = String(repeating: "~", count: 3)
        let backtick = String(repeating: "`", count: 3)
        let literal = #"\(x\)"#
        let formula = #"\(y\)"#

        let cases: [(String, [String], String)] = [
            (tilde + "~", [tilde], tilde + "~"),
            (tilde, [], tilde + "~~"),
            (tilde, [backtick], tilde),
            (backtick, [tilde], backtick),
            (tilde, [tilde + "suffix"], tilde),
            (tilde, ["    " + tilde], tilde),
            (tilde, ["\t" + tilde], tilde),
            (tilde, [], "   " + tilde),
            (tilde, [], tilde + " \t"),
            (tilde + "\u{301}", [], tilde),
            (tilde, [tilde + "\u{A0}"], tilde),
            (backtick + "swift", [], backtick),
        ]

        for (opening, interior, closing) in cases {
            let code = [opening] + interior + [literal, closing]
            let source = (code + [formula]).joined(separator: "\n")
            let prepared = try XCTUnwrap(
                markdownPreparedSource(data: Data(source.utf8)),
                source.debugDescription
            )

            XCTAssertEqual(
                prepared.formulasByPlaceholder.values.map(\.latex),
                ["y"],
                source.debugDescription
            )

            let placeholder = try XCTUnwrap(
                prepared.formulasByPlaceholder.keys.first
            )

            XCTAssertEqual(
                prepared.text,
                (code + [placeholder]).joined(separator: "\n"),
                source.debugDescription
            )
        }
    }

    func testInvalidFenceOpeningsDoNotHideFormulas() throws {
        let tilde = String(repeating: "~", count: 3)
        let backtick = String(repeating: "`", count: 3)

        for opening in ["    " + tilde, "\t" + tilde,
                        backtick + "bad`info"] {
            let source = opening + "\n\n" + #"\(y\)"#
            let prepared = try XCTUnwrap(
                markdownPreparedSource(data: Data(source.utf8))
            )
            XCTAssertEqual(
                prepared.formulasByPlaceholder.values.map(\.latex),
                ["y"],
                source.debugDescription
            )
        }
    }

    func testUnclosedFencePreservesLiteralFormula() throws {
        let source = String(repeating: "~", count: 3) + "\n" + #"\(x\)"#
        let prepared = try XCTUnwrap(
            markdownPreparedSource(data: Data(source.utf8))
        )
        XCTAssertEqual(prepared.text, source)
        XCTAssertTrue(prepared.formulasByPlaceholder.isEmpty)
    }

    func testIndentStopsAtFirstQuoteAndCombiningMarksBelongToTheirCharacter() {
        let tabs = String(repeating: "\t", count: 24)
        let quotes = String(repeating: "> ", count: 64)
        func accepted(_ prefix: String) -> Bool {
            markdownPreparedSource(data: Data((prefix + "text").utf8)) != nil
        }

        XCTAssertTrue(accepted(tabs + quotes))
        XCTAssertFalse(accepted(tabs + " " + quotes))
        XCTAssertFalse(accepted(tabs + quotes + ">"))
        XCTAssertTrue(accepted(tabs + quotes + ">\u{301}"))
        XCTAssertTrue(accepted(tabs + " \u{301}"))
    }

    func testFencePreflightLimits() {
        let fence = String(repeating: "~", count: 4)
        let shorter = String(repeating: "~", count: 3)
        let deepIndent = String(repeating: " ", count: 97) + "hello"
        let deepQuote = String(repeating: "> ", count: 65) + "hello"
        let longLine = String(repeating: "a", count: 32769)

        func prepare(_ lines: [String]) -> MarkdownPreparedSource? {
            markdownPreparedSource(
                data: Data(lines.joined(separator: "\n").utf8)
            )
        }

        for line in [deepIndent, deepQuote] {
            XCTAssertNotNil(prepare([fence, shorter, line, fence]))
            XCTAssertNil(prepare([fence, fence, line]))
            XCTAssertNil(prepare(["    " + fence, line]))
            XCTAssertNil(prepare([line]))
        }

        XCTAssertNil(prepare([fence, longLine, fence]))
    }
}

extension DocumentMarkdownPreparationTests {
    func testFencesInsideContainers() throws {
        let fence = "~~~"
        let literal = #"\(x\)"#
        let formula = #"\(y\)"#

        let cases: [[String]] = [
            ["- item", "", "    " + fence,
             "    " + literal, "    " + fence, "", formula],
            ["1. item", "", "    " + fence,
             "    " + literal, "    " + fence, "", formula],
            ["> " + fence, "> " + literal,
             "> " + fence, "", formula],
            ["> " + fence, "> " + literal, "", formula],
            ["- item", "", "  " + fence,
             "  " + literal, "", formula],
            ["> - item", ">", ">   " + fence,
             ">   " + literal, ">   " + fence, "", formula]
        ]

        for lines in cases {
            let source = lines.joined(separator: "\n")
            let prepared = try XCTUnwrap(
                markdownPreparedSource(data: Data(source.utf8))
            )
            XCTAssertEqual(
                prepared.formulasByPlaceholder.values.map(\.latex),
                ["y"], source.debugDescription
            )
            let placeholder = try XCTUnwrap(
                prepared.formulasByPlaceholder.keys.first
            )
            XCTAssertEqual(
                prepared.text,
                (Array(lines.dropLast()) + [placeholder])
                    .joined(separator: "\n")
            )
        }
    }

    func testHTMLDoesNotOpenMarkdownFence() {
        let deepIndent = String(repeating: " ", count: 97) + "hello"
        let deepQuote = String(repeating: "> ", count: 65) + "hello"

        let cases = [
            ["<div>", "~~~~", "~~~", deepIndent, "</div>"],
            ["<div>", "~~~", "~~~suffix", deepQuote, "</div>"]
        ]

        for lines in cases {
            XCTAssertNil(markdownPreparedSource(
                data: Data(lines.joined(separator: "\n").utf8)
            ))
        }
    }

    func testBlockFormulaDoesNotCrossFence() throws {
        let source = ["$$", "~~~", "$$", "~~~", #"\(y\)"#]
            .joined(separator: "\n")
        let prepared = try XCTUnwrap(
            markdownPreparedSource(data: Data(source.utf8))
        )
        XCTAssertEqual(
            prepared.formulasByPlaceholder.values.map(\.latex),
            ["y"]
        )
        let placeholder = try XCTUnwrap(
            prepared.formulasByPlaceholder.keys.first
        )
        XCTAssertEqual(
            prepared.text,
            ["$$", "~~~", "$$", "~~~", placeholder]
                .joined(separator: "\n")
        )
    }

    func testFenceWithCRLFLineEndings() throws {
        let source = ["~~~", #"\(x\)"#, "~~~", #"\(y\)"#]
            .joined(separator: "\r\n")
        let prepared = try XCTUnwrap(
            markdownPreparedSource(data: Data(source.utf8))
        )
        XCTAssertEqual(
            prepared.formulasByPlaceholder.values.map(\.latex),
            ["y"]
        )
    }
}

extension DocumentMarkdownPreparationTests {
    func testFenceAfterManyBlocks() throws {
        let prefix = String(repeating: "paragraph\n\n", count: 5000)
        let literal = prefix + "~~~\n" + #"\(x\)"# + "\n~~~\n"
        let source = literal + #"\(y\)"#
        let prepared = try XCTUnwrap(markdownPreparedSource(data: Data(source.utf8)))
        XCTAssertEqual(prepared.formulasByPlaceholder.values.map(\.latex), ["y"])
        let placeholder = try XCTUnwrap(prepared.formulasByPlaceholder.keys.first)
        XCTAssertEqual(prepared.text, literal + placeholder)
    }

    func testFencePreservesContainerDepthLimit() {
        let quotes = String(repeating: "> ", count: 65)
        let nested = [quotes + "~~~", quotes + "x", quotes + "~~~"].joined(separator: "\n")
        XCTAssertNil(markdownPreparedSource(data: Data(nested.utf8)))
        let literal = "~~~\n" + quotes + "x\n~~~"
        XCTAssertEqual(markdownPreparedSource(data: Data(literal.utf8))?.text, literal)
    }
}
