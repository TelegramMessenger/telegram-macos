import PlatformServices
import Quartz
import XCTest
@testable import PlatformMac

final class MacFilePreviewsTests: XCTestCase {
    func testThePanelGetsTheFileAndReportsItsEnd() throws {
        let previews = MacFilePreviews()
        XCTAssertEqual(previews.numberOfPreviewItems(in: nil), 0)
        let file = URL(fileURLWithPath: "/tmp/Report.pdf"), frame = CGRect(x: 1, y: 2, width: 3, height: 4)
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: 8))))
        var closed = 0
        previews.item = MacFilePreviews.Item(PlatformFilePreview(file: file, title: "Report", sourceFrame: { frame },
                                                                 sourceImage: { image }, closed: { closed += 1 }))
        let item = try XCTUnwrap(previews.item)
        XCTAssertEqual(previews.numberOfPreviewItems(in: nil), 1)
        XCTAssertTrue(previews.previewPanel(nil, previewItemAt: 0) === item)
        XCTAssertEqual(item.previewItemURL, file)
        XCTAssertEqual(item.previewItemTitle, "Report")
        XCTAssertEqual(previews.previewPanel(nil, sourceFrameOnScreenFor: item), frame)
        XCTAssertEqual((previews.transitionImage() as? NSImage)?.size, CGSize(width: 2, height: 1))
        XCTAssertTrue(previews.responds(to: #selector(QLPreviewPanelDelegate.previewPanel(_:transitionImageFor:contentRect:))))
        XCTAssertEqual(closed, 0)
        previews.endControl(of: nil)
        XCTAssertEqual(closed, 1)
    }

    func testHidingCancelsAPreviewThatWaitsToOpen() {
        let previews = MacFilePreviews()
        var opened: [String] = []
        previews.show { opened.append("first"); return nil }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(opened, ["first"])
        previews.show { opened.append("second"); return nil }
        previews.hide()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(opened, ["first"])
        previews.show { opened.append("third"); return nil }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(opened, ["first", "third"])
    }
}
