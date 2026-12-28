import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import XCTest
@testable import ChatListUI

final class DragFeedbackMacTests: XCTestCase {
    func testATargetIsSnapshottedAndHiddenUntilTheWaveIsRemoved() throws {
        let source = """
        VStack(spacing: 0) {
            HStack {
                Rect().frame(width: 32, height: 32).background(.accent).id("icon")
                Rect().frame(width: 12, height: 12).background(.text).id("badge")
                Text("Folder").font(size: 10).id("title")
            }.frame(height: 60).id("row")
        }
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 140, height: 140))
        view.updateNow()
        let targets = ChatListFolderLoomTargets(view: view)
        targets.update([("row", ["icon", "badge", "title"])])
        let row = try XCTUnwrap(targets.row("row")), contents = try XCTUnwrap(targets.contents("row"))
        let overlay = ChatListFolderDropOverlay(frame: view.bounds, theme: view.theme)
        view.addSubview(overlay.view)
        let highlight = ChatListFolderDropHighlight(overlay: overlay), images = try contents.map { try XCTUnwrap($0.snapshot(scale: 2)) }
        let feedback = ChatListFolderDropFeedback(filterId: 1, row: row, contents: contents, overlay: overlay,
                                                 appearance: (NSObject(), true, { [(images[0], images[1], images[2]), (images[1], images[1], images[1]), (images[2], images[0], images[2])] }), highlight: highlight)
        feedback.update(scale: 1.5, selected: true, offset: 5)
        let layers = try ["icon", "badge", "title"].flatMap { id in
            let parts = view.showsRustRows ? view.attachmentLayers(id: id) : [try XCTUnwrap(view.attachmentLayer(id: id))]
            XCTAssertFalse(parts.isEmpty)
            return parts
        }
        XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.contains(where: { $0.hasPrefix("loom.elementBacking.") }) == true })
        feedback.remove()
        XCTAssertTrue(layers.allSatisfy { $0.animationKeys()?.contains(where: { $0.hasPrefix("loom.elementBacking.") }) != true })
        highlight.remove()
        overlay.detach()
    }
}
