import DocumentImportCore
import DocumentRecords
import XCTest

final class DocumentRichTextImportTests: XCTestCase {
    private typealias Part = (text: String, run: DocumentTextRun, file: DocumentRichText.File?)

    private struct Source: DocumentRichText {
        var parts: [Part]

        var text: String { parts.map(\.text).joined() }
        var attachments: [Range<Int>] { located.filter { $0.file != nil }.map { $0.run.location ..< $0.run.location + $0.run.length } }

        private var located: [(run: DocumentTextRun, file: File?)] {
            var end = 0
            return parts.map { part in
                let start = end
                end += part.text.utf16.count
                return (DocumentTextRun(location: start, length: end - start, bold: part.run.bold, foreground: part.run.foreground, link: part.run.link), part.file)
            }
        }

        func removing(_ ranges: [Range<Int>]) -> Source {
            var index = -1, result = self
            for part in parts.indices {
                let units = parts[part].text.utf16.filter { _ in
                    index += 1
                    return !ranges.contains { $0.contains(index) }
                }
                result.parts[part].text = String(decoding: units, as: UTF16.self)
            }
            result.parts.removeAll { $0.text.isEmpty }
            return result
        }

        func visitRuns(_ visit: (DocumentTextRun, File?) -> Bool) {
            for (run, file) in located where !visit(run, file) { return }
        }
    }

    private func part(_ text: String, bold: Bool = false, color: [Double]? = nil, link: String? = nil, file: DocumentRichText.File? = nil) -> Part {
        (text, DocumentTextRun(location: 0, length: 0, bold: bold, foreground: color, link: link), file)
    }

    private func imported(_ parts: [Part], _ format: DocumentTextFormat = .rtf, attach: (Data, String) -> DocumentTextAttachment? = { DocumentTextAttachment(data: $0, filename: $1) }) -> DocumentAttributedText? {
        DocumentRichTextImport.text(Data([1]), format: format, read: { _, _ in Source(parts: parts) }, attach: attach)
    }

    func testReadersAreTriedOnlyForNativeFormatsWithinTheirBudget() {
        func readers(_ format: DocumentTextFormat, bytes: Int = 1) -> [DocumentTextFormat]? {
            var result: [DocumentTextFormat]?
            XCTAssertNil(DocumentRichTextImport.text(Data(count: bytes), format: format, read: { result = $1; return nil as Source? }, attach: { _, _ in nil }))
            return result
        }
        XCTAssertEqual(readers(.rtf), [.rtfd, .rtf])
        XCTAssertEqual(readers(.sanitizedRTF, bytes: DocumentTextPolicy.maximumInputBytes), [.rtfd, .rtf])
        XCTAssertEqual(readers(.sanitizedRTFD), [.rtfd])
        XCTAssertEqual(readers(.html), [.html])
        for format in [DocumentTextFormat.markdown, .inlineMarkdown, .preparedMarkdown] { XCTAssertNil(readers(format)) }
        XCTAssertNil(readers(.rtf, bytes: 0))
        XCTAssertNil(readers(.sanitizedRTF, bytes: DocumentTextPolicy.maximumInputBytes + 1))
        XCTAssertNil(readers(.rtf, bytes: DocumentLimits.maximumRichTextBytes + 1))
    }

    func testSanitizedTextLosesAttachmentsPlaceholdersAndUnsafeLinks() throws {
        let parts = [part("👩‍👧 a", bold: true), part("\u{fffc}", file: (nil, "a")), part("b\u{fffc}\u{301}\u{fffc}c", link: "file:///etc/passwd"), part("d", link: "https://example.org")]
        let value = try XCTUnwrap(imported(parts, .sanitizedRTFD, attach: { _, _ in XCTFail(); return nil }))
        XCTAssertEqual(Array(value.text.utf16), Array("👩‍👧 ab\u{301}cd".utf16))
        XCTAssertEqual(value.runs.map(\.location), [0, 7, 10])
        XCTAssertEqual(value.runs.map(\.length), [7, 3, 1])
        XCTAssertEqual(value.runs.map(\.link), [nil, nil, "https://example.org"])
        XCTAssertEqual(value.runs.map(\.bold), [true, false, false])
        let kept = try XCTUnwrap(imported([part("a\u{fffc}", link: "file:///etc/passwd")]))
        XCTAssertEqual(kept.text, "a\u{fffc}")
        XCTAssertEqual(kept.runs.first?.link, "file:///etc/passwd")
    }

    func testAttachmentsKeepOnlyAFileNameAndAnUnreadableOneRejectsTheText() throws {
        for (name, expected) in [("../../a.png", "a.png"), ("a.png", "a.png"), ("a//é", "é"), ("a/\u{301}b/", "\u{301}b"), (nil, "attachment")] {
            let value = try XCTUnwrap(imported([part("x "), part("\u{fffc}", file: (Data([7]), name)), part(" y")]))
            XCTAssertEqual(value.runs.map { $0.attachment?.filename }, [nil, expected, nil])
            XCTAssertEqual(value.runs[1].attachment?.data, Data([7]))
        }
        XCTAssertNil(imported([part("x "), part("\u{fffc}", file: (nil, "a"))]))
        XCTAssertNil(imported([part("\u{fffc}", file: (Data(), "a")), part("y")], attach: { _, _ in nil }))
        for name in ["..", "/", ""] { XCTAssertNil(imported([part("\u{fffc}", file: (Data(), name))])) }
    }

    func testColorsAreClampedAndLimitsRejectInsteadOfTruncating() throws {
        XCTAssertEqual(try XCTUnwrap(imported([part("x", color: [-0.2, 0.5, 1.4, 1])])).runs.first?.foreground, [0, 0.5, 1, 1])
        XCTAssertNil(imported([part("x", color: [0, .infinity, 0])]))
        XCTAssertEqual(try XCTUnwrap(imported([])).text, "")
        XCTAssertNotNil(imported(Array(repeating: part("x"), count: DocumentLimits.maximumRuns)))
        XCTAssertNil(imported(Array(repeating: part("x"), count: DocumentLimits.maximumRuns + 1)))
        var attached = 0
        XCTAssertNil(imported(Array(repeating: part("\u{fffc}", file: (Data(), "a")), count: DocumentLimits.maximumRuns + 9)) { attached += 1; return DocumentTextAttachment(data: $0, filename: $1) })
        XCTAssertEqual(attached, DocumentLimits.maximumRuns)
        let long = String(repeating: "x", count: DocumentTextPolicy.maximumTextUnits + 1)
        XCTAssertNil(imported([part(long)], .sanitizedRTF))
        XCTAssertNotNil(imported([part(long)]))
        XCTAssertNil(imported([part(String(repeating: "x", count: DocumentLimits.maximumTextUnits + 1))]))
    }
}
