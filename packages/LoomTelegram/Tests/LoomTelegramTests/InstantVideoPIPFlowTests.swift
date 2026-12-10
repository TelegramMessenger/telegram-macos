import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class InstantVideoPIPFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "1. Appears sliding in from outside the window edge of its corner (top right first) to 20 pt from the side, 130 pt from the top or 100 pt from the bottom; a bubble already placed only slides to the corner: testShowSlidesInFromOutsideToTheCorner",
        "2. Hides by sliding back outside the edge of its current corner, animated or at once; the host then removes it unless it was shown again: testHideSlidesOutOfTheCurrentCorner",
        "3. A click without movement toggles play and pause: testClickPlaysOrPauses",
        "4. Dragging moves the bubble with the pointer and fades it at once by how far it hangs over the left or right edge (1 - overflow / 200): testDragMovesAndFadesAtTheEdges",
        "5. Releasing below 0.5 opacity stops the player (notifyCompleteQueue + cleanup); otherwise it snaps to the corner nearest its centre, which later shows and hides use; the opacity returns to 1, animated; play/pause and stop run on the next main-queue turn (library), outside the handler: testReleaseStopsOrSnapsToTheNearestCorner",
        "6. The ring follows the player: impossible-fetching with the progress while playing, the same forced while paused, none otherwise: testRingFollowsThePlayer",
        "7. Library side (Swift, ChatUI InstantVideoPIP, not in this test): show/hide from the chat table scroll, the root navigation and the audio player (the playing round video fully visible in the chat, a collapsed transcription counting as hidden), scrolling to the next round video when the queue moves on while hidden, the GIF player on the audio player's timebase, the window mouse handlers that feed pointerDown/Drag/Up",
        "8. The capability is app-only: testCapabilitiesRequireAppTrust",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.instant_video_pip.loom"), encoding: .utf8)
    }

    private final class Harness {
        var calls: [String] = []
        var pushRing: ((Value) -> Void)?
        let runtime: LoomRuntime

        init(_ test: InstantVideoPIPFlowTests) throws {
            let libraries = LoomTelegramLibraries.registry()
            var box: Harness?
            libraries.implementSource("videoPip.ring") { _, _, update in
                box?.pushRing = update
                update(.null)
                return {}
            }
            libraries.implementAction("videoPip.place") { args, _ in
                box?.calls.append(String(format: "place:%.0f:%.0f:%@", args[0].asDouble ?? -1, args[1].asDouble ?? -1, args[2].isTruthy ? "animated" : "now"))
            }
            libraries.implementAction("videoPip.slideOut") { args, _ in
                box?.calls.append(String(format: "slideOut:%.0f:%.0f:%@", args[0].asDouble ?? -1, args[1].asDouble ?? -1, args[2].isTruthy ? "animated" : "now"))
            }
            libraries.implementAction("videoPip.fade") { args, _ in
                box?.calls.append(String(format: "fade:%.2f:%@", args[0].asDouble ?? -1, args[1].isTruthy ? "animated" : "now"))
            }
            libraries.implementAction("videoPip.playOrPause") { _, _ in
                box?.calls.append("playOrPause")
            }
            libraries.implementAction("videoPip.stop") { _, _ in
                box?.calls.append("stop")
            }
            let doc = try LoomCompiler.compile(try test.source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            box = self
            runtime.activateSources()
            _ = runtime.flush()
        }

        func send(_ name: String, _ args: [Double]) {
            _ = runtime.handle(name, args.map { .double($0) })
            _ = runtime.flush()
        }

        func show(placed: Bool, animated: Bool = true) {
            _ = runtime.handle("show", [.double(1000), .double(800), .bool(placed), .bool(animated)])
            _ = runtime.flush()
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

        var opacity: Double { runtime.value(of: "opacity")?.asDouble ?? -1 }
        var corner: String { runtime.value(of: "corner")?.text ?? "" }
    }

    func testShowSlidesInFromOutsideToTheCorner() throws {
        XCTAssertEqual(Self.legacyBehaviour.count, 8)
        let h = try Harness(self)
        h.show(placed: false)
        XCTAssertEqual(h.calls, ["place:1000:470:now", "place:780:470:animated"])
        h.calls.removeAll()
        h.show(placed: true, animated: false)
        XCTAssertEqual(h.calls, ["place:780:470:now"])
        XCTAssertEqual(h.find("video")?.style.image.hasPrefix("videoPip:video:"), true)
    }

    func testHideSlidesOutOfTheCurrentCorner() throws {
        let h = try Harness(self)
        _ = h.runtime.handle("hide", [.double(1000), .double(800), .bool(true)])
        _ = h.runtime.flush()
        XCTAssertEqual(h.calls, ["slideOut:1000:470:animated"])
        h.send("pointerDown", [780, 470])
        h.send("pointerDrag", [-500, -300, 1000, 800])
        h.send("pointerUp", [280, 170, 1000, 800])
        XCTAssertEqual(h.corner, "bottomLeft")
        h.calls.removeAll()
        _ = h.runtime.handle("hide", [.double(1000), .double(800), .bool(false)])
        _ = h.runtime.flush()
        XCTAssertEqual(h.calls, ["slideOut:-200:100:now"])
        h.calls.removeAll()
        h.show(placed: false)
        XCTAssertEqual(h.calls, ["place:-200:100:now", "place:20:100:animated"])
    }

    func testClickPlaysOrPauses() throws {
        let h = try Harness(self)
        h.send("pointerDown", [780, 470])
        h.send("pointerUp", [780, 470, 1000, 800])
        XCTAssertEqual(h.calls, ["playOrPause", "place:780:470:animated", "fade:1.00:animated"])
        XCTAssertEqual(h.corner, "topRight")
    }

    func testDragMovesAndFadesAtTheEdges() throws {
        let h = try Harness(self)
        h.send("pointerDown", [780, 470])
        h.send("pointerDrag", [-100, 50, 1000, 800])
        XCTAssertEqual(h.calls.suffix(2), ["place:680:520:now", "fade:1.00:now"])
        XCTAssertEqual(h.opacity, 1, accuracy: 0.001)
        h.send("pointerDrag", [70, 0, 1000, 800])
        XCTAssertEqual(h.calls.suffix(2), ["place:850:470:now", "fade:0.75:now"])
        XCTAssertEqual(h.opacity, 0.75, accuracy: 0.001)
        h.send("pointerDrag", [-860, 0, 1000, 800])
        XCTAssertEqual(h.calls.suffix(2), ["place:-80:470:now", "fade:0.60:now"])
        XCTAssertEqual(h.opacity, 0.6, accuracy: 0.001)
        XCTAssertFalse(h.calls.contains("playOrPause"))
    }

    func testReleaseStopsOrSnapsToTheNearestCorner() throws {
        let h = try Harness(self)
        h.send("pointerDown", [780, 470])
        h.send("pointerDrag", [150, 0, 1000, 800])
        XCTAssertEqual(h.opacity, 0.35, accuracy: 0.001)
        h.calls.removeAll()
        h.send("pointerUp", [930, 470, 1000, 800])
        XCTAssertEqual(h.calls, ["stop", "fade:1.00:animated"])
        XCTAssertEqual(h.opacity, 1, accuracy: 0.001)

        let snap = try Harness(self)
        snap.send("pointerDown", [780, 470])
        snap.send("pointerDrag", [-600, -400, 1000, 800])
        snap.calls.removeAll()
        snap.send("pointerUp", [180, 70, 1000, 800])
        XCTAssertEqual(snap.calls, ["place:20:100:animated", "fade:1.00:animated"])
        XCTAssertEqual(snap.corner, "bottomLeft")
        snap.send("pointerDown", [20, 100])
        snap.send("pointerDrag", [700, 0, 1000, 800])
        snap.calls.removeAll()
        snap.send("pointerUp", [720, 100, 1000, 800])
        XCTAssertEqual(snap.calls, ["place:780:100:animated", "fade:1.00:animated"])
        XCTAssertEqual(snap.corner, "bottomRight")
        snap.send("pointerDown", [780, 100])
        snap.send("pointerUp", [100, 500, 1000, 800])
        XCTAssertEqual(snap.corner, "topLeft")
        XCTAssertEqual(snap.calls.suffix(2), ["place:20:470:animated", "fade:1.00:animated"])
    }

    func testRingFollowsThePlayer() throws {
        let h = try Harness(self)
        func check(_ value: Value, _ image: String) {
            h.pushRing?(value)
            _ = h.runtime.flush()
            XCTAssertEqual(h.find("video")?.style.image, image)
        }
        check(.null, "videoPip:video:none:0:false")
        for phase in ["waiting", "fetching", "stopped", "unknown"] {
            check(.record(["phase": .string(phase), "progress": .double(0.42)]), "videoPip:video:none:0:false")
        }
        for (phase, progress, image) in [
            ("playing", 0, "videoPip:video:impossible:0:false"),
            ("playing", 0.35, "videoPip:video:impossible:0.35:false"),
            ("playing", 1, "videoPip:video:impossible:1:false"),
            ("paused", 0, "videoPip:video:impossible:0:true"),
            ("paused", 0.6, "videoPip:video:impossible:0.6:true"),
            ("paused", 1, "videoPip:video:impossible:1:true"),
            ("playing", .infinity, "videoPip:video:impossible:inf:false"),
        ] {
            check(.record(["phase": .string(phase), "progress": .double(progress)]), image)
        }
        check(.record(["state": .string("impossible"), "progress": .double(0.6), "force": .bool(true)]), "videoPip:video:impossible:0.6:true")
    }

    func testCapabilitiesRequireAppTrust() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }
}
