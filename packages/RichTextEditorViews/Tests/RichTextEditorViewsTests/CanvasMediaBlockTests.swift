import Colors
#if os(macOS)
import AppKit
#else
import Foundation
#endif
import LoomCore
import PlatformServices
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasMediaBlockTests: AppKitTestCase {
    #if os(macOS)
    private typealias HostedWindow = NSWindow
    #else
    private typealias HostedWindow = TestWindow
    #endif

    private func seeded() -> (DocumentCanvasSession, HostedWindow) {
        let v = DocumentCanvasSession()
        v.setBlocks([para("p", "hello")], width: 400)
        let win = hostInWindow(v)
        v.layoutSubtreeIfNeeded()
        return (v, win)
    }

    private func modelCanvas(_ blocks: [CanvasModelBlock], width: CGFloat = 320) -> DocumentCanvasSession {
        let v = DocumentCanvasSession()
        v.mediaGroupMosaic = { ids, w in
            ids.enumerated().map { i, _ in CGRect(x: CGFloat(i % 2) * w / 2, y: CGFloat(i / 2) * 100, width: w / 2, height: 100) }
        }
        v.setModelBlocks(blocks, width: width)
        v.frame = CGRect(x: 0, y: 0, width: width, height: 600); v.layoutSubtreeIfNeeded()
        return v
    }

    private func mediaBoxes(_ v: DocumentCanvasSession) -> [MediaBlockBox] { v.boxes.compactMap { $0 as? MediaBlockBox } }

    func test_mediaKindsBleedTokenMathCaptionStyleAndModelRoundTrip() throws {
        XCTAssertEqual(RichTextEditorViews.MediaKind(rawValue: "video"), .video)
        for (kind, bleeds, controls) in [
            (RichTextEditorViews.MediaKind.image, true, MediaControlsKind.singleImage),
            (.video, true, .singleVideo),
            (.file, false, nil),
            (.audio, false, nil),
            (.map, false, nil),
        ] as [(RichTextEditorViews.MediaKind, Bool, MediaControlsKind?)] {
            let box = MediaBlockBox(media: MediaBlock(id: BlockID("m"), kind: kind, mediaID: "x"), mapper: AttributedStringMapper(), width: 300)
            XCTAssertEqual(box.mediaBleeds, bleeds)
            XCTAssertEqual(box.mediaControlsKind, controls)
        }

        let captioned = MediaBlockBox(media: MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x", displayWidth: 60, caption: [TextRun(text: "Cap")]), mapper: AttributedStringMapper(), width: 300)
        captioned.nodeStart = 5
        XCTAssertTrue((captioned.textLength, captioned.nodeSize, captioned.textStart) == (3, 8, 7))
        let capAttrs = captioned.caption.attributedString.attributes(at: 0, effectiveRange: nil)
        #if os(macOS)
        XCTAssertEqual((capAttrs[.paragraphStyle] as? NSParagraphStyle)?.alignment, .left)
        #else
        XCTAssertNotNil(capAttrs[.paragraphStyle])
        #endif
        XCTAssertEqual(LoomFont.stored(capAttrs[.font])?.pointSize ?? 0, 12, accuracy: 0.5)
        XCTAssertEqual(PlatformColor.attribute(capAttrs[.foregroundColor]), EditorAppearance.default.secondaryForeground)

        let emptyBox = MediaBlockBox(media: MediaBlock(id: BlockID("m"), kind: .file, mediaID: "x"), mapper: AttributedStringMapper(), width: 300)
        XCTAssertEqual(emptyBox.nodeSize, 5)
        XCTAssertEqual(emptyBox.mediaAreaHeight, MediaBlockBox.placeholderHeight, accuracy: 0.5)
        XCTAssertGreaterThan(emptyBox.height - (MediaBlockBox.verticalInset * 2 + emptyBox.mediaAreaHeight + MediaBlockBox.captionGap), 12)

        var sized = MediaBlock(id: BlockID("m"), kind: .map, mediaID: "x"); sized.height = 120
        XCTAssertEqual(MediaBlockBox(media: sized, mapper: AttributedStringMapper(), width: 300).mediaAreaHeight, 120, accuracy: 0.5)

        let v = modelCanvas([
            .core(para("a", "Above")),
            .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x", displayWidth: 60, caption: [TextRun(text: "Cap")])),
            .core(para("b", "Below")),
        ], width: 300)
        let img = try XCTUnwrap(v.boxes[1] as? MediaBlockBox)
        XCTAssertEqual(img.displayWidth ?? 0, 60, accuracy: 0.5)
        XCTAssertEqual(v.currentBlocks().count, 2)
        XCTAssertEqual(v.currentModelBlocks().count, 3)

        let doc = Document(blocks: [
            para("a", "Above"),
            .media(MediaBlock(id: BlockID("img"), mediaID: "x", naturalSize: Size2D(width: 100, height: 60), caption: [TextRun(text: "Cap")])),
            para("b", "Below"),
        ])
        let tree = DocumentTree.build(from: doc)
        XCTAssertEqual(v.documentSizeValue, DocumentTree.documentSize(doc))
        XCTAssertEqual(img.textStart, PositionResolver.globalPosition(of: .caption(BlockID("img")), offset: 0, in: tree))

        let snap = v.currentModelBlocks()
        v.setModelBlocks([.core(para("z", "x"))], width: 300); XCTAssertEqual(v.boxes.count, 1)
        v.setModelBlocks(snap, width: 300); XCTAssertEqual(v.boxes.count, 3); XCTAssertTrue(v.boxes[1] is MediaBlockBox)
    }

    func test_insertCaptionTypingPlaceholderClickToggleBackspaceAndUndo() throws {
        let (v, _) = seeded()
        v.setCaret(global: v.boxes[0].textStart + v.boxes[0].textLength)
        let um = withUndo(v) { v.insertMediaBlock(kind: .file, mediaID: "m1") }
        XCTAssertEqual(mediaBoxes(v).count, 1)
        let media = try XCTUnwrap(mediaBoxes(v).first)
        XCTAssertEqual(v.head, media.textStart)
        XCTAssertTrue(v.placeholderDraws().contains { $0.text == "Add caption…" })
        v.commitText("hi")
        XCTAssertFalse(v.placeholderDraws().contains { $0.text == "Add caption…" })
        XCTAssertEqual(media.caption.length, 2)
        guard case .media(let m) = media.currentModelBlock() else { return XCTFail() }
        XCTAssertEqual(m.caption.map(\.text).joined(), "hi")

        v.setCaret(global: media.textStart); v.setSelectionHead(global: media.textStart + 2)
        XCTAssertTrue(v.mediaBoxesInSelection(of: MediaBlockBox.self).isEmpty)

        v.selectMediaBlock(id: media.id)
        XCTAssertEqual(v.soleSelectedMedia(of: MediaBlockBox.self)?.id, media.id)
        v.selectMediaBlock(id: media.id)
        XCTAssertNil(v.soleSelectedMedia(of: MediaBlockBox.self))
        v.selectMediaBlock(id: media.id)
        v.performDeleteBackward()
        XCTAssertTrue(mediaBoxes(v).isEmpty)
        um.undo()
        XCTAssertEqual(mediaBoxes(v).first?.mediaID, "m1")

        let (v2, _) = seeded()
        v2.setCaret(global: v2.boxes[0].textStart + v2.boxes[0].textLength)
        let um2 = withUndo(v2) { v2.insertMediaBlock(kind: .file, mediaID: "m2") }
        um2.beginUndoGrouping(); v2.performDeleteBackward(); um2.endUndoGrouping()
        XCTAssertTrue(mediaBoxes(v2).isEmpty)
        um2.undo()
        XCTAssertEqual(mediaBoxes(v2).first?.mediaID, "m2")
        v2.setCaret(global: mediaBoxes(v2)[0].nodeStart)
        v2.performDeleteBackward()
        XCTAssertTrue(mediaBoxes(v2).isEmpty)
    }

    func test_shiftEnterInMediaCaption_exitsIntoNewParagraph() {
        let (v, win) = seeded()
        v.setCaret(global: v.boxes[0].textStart + v.boxes[0].textLength)
        v.insertMediaBlock(kind: .file, mediaID: "m1")
        let mediaIdx = v.boxes.firstIndex { $0 is MediaBlockBox }!
        pressReturn(v, shift: true, in: win)
        XCTAssertTrue(v.boxes[mediaIdx + 1] is BlockBox)
        XCTAssertEqual(v.head, v.boxes[mediaIdx + 1].textStart)
    }

    func test_selectionGeometryCaretHitTestOverlaysAndHostViewSync() throws {
        let v = modelCanvas([
            .core(para("a", "Above")),
            .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x", caption: [TextRun(text: "Caption")])),
            .core(para("b", "Below")),
        ], width: 300)
        let img = try XCTUnwrap(v.boxes[1] as? MediaBlockBox)
        let rects = v.selectionRects(globalFrom: v.boxes[0].textStart + 2, globalTo: v.boxes[2].textStart + 2)
        for box in v.boxes { XCTAssertTrue(rects.contains { box.frame.intersects($0) }) }
        XCTAssertGreaterThan(v.caretRect(forGlobal: img.textStart).minY, img.mediaAreaFrame.minY)
        let gapCaret = v.caretRect(forGlobal: img.nodeStart)
        XCTAssertEqual(gapCaret.minX, img.mediaOrigin.x, accuracy: 0.5)
        XCTAssertEqual(gapCaret.height, img.mediaAreaHeight, accuracy: 0.5)
        let hit = try XCTUnwrap(v.mediaContext(atCanvasPoint: CGPoint(x: img.mediaAreaFrame.midX, y: img.mediaAreaFrame.midY)))
        XCTAssertTrue((hit.blockID, hit.kind) == (img.id.rawValue, "image"))
        XCTAssertNil(v.mediaContext(atCanvasPoint: CGPoint(x: img.mediaAreaFrame.midX, y: img.textOrigin.y + 1)))

        v.setCaret(global: v.boxes[0].textStart + 2); v.setSelectionHead(global: v.boxes[2].textStart + 2)
        XCTAssertEqual(v.mediaBoxesInSelection(of: MediaBlockBox.self).map(\.id), [img.id])
        v.applySelectionReplace(globalFrom: v.selFrom, globalTo: v.selTo, text: "")
        XCTAssertTrue(mediaBoxes(v).isEmpty)

        let vAll = modelCanvas([
            .media(MediaBlock(id: BlockID("m"), kind: .map, mediaID: "x")),
            .core(para("a", "hello")),
            .media(MediaBlock(id: BlockID("f"), kind: .file, mediaID: "y")),
            .core(para("b", "bye")),
        ], width: 400)
        vAll.selectAllText()
        XCTAssertEqual(Set(vAll.mediaBoxesInSelection(of: MediaBlockBox.self).map(\.id)), [BlockID("m"), BlockID("f")])
        vAll.performDeleteBackward()
        XCTAssertTrue(mediaBoxes(vAll).isEmpty)
        XCTAssertEqual(vAll.currentBlocks().count, 1)

        for start in [2, 5] {
            let vSole = modelCanvas([
                .core(para("a", "hello")),
                .media(MediaBlock(id: BlockID("m"), kind: .file, mediaID: "x", caption: [TextRun(text: "cap")])),
                .mediaGroup(MediaGroupBlock(id: BlockID("g"), kind: .slideshow, mediaIDs: ["g1", "g2"], caption: [TextRun(text: "cap")])),
            ], width: 400)
            for target in [vSole.boxes[1], vSole.boxes[2]] {
                vSole.setCaret(global: target === vSole.boxes[1] ? vSole.boxes[0].textStart + start : target.nodeStart - 1)
                vSole.setSelectionHead(global: target.textStart)
                XCTAssertNil(vSole.soleSelectedMedia(of: MediaBlockBox.self))
                XCTAssertNil(vSole.soleSelectedMedia(of: MediaGroupBlockBox.self))
                vSole.setCaret(global: target.nodeStart); vSole.setSelectionHead(global: target.textStart)
                XCTAssertTrue(vSole.soleSelectedMedia(of: MediaBlockBox.self) === target || vSole.soleSelectedMedia(of: MediaGroupBlockBox.self) === target)
            }
        }

        #if os(macOS)
        let (host, _) = seeded()
        host.frame = NSMakeRect(0, 0, 200, 200)
        let child = NSView(frame: NSMakeRect(10, 10, 50, 50))
        for overlay in [host.emojiOverlay, host.spoilerOverlay] {
            overlay.addSubview(child); XCTAssertTrue(overlay.isFlipped); XCTAssertNil(overlay.hitTest(NSMakePoint(20, 20)))
        }
        let surface = host.ensureMediaSelectionSurface(); surface.addNative(child)
        XCTAssertEqual(surface.view.hitTest(NSMakePoint(20, 20)), child)
        XCTAssertNil(surface.view.hitTest(NSMakePoint(120, 120)))

        let (vh, _) = seeded()
        vh.mediaBlockViewProvider = hostedBlocks { _, _, _, w in NSView(frame: NSMakeRect(0, 0, w, 80)) }
        vh.setCaret(global: vh.boxes[0].textStart + vh.boxes[0].textLength)
        vh.insertMediaBlock(kind: .file, mediaID: "m1"); vh.layoutSubtreeIfNeeded()
        XCTAssertEqual(vh.mediaBlockViews.count, 1)
        XCTAssertEqual(mediaBoxes(vh).first?.hostHeight, 80)
        vh.setBlocks([para("q", "bye")], width: 400); vh.layoutSubtreeIfNeeded()
        XCTAssertTrue(vh.mediaBlockViews.isEmpty && vh.mediaBlockHost.subviews.isEmpty)
        #endif
    }

    #if os(macOS)
    func test_mediaControlsAreaFramesHeightCapsSubpixelReuseAndLifecycle() throws {
        let vc = modelCanvas([.mediaGroup(MediaGroupBlock(id: BlockID("c"), kind: .collage, mediaIDs: ["a", "b"]))])
        let cg = vc.boxes[0] as! MediaControlsProviding
        XCTAssertEqual(cg.mediaControlsKind, .collage)
        XCTAssertEqual(cg.mediaTileFrames().count, 2)
        XCTAssertLessThan(cg.mediaAreaFrame.maxY, vc.boxes[0].textOrigin.y)
        var builds = 0
        vc.mediaControlsProvider = hostedControls { _ in builds += 1; return NSView() }
        vc.layoutSubtreeIfNeeded()
        XCTAssertEqual(vc.mediaControlsViews["c"]?.view.frame, cg.mediaAreaFrame)
        XCTAssertEqual(builds, 1)
        vc.setMediaGroupKind(groupID: BlockID("c"), kind: .slideshow); vc.layoutSubtreeIfNeeded()
        XCTAssertEqual(builds, 2)
        let sg = vc.boxes[0] as! MediaGroupBlockBox
        XCTAssertEqual(sg.mediaControlsKind, .slider)
        XCTAssertEqual(sg.mediaTileFrames(), [sg.mediaAreaFrame])
        sg.hostHeight = 600
        XCTAssertEqual(sg.mediaAreaHeight, CanvasMetrics.maxMediaHeight, accuracy: 0.5)
        vc.removeMediaBlock(id: BlockID("c")); vc.layoutSubtreeIfNeeded()
        XCTAssertNil(vc.mediaControlsViews["c"])

        let vv = modelCanvas([.media(MediaBlock(id: BlockID("v"), kind: .video, mediaID: "asset"))], width: 320)
        let vb = try XCTUnwrap(vv.boxes[0] as? MediaBlockBox)
        XCTAssertEqual(vb.mediaAreaFrame.minX, vb.frame.minX - CanvasMetrics.pageMargin, accuracy: 0.5)
        XCTAssertEqual(vb.mediaAreaFrame.width, vb.layoutWidth + CanvasMetrics.pageMargin * 2, accuracy: 0.5)
        XCTAssertEqual(vb.mediaTileFrames(), [vb.mediaAreaFrame])
        vb.hostHeight = 500; XCTAssertEqual(vb.mediaAreaHeight, CanvasMetrics.maxMediaHeight, accuracy: 0.5)
        vb.hostHeight = 120; XCTAssertEqual(vb.mediaAreaHeight, 120, accuracy: 0.5)
        var heights: [CGFloat] = []
        vv.mediaControlsProvider = hostedControls { heights.append($0.areaSize.height); return NSView() }
        for h in [CGFloat(80.1), 80.8, 81.0] {
            vb.hostHeight = h; vv.syncMediaControlsViews()
            XCTAssertEqual(vv.mediaControlsViews["v"]?.view.frame.height, h)
        }
        XCTAssertEqual(heights, [80.1, 81.0])

        let vf = modelCanvas([.media(MediaBlock(id: BlockID("f"), kind: .file, mediaID: "m"))])
        vf.mediaControlsProvider = hostedControls { _ in NSView() }; vf.layoutSubtreeIfNeeded()
        XCTAssertNil(vf.mediaControlsViews["f"])
    }
    #endif
}
