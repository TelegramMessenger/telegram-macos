import LoomAppKit
import AppKit
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class CanvasMediaGroupTests: AppKitTestCase {
    private static let stackedMosaic: ([String], CGFloat) -> [CGRect] = { ids, w in
        ids.enumerated().map { i, _ in CGRect(x: 0, y: CGFloat(i) * 100, width: w, height: 100) }
    }

    private func seeded(mosaic: (([String], CGFloat) -> [CGRect])? = stackedMosaic) -> DocumentCanvasSession {
        let v = makeCanvas([para("p", "hi")], width: 400, host: true)
        if let m = mosaic { v.mediaGroupMosaic = m }
        v.setCaret(global: v.boxes[0].textStart + v.boxes[0].textLength)
        return v
    }

    private func groups(_ v: DocumentCanvasSession) -> [MediaGroupBlockBox] { v.boxes.compactMap { $0 as? MediaGroupBlockBox } }

    func test_collageCreationMosaicCapsCaptionOutgoingAndConversion() throws {
        XCTAssertEqual(MediaGroupBlock(id: BlockID("g"), mediaIDs: (0..<15).map { "m\($0)" }).mediaIDs.count, 10)

        let vNoM = seeded(mosaic: nil)
        vNoM.insertMediaGroup(kind: .collage, mediaIDs: ["a", "b"])
        XCTAssertEqual(groups(vNoM).first?.mediaAreaHeight ?? 0, MediaGroupBlockBox.placeholderHeight, accuracy: 0.5)

        let v = seeded()
        v.insertMediaGroup(kind: .collage, mediaIDs: ["a", "b", "c"])
        let g = try XCTUnwrap(groups(v).first)
        XCTAssertTrue((g.kind, g.mediaIDs) == (.collage, ["a", "b", "c"]))
        XCTAssertEqual(g.mediaAreaHeight, 300, accuracy: 0.5)
        XCTAssertTrue(v.placeholderDraws().map(\.text).contains("Add caption…"))

        v.commitText("hey")
        v.addMediaToGroup(groupID: g.id, mediaIDs: (0..<15).map { "x\($0)" })
        XCTAssertEqual(groups(v).first?.mediaIDs.count, 10)
        v.setMediaGroupKind(groupID: g.id, kind: .slideshow)
        XCTAssertEqual(groups(v).first?.kind, .slideshow)
        guard case let .mediaGroup(kind, ids, cap, _)? = v.outgoingBlocks().first(where: { if case .mediaGroup = $0 { return true }; return false }) else { return XCTFail() }
        XCTAssertTrue((kind, ids.count, cap.map(\.text).joined()) == ("slideshow", 10, "hey"))

        let vs = seeded()
        vs.mediaGroupSliderUpdateProvider = hostedSlider { _, _, w, _ in NSView(frame: CGRect(x: 0, y: 0, width: w, height: 250)) }
        vs.insertMediaGroup(kind: .slideshow, mediaIDs: ["a", "b", "c"]); vs.layoutSubtreeIfNeeded()
        XCTAssertEqual(groups(vs).first?.hostHeight ?? 0, 250, accuracy: 0.5)

        let vc = seeded()
        vc.insertMediaBlock(kind: .file, mediaID: "solo")
        let mediaID = try XCTUnwrap(vc.boxes.compactMap { ($0 as? MediaBlockBox)?.id }.first)
        vc.convertMediaToGroup(blockID: mediaID, kind: .collage, addingMediaIDs: ["extra1", "extra2"])
        XCTAssertEqual(groups(vc).first?.mediaIDs, ["solo", "extra1", "extra2"])
        XCTAssertTrue(vc.boxes.compactMap { $0 as? MediaBlockBox }.isEmpty)

        let vr = DocumentCanvasSession()
        let rid = BlockID("slider-round-trip")
        vr.setModelBlocks([.mediaGroup(MediaGroupBlock(id: rid, kind: .collage, mediaIDs: ["a", "b"], spoilers: [true, false]))], width: 320)
        for k in [MediaGroupKind.slideshow, .collage, .slideshow] {
            vr.setMediaGroupKind(groupID: rid, kind: k)
            guard case let .mediaGroup(ak, aids, _, sp)? = vr.outgoingBlocks().first else { return XCTFail() }
            XCTAssertEqual(ak, k.rawValue); XCTAssertEqual(aids, ["a", "b"]); XCTAssertEqual(sp, [true, false])
        }
    }

    func test_tileSelectionDeletionContextMenuAndMediaIDLookup() throws {
        let v = seeded()
        v.insertMediaGroup(kind: .collage, mediaIDs: ["a", "b", "c"]); v.layoutSubtreeIfNeeded()
        let g = try XCTUnwrap(groups(v).first)
        XCTAssertEqual(v.mediaID(forBlock: g.id, tileIndex: 0), "a")
        XCTAssertEqual(v.mediaID(forBlock: g.id, tileIndex: 2), "c")
        XCTAssertNil(v.mediaID(forBlock: g.id, tileIndex: 5))
        XCTAssertNil(v.mediaID(forBlock: BlockID("nonexistent"), tileIndex: 0))
        let ctx = v.mediaContext(atCanvasPoint: CGPoint(x: g.frame.midX, y: g.frame.minY + 5))
        XCTAssertTrue((ctx?.kind, ctx?.blockID) == ("collage", g.id.rawValue))

        v.selectCollageTile(group: g.id, index: 1); XCTAssertEqual(v.selectedCollageTile?.index, 1)
        v.selectCollageTile(group: g.id, index: 1); XCTAssertNil(v.selectedCollageTile)
        v.selectCollageTile(group: g.id, index: 0)
        v.setCaret(global: v.boxes[0].textStart); v.commitText("x")
        XCTAssertNil(v.selectedCollageTile)

        v.selectCollageTile(group: g.id, index: 1); v.performDeleteBackward()
        XCTAssertEqual(groups(v).first?.mediaIDs, ["a", "c"])
        v.removeCollageTile(group: g.id, index: 0); v.removeCollageTile(group: g.id, index: 0)
        XCTAssertTrue(groups(v).isEmpty)

        let vDel = seeded(); vDel.insertMediaGroup(kind: .collage, mediaIDs: ["only"])
        vDel.setCaret(global: groups(vDel)[0].textStart); vDel.performDeleteBackward()
        XCTAssertTrue(groups(vDel).isEmpty)

        let vm = seeded()
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                     windowNumber: vm.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        var kinds: [String] = []
        vm.menuPresenter = { if case let .record(f) = $0.facts { kinds.append(f["kind"]?.asString ?? "") } }
        vm.contextMenuRequested = { _, _, _, _ in true }; vm.presentContextMenu(for: event); XCTAssertEqual(kinds, [])
        vm.contextMenuRequested = { _, _, _, _ in false }; vm.presentContextMenu(for: event); XCTAssertEqual(kinds, ["edit"])
    }

    func test_shiftEnterInCollageCaption_exitsIntoNewParagraph() {
        let v = seeded()
        v.insertMediaGroup(kind: .collage, mediaIDs: ["a"])
        let before = v.boxes.count
        pressReturn(v, shift: true)
        XCTAssertEqual(v.boxes.count, before + 1)
        guard let g = groups(v).first, let gi = v.boxes.firstIndex(where: { $0.id == g.id }) else { return XCTFail() }
        XCTAssertTrue(v.boxes[gi + 1] is BlockBox)
        XCTAssertEqual(v.head, v.boxes[gi + 1].textStart)
    }
}
