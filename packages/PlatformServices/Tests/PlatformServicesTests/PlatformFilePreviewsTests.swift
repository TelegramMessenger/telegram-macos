import PlatformServices
import XCTest

final class PlatformFilePreviewsTests: XCTestCase {
    func testAPlatformWithoutAPanelOffersNone() {
        XCTAssertNil(Platform.headless().filePreviews)
        let preview = PlatformFilePreview(file: URL(fileURLWithPath: "/Report.pdf"), title: "Report")
        XCTAssertEqual(preview.sourceFrame(), .zero)
        XCTAssertNil(preview.sourceImage())
    }

    func testOnlyDocumentNamesOpenInTheirProgram() {
        for name in ["a.pdf", "a.TXT", "a.docx", "a.xlsx", "a.pptx", "a.odt", "a.ods", "a.odp", "a.epub", "a.exe.pdf", "a.pdf. . "] {
            XCTAssertTrue(PlatformDownloadName.isDocument(name), name)
        }
        for name in ["a.pdf.exe", "a.exe", "a.doc", "a.html", "a.svg", "a.slk", "pdf", ".pdf", "a.", "", "a.\u{202E}pdf", "a\u{202E}fdp.pdf", "a\u{200B}.pdf", "a.exe:b.pdf", "a\n.pdf"] {
            XCTAssertFalse(PlatformDownloadName.isDocument(name), name)
        }
    }

    func testAMarkedDocumentOpensAndEverythingElseShowsItsFolder() {
        let workspace = DocumentWorkspace(base: Platform.headless().workspace)
        var refusals = 0
        func show(_ name: String, opens: Bool = true, refused: (() -> Void)? = nil) {
            PlatformFilePreview(file: URL(fileURLWithPath: "/shown.txt"), original: URL(fileURLWithPath: "/" + name), title: name,
                                refused: refused, opens: opens).showInFolder(workspace)
        }
        show("a.pdf")
        show("b.exe")
        show("c.pdf", opens: false)
        show("d.pdf", refused: { refusals += 1 })
        workspace.succeeds = false
        show("e.pdf")
        XCTAssertEqual(workspace.opened, ["a.pdf", "e.pdf"])
        XCTAssertEqual(workspace.revealed, ["b.exe", "c.pdf", "e.pdf"])
        XCTAssertEqual(refusals, 1)
    }
}

private final class DocumentWorkspace: DesktopWorkspace {
    var succeeds = true
    var opened: [String] = []
    var revealed: [String] = []

    override func openLocalFile(_ url: URL) -> Bool {
        opened.append(url.lastPathComponent)
        return succeeds
    }

    override func activateFileViewerSelecting(_ urls: [URL]) { revealed += urls.map(\.lastPathComponent) }
}
