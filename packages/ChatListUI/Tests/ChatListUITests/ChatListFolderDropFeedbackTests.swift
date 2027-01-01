import InputDataUI
import XCTest
import LoomApp; import LoomCore
import LoomUI
@testable import ChatListUI

private func field(_ value: Value?, _ key: String) -> Value? {
    if case let .record(record)? = value { return record[key] }
    return nil
}

func testPicture() -> LoomPixelImage {
    #if os(macOS)
    return CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    #else
    return LoomPixelImage(width: 4, height: 4, bytesPerRow: 16, pixels: [UInt8](repeating: 255, count: 64))!
    #endif
}

final class DragFeedbackTests: XCTestCase {
    func testTargetWaveReplacesThreePartsAndCleansUp() throws {
        let source = """
        VStack(spacing: 0) {
            HStack {
                Rect().frame(width: 32, height: 32).background(.accent).id("icon")
                Rect().frame(width: 12, height: 12).background(.text).id("badge")
                Text("Folder").font(size: 10).frame(width: 40, height: 12).id("title")
            }.frame(height: 60).id("row")
        }
        """
        let (page, window, row, contents) = try hostedRow(source, height: 140, parts: ["icon", "badge", "title"])
        let view = try XCTUnwrap(page.platformView)
        defer { window.close() }
        XCTAssertEqual(contents.count, 3)
        let images = contents.map { _ in testPicture() }
        let overlay = ChatListFolderDropOverlay(frame: view.bounds, theme: view.theme)
        view.addSubview(overlay.view)
        let highlight = ChatListFolderDropHighlight(overlay: overlay)
        let feedback = ChatListFolderDropFeedback(filterId: 1, row: row, contents: contents, overlay: overlay,
                                                 appearance: (NSObject(), true, { [(images[0], images[1], images[2]), (images[1], images[1], images[1]), (images[2], images[0], images[2])] }), highlight: highlight)
        XCTAssertTrue(feedback.matches(filterId: 1, contents: contents))
        XCTAssertTrue(feedback.geometryMatches)
        let before = feedback.originalHighlightFrame
        feedback.update(scale: 1.5, selected: true, offset: 5)
        XCTAssertNotEqual(feedback.highlightFrame, before)
        let replicas = try XCTUnwrap(overlay.page.value(of: "replicas")?.asList)
        XCTAssertEqual(replicas.count, 3)
        XCTAssertTrue(replicas.allSatisfy { field($0, "banded")?.isTruthy == true && field($0, "still")?.isTruthy == false })
        XCTAssertTrue(replicas.allSatisfy { field($0, "idle")?.asString?.isEmpty == false })
        XCTAssertEqual(replicas.filter { field($0, "accent")?.asString?.isEmpty == false }.count, 2)
        XCTAssertEqual(replicas.filter { field($0, "hover")?.asString?.isEmpty == false }.count, 2)
        XCTAssertNil(overlay.page.value(of: "plates")?.asList?.first)
        feedback.remove()
        XCTAssertEqual(overlay.page.value(of: "replicas")?.asList?.count ?? 0, 0)
        highlight.remove()
        overlay.detach()
    }

    func testBackdropPlateFadesInFromTheSourceFrameAndImpactFlashes() throws {
        let source = """
        HStack(spacing: 0) {
            Text("Folder").font(size: 10).frame(width: 40, height: 12).id("title")
        }.frame(width: 120, height: 40).id("row")
        """
        let (page, window, row, contents) = try hostedRow(source, height: 60, parts: ["title"])
        let view = try XCTUnwrap(page.platformView)
        defer { window.close() }
        let overlay = ChatListFolderDropOverlay(frame: view.bounds, theme: view.theme)
        XCTAssertEqual(overlay.view.theme.color(ColorRef(string: overlay.view.backgroundToken), default: "clear").alpha, 0)
        view.addSubview(overlay.view)
        let feedback = ChatListFolderDropFeedback(filterId: 1, row: row, contents: contents, overlay: overlay, horizontal: true)
        feedback.update(scale: 1.4, selected: true)
        let plate = try XCTUnwrap(overlay.page.value(of: "plates")?.asList?.first)
        XCTAssertTrue(field(plate, "selected")?.isTruthy == true)
        XCTAssertTrue(field(plate, "still")?.isTruthy == false)
        XCTAssertEqual(overlay.page.value(of: "replicas")?.asList?.count, 1)
        feedback.remove()
        XCTAssertEqual(overlay.page.value(of: "plates")?.asList?.count ?? 0, 0)
        overlay.detach()

        let subviews = view.subviews
        let impact = ChatListFolderDropFeedback(filterId: 1, row: row, contents: contents)
        impact.impact()
        XCTAssertEqual(view.subviews.count, subviews.count + 1)
        impact.remove()
        XCTAssertEqual(view.subviews, subviews)
    }

    private func hostedRow(_ source: String, height: CGFloat, parts: [String]) throws -> (LoomApplicationPage, TestWindow, ChatListFolderLoomSurface, [ChatListFolderLoomSurface]) {
        let page = try makeFolderDragPage(source, size: CGSize(width: 140, height: height)), view = try XCTUnwrap(page.platformView)
        let window = TestWindow.hosting(view)
        view.updateNow()
        let targets = ChatListFolderLoomTargets(view: view)
        targets.update([("row", parts)])
        return (page, window, try XCTUnwrap(targets.row("row")), try XCTUnwrap(targets.contents("row")))
    }
}
