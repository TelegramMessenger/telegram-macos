import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class EditVideoCropFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "1. Opens on the still in the editor's current orientation and crop (degrees, mirrored, crop passed by the video editor; nil crop selects the whole still); a modal without a header over a clear, undimmed, blurred window (isVisualEffectBackground), analytics media_editor.video.crop: testOpensWithTheEditorsOrientationAndCrop",
        "2. The still is aspect-fitted (floored) into the window minus 48 x minus 129 and centred; the box is the crop times the fitted still; SelectionRectView draws black 0.8 outside the highlighted rect (max(1, x), max(1, y), min(w, W - 2), min(h, H - 2)), a 1 pt white border centred on it and four 20 pt corners of 2 pt white bars 2 pt outside it: testBoxGeometryFollowsSelectionRectView",
        "3. Rotate (button and Cmd+R, which the session forwards as handle(\"rotate\")): degrees +90, or -90 when mirrored, wrapped to (-180, 180]; the crop turns to (y, 1 - x - w, h, w) and is placed in the re-fitted still; the aspect lock resets to none: testRotateTurnsOrientationAndCropAndResetsAspect",
        "4. Mirror: toggles mirrored, the crop flips to (1 - x - w, y, w, h), the aspect lock stays and re-locks the box; the flip icon is accent while mirrored: testMirrorFlipsCropAndKeepsAspect",
        "5. Aspect: with a lock set, a tap clears it without a menu; without one it opens the menu of SelectionRectDimensions.all (Original, Square, 2x3, 3x5, 3x4, 4x5, 5x7, 9x16, 16x9), and a pick re-centres the box at h = w x ratio, capped at the still's height (w = H / ratio); the aspect icon is accent while locked: testAspectMenuLocksAndTapClears",
        "6. Reset: orientation up, the whole still, no aspect lock: testResetClearsEverything",
        "7. Dragging inside the box moves it by the ceil'd pointer delta from the mouse-down point, keeping its size, clamped inside the still; a drag that starts outside the box and its corners does nothing; release ends the drag: testDragInsideMovesTheBoxClampedToTheStill",
        "8. Dragging a corner (20 pt zones around the highlighted corners, tried TL, TR, BL, BR before the inside) moves that corner to the ceil'd pointer clamped to the still, from the current box with the opposite edges fixed; the box keeps the 40 pt minimum, and a corner dragged past the opposite edge flips the box as SelectionRectView's standardized rect does: testCornerDragResizesWithTheMinimumAndFlip",
        "9. With an aspect lock a corner drag keeps h = w x ratio anchored at the opposite edge (top corners keep the bottom edge) and a move keeps it centred, re-applied until it settles: testLockedCornerDragKeepsTheRatio",
        "10. A double click inside the box selects the whole still (with a lock, the largest locked box, centred, or anchored at the corner the click is on); outside the box it does nothing: testDoubleClickInsideSelectsTheWholeStill",
        "11. The box reports the normalized selection, nil when it covers the whole still; rotate, mirror, aspect and done use it: testDragInsideMovesTheBoxClampedToTheStill, testDoubleClickInsideSelectsTheWholeStill",
        "12. When the window resizes the still is re-fitted and the box follows the normalized selection: testResizeRefitsTheBoxFromTheSelection",
        "13. Done (button and Return through meta returnKey) reports (orientation, crop or nil) once and closes; a second Done does nothing: testDoneReportsOrientationAndSelectionOnce",
        "14. Cancel closes without reporting, once; Escape closes the modal without reporting (no close handler, the modal's default): testCancelAndEscapeCloseWithoutResult",
        "15. The crop box needs no Swift capability: the screen imports only ui, and the old videoCrop library is gone: testNoHostCapability",
        "16. Legacy bug not copied: when the lock and the 40 pt minimum disagree (a locked height under 40 pt), legacy's re-apply loop slides the box down one step per pass until it hangs below the still; Loom widens the box to 40 / ratio so both hold: testLockUnderTheMinimumWidensTheBox",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("ImageCanvasUI/Sources/ImageCanvasUI/Loom/media.video_crop.loom"), encoding: .utf8)
    }

    private static func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Value {
        .record(["x": .double(x), "y": .double(y), "w": .double(w), "h": .double(h)])
    }

    private final class Harness {
        var calls: [String] = []
        var menuItems: [Value] = []
        var pendingMenu: ((Value) -> Void)?
        var results: [Value] = []
        let document: Document
        let runtime: LoomRuntime

        init(_ test: EditVideoCropFlowTests, state: [String: Value] = [:]) throws {
            let libraries = LoomTelegramLibraries.registry()
            var box: Harness?
            libraries.implementAction("ui.menu") { args, call in
                let event = args[0].text
                if case let .list(items) = args[1] { box?.menuItems = items }
                box?.calls.append("ui.menu:\(event)")
                box?.pendingMenu = { value in call.send(event, [value]) }
            }
            libraries.implementAction("ui.done") { args, _ in
                let value = args.first ?? .null
                box?.results.append(value)
                box?.calls.append("ui.done:\(Harness.describe(value))")
            }
            document = try LoomCompiler.compile(try test.source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            var initial: [String: Value] = ["width": .int(720), "height": .int(600), "stillWidth": .int(640), "stillHeight": .int(360)]
            initial.merge(state) { $1 }
            runtime = LoomRuntime(document: document, initialState: initial, libraries: libraries, trust: .app)
            box = self
            runtime.activateSources()
            _ = runtime.flush()
        }

        static func describe(_ value: Value) -> String {
            switch value {
            case .null:
                return "nil"
            case let .record(r):
                if let x = r["x"]?.asDouble, let y = r["y"]?.asDouble, let w = r["w"]?.asDouble, let h = r["h"]?.asDouble {
                    return String(format: "[%.2f,%.2f,%.2f,%.2f]", x, y, w, h)
                }
                let crop = r["crop"].map { describe($0) } ?? "nil"
                return "\(r["degrees"]?.asInt ?? -999):\(r["mirrored"]?.isTruthy ?? false):\(crop)"
            default:
                return value.text
            }
        }

        static func points(_ value: Value?) -> String {
            guard case let .record(r)? = value, let x = r["x"]?.asDouble, let y = r["y"]?.asDouble, let w = r["w"]?.asDouble, let h = r["h"]?.asDouble else { return "nil" }
            return String(format: "%g,%g,%g,%g", x, y, w, h)
        }

        func find(_ id: String) -> Element? {
            var found: Element?
            func walk(_ e: Element) {
                if found != nil { return }
                if e.style.id == id { found = e; return }
                e.children.forEach(walk)
            }
            walk(runtime.root)
            return found
        }

        func images(in id: String) -> [String] {
            var out: [String] = []
            func walk(_ e: Element) {
                if !e.style.image.isEmpty { out.append(e.style.image) }
                e.children.forEach(walk)
            }
            find(id).map(walk)
            return out
        }

        func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
            guard let el = find(id), let action = el.style.onTap else {
                XCTFail("no tappable \(id)", file: file, line: line)
                return
            }
            runtime.perform(action: action, on: el)
            _ = runtime.flush()
        }

        func drag(from x: Double, _ y: Double, by moves: [(Double, Double)], file: StaticString = #filePath, line: UInt = #line) {
            guard let el = find("crop-box"), let action = el.style.onDrag else {
                XCTFail("crop-box has no onDrag", file: file, line: line)
                return
            }
            for (dx, dy) in moves {
                runtime.perform(action: action, on: el, arguments: [.double(dx), .double(dy), .bool(false), .double(x), .double(y)])
                _ = runtime.flush()
            }
            let last = moves.last ?? (0, 0)
            runtime.perform(action: action, on: el, arguments: [.double(last.0), .double(last.1), .bool(true), .double(x), .double(y)])
            _ = runtime.flush()
        }

        func doubleClick(_ x: Double, _ y: Double, file: StaticString = #filePath, line: UInt = #line) {
            guard let el = find("crop-box"), let action = el.style.onDoubleTap else {
                XCTFail("crop-box has no onDoubleTap", file: file, line: line)
                return
            }
            runtime.perform(action: action, on: el, arguments: [.double(x), .double(y)])
            _ = runtime.flush()
        }

        func send(_ name: String, _ args: [Value] = []) {
            _ = runtime.handle(name, args)
            _ = runtime.flush()
        }

        func pick(_ value: Value) {
            pendingMenu?(value)
            var drained = false
            DispatchQueue.main.async { drained = true }
            while !drained {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
            }
            _ = runtime.flush()
        }

        func state(_ name: String) -> Value { runtime.value(of: name) ?? .null }

        var box: String {
            guard case let .record(b) = state("box") else { return "nil" }
            return Harness.points(b["r"])
        }

        var selection: String { Harness.describe(state("selection")) }
    }

    func testOpensWithTheEditorsOrientationAndCrop() throws {
        XCTAssertEqual(Self.legacyBehaviour.count, 16)
        let h = try Harness(self, state: ["degrees": .int(-90), "mirrored": .bool(true), "selection": Self.rect(0.1, 0.2, 0.3, 0.4)])
        XCTAssertEqual(h.state("degrees").asInt, -90)
        XCTAssertTrue(h.state("mirrored").isTruthy)
        XCTAssertEqual(h.selection, "[0.10,0.20,0.30,0.40]")
        XCTAssertEqual(h.state("aspect").text, "none")
        XCTAssertEqual(h.images(in: "crop-area").first, "videoCrop:still:-90:1")
        for id in ["reset", "cancel", "done", "rotate", "mirror", "aspect"] {
            XCTAssertNotNil(h.find(id)?.style.onTap, id)
        }
        XCTAssertNotNil(h.find("crop-box")?.style.onDrag)
        XCTAssertNotNil(h.find("crop-box")?.style.onDoubleTap)
        XCTAssertEqual(h.images(in: "mirror"), ["canvas:videoFlip:on"])
        XCTAssertEqual(h.images(in: "aspect"), ["canvas:videoAspect"])
        XCTAssertEqual(h.images(in: "rotate"), ["canvas:videoRotate"])
        XCTAssertEqual(h.images(in: "cancel"), ["canvas:close"])
        XCTAssertEqual(h.images(in: "done"), ["canvas:check"])
        XCTAssertEqual(h.document.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(h.document.meta["header"], .bool(false))
        XCTAssertEqual(h.document.meta["backdrop"]?.asString, "blur")
        XCTAssertEqual(h.document.meta["modalBackground"]?.asString, "clear")
        XCTAssertEqual(h.document.meta["background"]?.asString, "clear")
        XCTAssertEqual(h.document.meta["analytics"]?.asString, "media_editor.video.crop")
        XCTAssertEqual(h.document.meta["returnKey"]?.asString, "done")
        XCTAssertEqual(h.document.meta["widthState"]?.asString, "width")
        XCTAssertEqual(h.document.meta["heightState"]?.asString, "height")
        XCTAssertTrue(h.calls.isEmpty)

        let whole = try Harness(self)
        XCTAssertEqual(whole.state("degrees").asInt, 0)
        XCTAssertFalse(whole.state("mirrored").isTruthy)
        XCTAssertEqual(whole.state("selection"), .null)
        XCTAssertEqual(whole.images(in: "mirror"), ["canvas:videoFlip"])
        XCTAssertEqual(whole.images(in: "crop-area").first, "videoCrop:still:0:0")
    }

    func testBoxGeometryFollowsSelectionRectView() throws {
        let h = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        let box = try XCTUnwrap(h.find("crop-box"))
        XCTAssertEqual(box.style.width, 672)
        XCTAssertEqual(box.style.height, 378)
        let border = try XCTUnwrap(h.find("crop-border"))
        XCTAssertEqual(border.style.offsetX, 167.5)
        XCTAssertEqual(border.style.offsetY, 94)
        XCTAssertEqual(border.style.width, 337)
        XCTAssertEqual(border.style.height, 190)
        XCTAssertEqual(border.children.count, 4, "four 1 pt white lines")

        let whole = try Harness(self)
        let wholeBorder = try XCTUnwrap(whole.find("crop-border"))
        XCTAssertEqual(wholeBorder.style.offsetX, 0.5, "the highlighted rect starts at 1 pt")
        XCTAssertEqual(wholeBorder.style.width, 671, "and is W - 2 wide")
        XCTAssertEqual(wholeBorder.style.height, 377)
    }

    func testRotateTurnsOrientationAndCropAndResetsAspect() throws {
        let h = try Harness(self, state: ["selection": Self.rect(0.1, 0.2, 0.3, 0.4)])
        h.tap("aspect")
        h.pick(.string("square"))
        XCTAssertEqual(h.state("aspect").text, "square")

        let free = try Harness(self, state: ["selection": Self.rect(0.1, 0.2, 0.3, 0.4)])
        free.tap("rotate")
        XCTAssertEqual(free.state("degrees").asInt, 90)
        XCTAssertEqual(free.selection, "[0.20,0.60,0.40,0.30]")
        XCTAssertEqual(free.box, "52.8,282.6,105.6,141.3")
        XCTAssertEqual(free.images(in: "crop-area").first, "videoCrop:still:90:0")
        XCTAssertEqual(free.find("crop-box")?.style.width, 264)
        XCTAssertEqual(free.find("crop-box")?.style.height, 471)

        h.tap("rotate")
        XCTAssertEqual(h.state("aspect").text, "none")
        XCTAssertEqual(h.state("degrees").asInt, 90)
        h.send("rotate")
        h.send("rotate")
        XCTAssertEqual(h.state("degrees").asInt, -90)
        h.send("rotate")
        XCTAssertEqual(h.state("degrees").asInt, 0)

        let mirrored = try Harness(self, state: ["degrees": .int(-90), "mirrored": .bool(true)])
        mirrored.tap("rotate")
        XCTAssertEqual(mirrored.state("degrees").asInt, 180)
        XCTAssertEqual(mirrored.state("selection"), .null)
        mirrored.tap("rotate")
        XCTAssertEqual(mirrored.state("degrees").asInt, 90)
    }

    func testMirrorFlipsCropAndKeepsAspect() throws {
        let h = try Harness(self, state: ["selection": Self.rect(0.1, 0.2, 0.3, 0.4)])
        h.tap("mirror")
        XCTAssertTrue(h.state("mirrored").isTruthy)
        XCTAssertEqual(h.selection, "[0.60,0.20,0.30,0.40]")
        XCTAssertEqual(h.images(in: "mirror"), ["canvas:videoFlip:on"])
        XCTAssertEqual(h.images(in: "crop-area").first, "videoCrop:still:0:1")
        h.tap("mirror")
        XCTAssertEqual(h.selection, "[0.10,0.20,0.30,0.40]")
        XCTAssertEqual(h.images(in: "mirror"), ["canvas:videoFlip"])

        h.tap("aspect")
        h.pick(.string("square"))
        XCTAssertEqual(h.box, "67.2,50.4,201.6,201.6")
        h.tap("mirror")
        XCTAssertEqual(h.state("aspect").text, "square")
        XCTAssertEqual(h.box, "403.2,50.4,201.6,201.6")
    }

    func testAspectMenuLocksAndTapClears() throws {
        let h = try Harness(self)
        h.tap("aspect")
        XCTAssertEqual(h.calls, ["ui.menu:aspectPicked"])
        let ids = h.menuItems.compactMap { item -> String? in
            if case let .record(r) = item { return r["id"]?.text }
            return nil
        }
        XCTAssertEqual(ids, ["original", "square", "2x3", "3x5", "3x4", "4x5", "5x7", "9x16", "16x9"])
        let titles = h.menuItems.compactMap { item -> String? in
            if case let .record(r) = item { return r["title"]?.text }
            return nil
        }
        XCTAssertEqual(Array(titles.dropFirst(2)), ["2x3", "3x5", "3x4", "4x5", "5x7", "9x16", "16x9"])
        h.pick(.string("square"))
        XCTAssertEqual(h.state("aspect").text, "square")
        XCTAssertEqual(h.box, "147,0,378,378", "w x 1 exceeds the still's height, so h = H and w = H, centred")
        XCTAssertEqual(h.images(in: "aspect"), ["canvas:videoAspect:on"])

        h.calls.removeAll()
        h.tap("aspect")
        XCTAssertTrue(h.calls.isEmpty, "a lock clears without a menu")
        XCTAssertEqual(h.state("aspect").text, "none")
        XCTAssertEqual(h.box, "147,0,378,378")
        XCTAssertEqual(h.images(in: "aspect"), ["canvas:videoAspect"])

        let tall = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        tall.tap("aspect")
        tall.pick(.string("9x16"))
        XCTAssertEqual(tall.box, "229.688,0,212.625,378", "16 / 9 x 336 = 597 is capped at 378, w = 378 / (16 / 9)")
        let original = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.25)])
        original.tap("aspect")
        original.pick(.string("original"))
        XCTAssertEqual(original.box, "168,47.25,336,189")
    }

    func testResetClearsEverything() throws {
        let h = try Harness(self, state: ["degrees": .int(90), "mirrored": .bool(true), "selection": Self.rect(0.1, 0.2, 0.3, 0.4)])
        h.tap("aspect")
        h.pick(.string("original"))
        h.tap("reset")
        XCTAssertEqual(h.state("degrees").asInt, 0)
        XCTAssertFalse(h.state("mirrored").isTruthy)
        XCTAssertEqual(h.state("selection"), .null)
        XCTAssertEqual(h.state("aspect").text, "none")
        XCTAssertEqual(h.box, "0,0,672,378")
    }

    func testDragInsideMovesTheBoxClampedToTheStill() throws {
        let h = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        h.drag(from: 300, 200, by: [(10, 5), (50.4, -20.2)])
        XCTAssertEqual(h.box, "219,74.5,336,189")
        XCTAssertEqual(h.selection, String(format: "[%.2f,%.2f,0.50,0.50]", 219.0 / 672.0, 74.5 / 378.0))
        XCTAssertEqual(h.state("drag"), .null, "release ends the drag")

        h.drag(from: 300, 200, by: [(1000, 1000)])
        XCTAssertEqual(h.box, "336,189,336,189")
        h.drag(from: 400, 300, by: [(-1000, -1000)])
        XCTAssertEqual(h.box, "0,0,336,189")

        h.drag(from: 600, 300, by: [(-100, -100)])
        XCTAssertEqual(h.box, "0,0,336,189", "a drag outside the box and its corners does nothing")

        let whole = try Harness(self, state: ["selection": Self.rect(0.1, 0.1, 0.5, 0.5)])
        whole.drag(from: 100, 100, by: [(-500, -500)])
        whole.doubleClick(100, 100)
        XCTAssertEqual(whole.state("selection"), .null, "the whole still reports nil")
        whole.send("done")
        XCTAssertEqual(whole.calls, ["ui.done:0:false:nil"])
    }

    func testCornerDragResizesWithTheMinimumAndFlip() throws {
        let h = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        h.drag(from: 170, 100, by: [(30.3, 20.6)])
        XCTAssertEqual(h.box, "201,121,303,162.5", "top-left follows the ceil'd pointer, bottom-right stays")

        let small = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        small.drag(from: 170, 100, by: [(330, 180)])
        XCTAssertEqual(small.box, "500,280,40,40", "the 40 pt minimum")

        let flip = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        flip.drag(from: 170, 100, by: [(430, 0)])
        XCTAssertEqual(flip.box, "504,100,96,183.5", "past the right edge the rect flips")

        let tr = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        tr.drag(from: 500, 96, by: [(100, -200)])
        XCTAssertEqual(tr.box, "168,0,432,283.5", "top-right, pointer clamped to the still's top")
        let bl = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        bl.drag(from: 170, 280, by: [(-200, 200)])
        XCTAssertEqual(bl.box, "0,94.5,504,283.5", "bottom-left, pointer clamped to the still")
        let br = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        br.drag(from: 500, 280, by: [(-100.5, -80.2)])
        XCTAssertEqual(br.box, "168,94.5,232,105.5")
    }

    func testSideEdgeDragResizesFreeformFromFullStillAndLocked() throws {
        let full = try Harness(self)
        XCTAssertEqual(full.box, "nil")
        full.drag(from: 4, 189, by: [(100, 0)])
        XCTAssertEqual(full.box, "104,0,568,378")
        full.drag(from: 668, 189, by: [(-80, 0)])
        XCTAssertEqual(full.box, "104,0,484,378")
        full.drag(from: 340, 4, by: [(0, 60)])
        XCTAssertEqual(full.box, "104,64,484,314")
        full.drag(from: 340, 374, by: [(0, -50)])
        XCTAssertEqual(full.box, "104,64,484,260")

        let locked = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        locked.tap("aspect")
        locked.pick(.string("square"))
        XCTAssertEqual(locked.box, "168,21,336,336")
        locked.drag(from: 500, 189, by: [(-100, 0)])
        XCTAssertEqual(locked.box, "168,73,232,232")
        locked.drag(from: 284, 77, by: [(0, 40)])
        XCTAssertEqual(locked.box, "190,117,188,188")
    }

    func testLockedCornerDragKeepsTheRatio() throws {
        let h = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        h.tap("aspect")
        h.pick(.string("square"))
        XCTAssertEqual(h.box, "168,21,336,336")
        h.drag(from: 490, 345, by: [(-40, -45)])
        XCTAssertEqual(h.box, "168,21,282,282", "bottom-right: h = w")
        h.drag(from: 170, 25, by: [(80, 75)])
        XCTAssertEqual(h.box, "250,103,200,200", "top-left keeps the bottom edge")
        h.drag(from: 300, 150, by: [(1000, 0)])
        XCTAssertEqual(h.box, "472,103,200,200", "a move keeps the ratio")
    }

    func testDoubleClickInsideSelectsTheWholeStill() throws {
        let h = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        h.doubleClick(5, 5)
        XCTAssertEqual(h.selection, "[0.25,0.25,0.50,0.50]", "outside the box nothing happens")
        h.doubleClick(300, 200)
        XCTAssertEqual(h.state("selection"), .null)
        XCTAssertEqual(h.box, "0,0,672,378")

        let locked = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        locked.tap("aspect")
        locked.pick(.string("square"))
        locked.doubleClick(300, 200)
        XCTAssertEqual(locked.box, "147,0,378,378")

        let corner = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        corner.tap("aspect")
        corner.pick(.string("square"))
        XCTAssertEqual(corner.box, "168,21,336,336")
        corner.doubleClick(170, 25)
        XCTAssertEqual(corner.box, "0,0,378,378", "a click on the top-left corner anchors the locked box there")
    }

    func testLockUnderTheMinimumWidensTheBox() throws {
        let h = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 60.0 / 672.0, 0.2)])
        h.tap("aspect")
        h.pick(.string("16x9"))
        XCTAssertEqual(h.box, "168,112.3,71.1111,40")
        h.drag(from: 190, 130, by: [(10, 10)])
        XCTAssertEqual(h.box, "178,122.3,71.1111,40")
    }

    func testResizeRefitsTheBoxFromTheSelection() throws {
        let h = try Harness(self, state: ["selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        h.drag(from: 300, 200, by: [(10, 10)])
        XCTAssertEqual(h.box, "178,104.5,336,189")
        h.runtime.set("width", .int(1008))
        h.runtime.set("height", .int(696))
        _ = h.runtime.flush()
        let box = try XCTUnwrap(h.find("crop-box"))
        XCTAssertEqual(box.style.width, 960)
        XCTAssertEqual(box.style.height, 540)
        let border = try XCTUnwrap(h.find("crop-border"))
        XCTAssertEqual(border.style.offsetX, 178.0 / 672.0 * 960 - 0.5, accuracy: 0.0001)
        XCTAssertEqual(border.style.width ?? 0, 481, accuracy: 0.0001)
        h.drag(from: 300, 200, by: [(10, 10)])
        XCTAssertEqual(h.selection, String(format: "[%.2f,%.2f,0.50,0.50]", (178.0 / 672.0 * 960 + 10) / 960, (104.5 / 378.0 * 540 + 10) / 540))
    }

    func testDoneReportsOrientationAndSelectionOnce() throws {
        let h = try Harness(self, state: ["degrees": .int(90), "mirrored": .bool(false), "selection": Self.rect(0.25, 0.25, 0.5, 0.5)])
        XCTAssertEqual(h.selection, "[0.25,0.25,0.50,0.50]")
        h.tap("done")
        XCTAssertEqual(h.calls, ["ui.done:90:false:[0.25,0.25,0.50,0.50]"])
        h.tap("done")
        h.send("done")
        h.tap("cancel")
        XCTAssertEqual(h.results.count, 1)
    }

    func testCancelAndEscapeCloseWithoutResult() throws {
        let h = try Harness(self, state: ["selection": Self.rect(0.1, 0.1, 0.5, 0.5)])
        h.tap("cancel")
        XCTAssertEqual(h.calls, ["ui.done:nil"])
        h.tap("cancel")
        h.tap("done")
        XCTAssertEqual(h.results, [.null])
        let fresh = try Harness(self)
        XCTAssertFalse(fresh.runtime.handle("close", []))
        XCTAssertTrue(fresh.results.isEmpty)
    }

    func testNoHostCapability() throws {
        let source = try source()
        XCTAssertFalse(source.contains("import videoCrop"))
        XCTAssertFalse(source.contains("Media("))
        XCTAssertNil(LoomTelegramLibraries.registry().function("videoCrop.apply"))
    }
}
