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
}
