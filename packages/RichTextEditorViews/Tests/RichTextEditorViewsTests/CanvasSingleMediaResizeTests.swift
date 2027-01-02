import Foundation
import LoomNavigation
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
private final class ResizableMediaView: TestHostView {
    let content = TestHostView()
    var widths: [CGFloat] = []
    var maximumHeights: [CGFloat] = []
    var resizedWhileAttached: [Bool] = []
    var acceptsResize = true
    var sizeForWidth: (CGFloat) -> NSSize = { _ in .zero }

    convenience init(width: CGFloat, sizeForWidth: @escaping (CGFloat) -> NSSize) {
        self.init(frame: CGRect(origin: .zero, size: sizeForWidth(width)))
        self.sizeForWidth = sizeForWidth
        content.frame = bounds
        addSubview(content)
    }
}

@available(macOS 12, *)
final class CanvasSingleMediaResizeTests: AppKitTestCase {
    private func canvas(kind: RichTextEditorViews.MediaKind = .image, spoiler: Bool = false,
                        provider: @escaping (String, String, Bool, CGFloat) -> TestHostView?) -> DocumentCanvasSession {
        let c = DocumentCanvasSession()
        c.mediaBlockViewProvider = provider
        c.mediaBlockViewResize = { view, width, height in
            guard let media = view as? ResizableMediaView else { return false }
            media.widths.append(width)
            media.maximumHeights.append(height)
            media.resizedWhileAttached.append(media.superview != nil)
            guard media.acceptsResize else { return false }
            var size = media.sizeForWidth(width)
            size.height = min(size.height, height)
            media.setFrameSize(size)
            media.content.frame = media.bounds
            return true
        }
        c.setModelBlocks([
            .media(MediaBlock(id: BlockID("media"), kind: kind, mediaID: "asset", caption: [TextRun(text: "caption")], spoiler: spoiler)),
            .core(para("after", "following text")),
        ], width: 640)
        relayout(c, width: 640)
        return c
    }

    private func relayout(_ c: DocumentCanvasSession, width: CGFloat) {
        c.frame = CGRect(x: 0, y: 0, width: width, height: 900)
        c.setParagraphsWidthIfNeeded(width)
        c.layout(); c.layout()
    }

    func test_fullBleedInPlaceResizePreservesIdentityCaptionSelectionAndSpoiler() throws {
        for (kind, spoiler) in [(RichTextEditorViews.MediaKind.image, false), (.video, true)] {
            var providerWidths: [CGFloat] = []
            let c = canvas(kind: kind, spoiler: spoiler) { _, _, _, w in
                providerWidths.append(w)
                return ResizableMediaView(width: w) { NSSize(width: $0, height: $0 / 4) }
            }
            let original = try XCTUnwrap(c.mediaBlockViews["media"])
            let view = try XCTUnwrap(original.view as? ResizableMediaView)
            let box = try XCTUnwrap(c.boxes.first as? MediaBlockBox)
            var removed = 0
            c.mediaBlockViewWillRemove = { _ in removed += 1 }
            c.setCaret(global: box.textStart + 1); c.setSelectionHead(global: box.textStart + 5)
            let savedRange = (c.anchor, c.head)
            let widths: [CGFloat] = [320, 800, 480, 640]
            for w in widths {
                relayout(c, width: w)
                let hosted = try XCTUnwrap(c.mediaBlockViews["media"])
                XCTAssertTrue(hosted === original && hosted.view === view && view.superview === c.mediaBlockHost)
                XCTAssertEqual(view.frame.width, w, accuracy: 0.01)
                XCTAssertEqual(view.frame.height, w / 4, accuracy: 0.01)
                XCTAssertEqual(view.frame.minX, 0, accuracy: 0.01)
                XCTAssertEqual(c.mediaSelectionSurface?.selectionFrame("single:media"), view.frame)
                XCTAssertEqual(hosted.availableWidth, w)
            }
            XCTAssertEqual(providerWidths, [640])
            XCTAssertEqual(view.widths, widths)
            XCTAssertTrue(view.resizedWhileAttached.allSatisfy { $0 })
            XCTAssertEqual(removed, 0)
            XCTAssertTrue((c.anchor, c.head) == savedRange)
            XCTAssertEqual(box.caption.attributedString.string, "caption")
        }
    }

    func test_heightCapReflowSubpixelThresholdAndNaturalWidth() throws {
        var providerAvailable = true, builds = 0
        let c = canvas { _, _, _, w in
            builds += 1
            guard providerAvailable else { return nil }
            return ResizableMediaView(width: w) { NSSize(width: $0, height: $0) }
        }
        let original = try XCTUnwrap(c.mediaBlockViews["media"])
        let view = try XCTUnwrap(original.view as? ResizableMediaView)
        let box = try XCTUnwrap(c.boxes.first as? MediaBlockBox)
        let oldY = c.boxes[1].frame.minY
        providerAvailable = false
        relayout(c, width: 240)
        XCTAssertTrue(c.mediaBlockViews["media"] === original)
        XCTAssertEqual(view.frame.height, 240, accuracy: 0.01)
        XCTAssertLessThan(c.boxes[1].frame.minY, oldY)
        XCTAssertGreaterThan(box.textOrigin.y, view.frame.maxY)

        relayout(c, width: 800)
        XCTAssertEqual(view.frame.height, CanvasMetrics.maxMediaHeight, accuracy: 0.01)
        XCTAssertEqual(view.maximumHeights, [CanvasMetrics.maxMediaHeight, CanvasMetrics.maxMediaHeight])
        let frameAt800 = c.boxes[1].frame
        for _ in 0..<4 { relayout(c, width: 800) }
        XCTAssertEqual(c.boxes[1].frame, frameAt800)
        XCTAssertEqual(builds, 1)

        var subBuilds = 0
        let cs = canvas { _, _, _, w in subBuilds += 1; return ResizableMediaView(width: w) { NSSize(width: $0, height: 80) } }
        let sView = try XCTUnwrap(cs.mediaBlockViews["media"]?.view as? ResizableMediaView)
        for w: CGFloat in [640.2, 640.4] { relayout(cs, width: w) }
        XCTAssertTrue(sView.widths.isEmpty)
        relayout(cs, width: 640.6); relayout(cs, width: 640.8)
        XCTAssertEqual(sView.widths, [640.6]); XCTAssertEqual(subBuilds, 1)

        var natBuilds = 0
        let cf = canvas(kind: .file) { _, _, _, w in natBuilds += 1; return ResizableMediaView(width: w) { NSSize(width: min(180, $0), height: 40) } }
        let fView = try XCTUnwrap(cf.mediaBlockViews["media"]?.view as? ResizableMediaView)
        relayout(cf, width: 140)
        XCTAssertEqual(fView.frame.width, 140 - cf.contentMargin * 2, accuracy: 0.01)
        relayout(cf, width: 500)
        XCTAssertEqual(fView.frame.width, 180, accuracy: 0.01)
        for _ in 0..<4 { relayout(cf, width: 500) }
        XCTAssertEqual(natBuilds, 1)
    }

    func test_legacyContentWidthKindsTeardownAndDeclinedFallback() throws {
        for (kind, naturalW, h, testW) in [
            (RichTextEditorViews.MediaKind.map, CGFloat(1000), CGFloat(120), CGFloat(360)),
            (.file, 180, 40, 140),
            (.audio, 220, 48, 200),
        ] {
            var widths: [CGFloat] = []
            let c = canvas(kind: kind) { _, _, _, w in
                widths.append(w)
                return TestHostView(frame: CGRect(x: 0, y: 0, width: min(naturalW, w), height: h))
            }
            let original = try XCTUnwrap(c.mediaBlockViews["media"])
            for _ in 0..<3 { relayout(c, width: 640) }
            XCTAssertTrue(c.mediaBlockViews["media"] === original && widths.count == 1)
            relayout(c, width: testW)
            let expectedW = testW - c.contentMargin * 2
            XCTAssertEqual(try XCTUnwrap(c.mediaBlockViews["media"]).view.frame.width, expectedW, accuracy: 0.01)
            XCTAssertEqual(try XCTUnwrap(c.mediaBlockViews["media"]).view.frame.height, h, accuracy: 0.01)
        }

        let cl = canvas { _, _, _, w in TestHostView(frame: CGRect(x: 0, y: 0, width: w, height: 80)) }
        let orig = try XCTUnwrap(cl.mediaBlockViews["media"])
        var removed: [TestHostView] = []
        cl.mediaBlockViewWillRemove = { removed.append($0.appKitView!) }
        relayout(cl, width: 300)
        XCTAssertEqual(removed.count, 1); XCTAssertTrue(removed.first === orig.view && orig.view.appKitView?.superview == nil)
        XCTAssertNotNil(cl.mediaSelectionSurface?.selectionFrame("single:media"))
        XCTAssertEqual(cl.mediaBlockHost.subviews.count, 1)

        var available = true
        var requests: [(String, String, Bool, CGFloat)] = []
        let cd = canvas(kind: .video, spoiler: true) { k, id, sp, w in
            requests.append((k, id, sp, w))
            guard available else { return nil }
            let view = ResizableMediaView(width: w) { NSSize(width: $0, height: 100) }
            view.acceptsResize = false
            return view
        }
        var dTeardowns = 0
        cd.mediaBlockViewWillRemove = { _ in dTeardowns += 1 }
        available = false; relayout(cd, width: 300)
        XCTAssertNil(cd.mediaBlockViews["media"]); XCTAssertEqual(dTeardowns, 1)
        available = true; relayout(cd, width: 300)
        XCTAssertEqual(cd.mediaBlockViews["media"]?.view.frame.width, 300)
        XCTAssertEqual(cd.mediaBlockViews["media"]?.spoiler, true)
        XCTAssertEqual(requests.last?.2, true)
    }

    func test_modelReplacementSpoilerChangeAndRemovalTeardown() throws {
        var ids: [String] = [], spoilers: [Bool] = []
        let c = canvas { _, id, sp, w in
            ids.append(id); spoilers.append(sp)
            return ResizableMediaView(width: w) { NSSize(width: $0, height: 80) }
        }
        var removed: [TestHostView] = [], attached: [Bool] = []
        c.mediaBlockViewWillRemove = { removed.append($0.appKitView!); attached.append($0.appKitView?.superview != nil) }
        let v0 = try XCTUnwrap(c.mediaBlockViews["media"])
        relayout(c, width: 300); relayout(c, width: 640)

        c.setModelBlocks([.media(MediaBlock(id: BlockID("media"), kind: .image, mediaID: "replacement"))], width: 640)
        relayout(c, width: 640)
        let v1 = try XCTUnwrap(c.mediaBlockViews["media"])
        XCTAssertFalse(v1 === v0); XCTAssertEqual(ids, ["asset", "replacement"]); XCTAssertEqual(removed.count, 1)

        c.setMediaSpoiler(blockID: BlockID("media"), tileIndex: nil, spoiler: true)
        relayout(c, width: 500)
        let v2 = try XCTUnwrap(c.mediaBlockViews["media"])
        XCTAssertFalse(v2 === v1); XCTAssertEqual(v2.spoiler, true); XCTAssertEqual(removed.count, 2)

        c.setBlocks([para("replacement")], width: 500)
        relayout(c, width: 500)
        XCTAssertEqual(removed.count, 3)
        XCTAssertEqual(attached, [true, true, true])
        XCTAssertTrue(c.mediaBlockViews.isEmpty && c.mediaBlockHost.subviews.isEmpty)
        XCTAssertNil(c.mediaSelectionSurface?.selectionFrame("single:media"))
    }
}
