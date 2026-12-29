import AppKit
import PlatformDocumentMac
import XCTest

final class MacRichTextTests: XCTestCase {
    private func read(_ data: Data, _ formats: [MacRichText.Format], completes: Bool = true) -> MacRichText? {
        MacRichText(data: data, formats: formats) { $0(); return completes }
    }

    func testTheFirstReaderThatAcceptsTheDataWinsAndAnExceptionRejectsIt() throws {
        let rtf = Data("{\\rtf1\\ansi hello \\b world\\b0}".utf8)
        XCTAssertEqual(read(rtf, [.rtfd, .rtf])?.text, "hello world")
        XCTAssertNil(read(rtf, [.rtfd]))
        XCTAssertNil(read(rtf, [.rtfd, .rtf], completes: false))
        XCTAssertNil(read(rtf, []))
    }

    func testAlignmentsAreCountedFromLeftToNatural() {
        for (number, side) in [NSTextAlignment.left, .center, .right, .justified, .natural].enumerated() {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = side
            MacRichText(NSAttributedString(string: "a", attributes: [.paragraphStyle: paragraph])).visitRuns { XCTAssertEqual($0.alignment, number); return true }
        }
    }

    func testRunsCarryPlainValuesAndStopOnRequest() throws {
        let source = NSMutableAttributedString(string: "mono ", attributes: [.font: try XCTUnwrap(NSFont(name: "Menlo-Bold", size: 12)), .foregroundColor: NSColor(deviceRed: 1, green: 0.5, blue: 0, alpha: 1), .underlineStyle: 1])
        source.append(NSAttributedString(string: "link", attributes: [.link: try XCTUnwrap(URL(string: "https://example.org"))]))
        for wrapper in [FileWrapper(regularFileWithContents: Data([7])), FileWrapper(directoryWithFileWrappers: [:])] {
            wrapper.preferredFilename = "a.bin"
            source.append(NSAttributedString(attachment: NSTextAttachment(fileWrapper: wrapper)))
        }
        let value = MacRichText(source)
        var runs: [MacRichText.Run] = []
        value.visitRuns { runs.append($0); return true }
        XCTAssertEqual(runs.map(\.range), [NSRange(location: 0, length: 5), NSRange(location: 5, length: 4), NSRange(location: 9, length: 1), NSRange(location: 10, length: 1)])
        XCTAssertEqual(runs[0].font?.name, "Menlo-Bold")
        XCTAssertEqual([runs[0].font?.isBold, runs[0].font?.isItalic, runs[0].font?.isMonospaced], [true, false, true])
        XCTAssertEqual(runs[0].foreground, [1, 0.5, 0, 1])
        XCTAssertEqual(runs[0].underline, 1)
        XCTAssertEqual(runs[1].link, "https://example.org")
        XCTAssertEqual(runs[2].attachment?.contents, Data([7]))
        XCTAssertEqual(runs[2].attachment?.name, "a.bin")
        XCTAssertNil(try XCTUnwrap(runs[3].attachment).contents)
        var visits = 0
        value.visitRuns { _ in visits += 1; return false }
        XCTAssertEqual(visits, 1)
        XCTAssertEqual(value.attachments, [9 ..< 10, 10 ..< 11])
        XCTAssertEqual(value.removing(value.attachments).text, "mono link")
    }
}
