import AppKit
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatInputRecordingPanelFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputRecordingView: the bar sits at the bottom of the panel, 40 pt high, and the delete button is a 40x40 composer button left of it while paused or transcribing",
        "RecordingTrimScrubberView: handles hit 9 pt beyond their 16 pt grip box with the resize cursor, the seek area spans the gap between them and seeks on mouse down",
        "ChatRecorderOverlayWindow: the blob, lock and pause/once/transcribe round buttons draw in the overlay window, round buttons tap and transcribe/blob open the language menu",
        "ChatActionChipsView: chips are 28 pt capsules 8 pt apart after a 2 pt inset, centred in the 34 pt strip, tap and right click reach the host",
        "ChatVoiceTranscriptionView: the aura renderer fills the transcription frame",
    ]

    private func url(_ name: String) -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/\(name).loom")
    }

    private func runtime(_ name: String, libraries: LoomLibraries = LoomTelegramLibraries.registry()) throws -> LoomRuntime {
        let source = try String(contentsOf: url(name), encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func layout(_ runtime: LoomRuntime, size: CGSize) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
    }

    private func record(_ fields: [String: Value]) -> Value {
        .record(LoomRecord(fields))
    }

    private func round(_ x: Double, _ y: Double, enabled: Bool = true, tip: String = "") -> Value {
        record(["on": .bool(true), "x": .double(x), "y": .double(y), "o": .double(1), "od": .double(0), "k": .list([.double(1), .double(1)]), "kd": .double(0.2), "kr": .int(0), "enabled": .bool(enabled), "tip": .string(tip), "label": .string(""), "role": .string("button"), "value": .string(""), "s": record(["icon": .string(""), "x": .double(5), "y": .double(5), "iconW": .double(30), "iconH": .double(30), "w": .double(40), "h": .double(40), "gx": .double(0), "gy": .double(0), "gw": .double(40), "gh": .double(40), "glass": .bool(true)])])
    }

    private func trim(width: Double) -> Value {
        record([
            "on": .bool(true), "x": .double(53), "y": .double(3), "w": .double(width), "h": .double(34), "enabled": .bool(true),
            "lx": .double(0), "rx": .double(width - 16), "hw": .double(16), "slop": .double(9), "seekX": .double(16), "seekW": .double(width - 32),
            "seekLabel": .string("position"), "sepColor": .string("clear"), "thumbs": .list([]),
            "t": record(["w": .double(width), "h": .double(34), "r": .double(17), "video": .bool(false), "handles": .bool(true), "hw": .double(16), "leftX": .double(0), "rightX": .double(width - 16), "selX": .double(0), "selW": .double(width), "dimL": .double(0), "dimR": .double(width), "dim": .string("clear"), "accent": .string("accent"), "grip": .string("white"), "gripOffset": .double(8), "gripY": .double(11), "wave": .bool(false), "peaks": .list([]), "waveX": .double(16), "waveW": .double(width - 32), "lo": .double(0), "hi": .double(width - 32), "outside": .string("clear"), "unplayed": .string("clear"), "played": .string("clear")]),
            "pill": record(["on": .bool(true), "x": .double(100), "y": .double(6), "w": .double(63), "h": .double(22), "label": .string("Play"), "value": .string("0:03"), "s": record(["icon": .string(""), "iconX": .double(10), "iconY": .double(5), "iconW": .double(12), "iconH": .double(12), "text": .string("0:03"), "textX": .double(26), "textY": .double(3), "showText": .bool(true), "color": .string("text"), "w": .double(63), "h": .double(22)])]),
        ])
    }

    private func panel(paused: Bool) -> Value {
        record([
            "w": .double(400), "h": .double(40), "m": .double(0),
            "bar": record(["on": .bool(!paused), "x": .double(paused ? 50 : 0), "y": .double(0), "w": .double(paused ? 290 : 348), "s": record(["w": .double(348), "dot": .string("accent"), "fg": .string("text"), "timerX": .double(44), "timerY": .double(12), "desc": .string("Release outside to cancel"), "descX": .double(60), "descY": .double(12), "descW": .double(238), "fadeFrom": .double(1), "fade": .int(0)])]),
            "del": record(["on": .bool(paused), "x": .double(0), "y": .double(0), "w": .double(40), "h": .double(40), "icon": .string(""), "ix": .double(10), "iy": .double(10), "iw": .double(20), "ih": .double(20), "label": .string("Delete"), "tip": .string(""), "a0": .double(1), "s0": .double(1), "ad": .double(0.2), "ac": .string("easeOut"), "appear": .int(0)]),
            "trim": paused ? trim(width: 284) : record(["on": .bool(false)]),
        ])
    }

    func testRecordingBarSitsAtTheBottomOfThePanel() throws {
        let runtime = try runtime("chat.input.recording.panel")
        XCTAssertTrue(runtime.handle("update", [panel(paused: false)]))
        layout(runtime, size: CGSize(width: 400, height: 40))
        let bar = try XCTUnwrap(element("rec.bar", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(frameInRoot(bar), CGRect(x: 0, y: 0, width: 348, height: 40), legacyBehaviors[0])
        XCTAssertNil(element("rec.delete", in: runtime.root), legacyBehaviors[0])
        XCTAssertNil(element("rec.trim", in: runtime.root), legacyBehaviors[0])
    }

    func testPausedPanelShowsDeleteAndTrimWithLegacyHitAreas() throws {
        let runtime = try runtime("chat.input.recording.panel")
        XCTAssertTrue(runtime.handle("update", [panel(paused: true)]))
        layout(runtime, size: CGSize(width: 400, height: 40))
        let delete = try XCTUnwrap(element("rec.delete", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(frameInRoot(delete), CGRect(x: 0, y: 0, width: 40, height: 40), legacyBehaviors[0])
        XCTAssertNotNil(delete.style.onTap, legacyBehaviors[0])
        let left = try XCTUnwrap(element("rec.handle.left", in: runtime.root), legacyBehaviors[1])
        XCTAssertEqual(frameInRoot(left), CGRect(x: 53 - 9, y: 3, width: 34, height: 34), legacyBehaviors[1])
        XCTAssertNotNil(left.style.onDrag, legacyBehaviors[1])
        XCTAssertNotNil(left.style.onTap, legacyBehaviors[1])
        let seek = try XCTUnwrap(element("rec.seek", in: runtime.root), legacyBehaviors[1])
        XCTAssertEqual(frameInRoot(seek), CGRect(x: 53 + 16, y: 3, width: 252, height: 34), legacyBehaviors[1])
        XCTAssertNotNil(seek.style.onDrag, legacyBehaviors[1])
        XCTAssertNotNil(element("rec.pill", in: runtime.root)?.style.onTap, legacyBehaviors[1])
    }

    func testOverlayDrawsBlobLockAndRoundButtons() throws {
        let runtime = try runtime("chat.input.recording.overlay")
        let value = record([
            "w": .double(800), "h": .double(600), "m": .double(0),
            "blob": record(["on": .bool(true), "x": .double(650), "y": .double(450), "w": .double(100), "h": .double(100), "side": .double(90), "bx": .double(5), "by": .double(5), "bm": .double(0), "gm": .double(0), "state": .string(""), "sx": .double(35), "sy": .double(35), "sw": .double(30), "sh": .double(30), "send": .double(1), "lines": .string(""), "lx": .double(35), "ly": .double(35), "lw": .double(30), "lh": .double(30), "lo": .double(0), "ls": .double(1), "scale": .list([.double(1), .double(1)]), "times": .list([.double(0), .double(1)]), "sd": .double(0.4), "alpha": .list([.double(1), .double(1)]), "ad": .double(0.2), "ac": .string("easeOut"), "sr": .int(0), "tip": .string(""), "o": .double(1), "od": .double(0)]),
            "lock": record(["on": .bool(true), "x": .double(680), "y": .double(380), "o": .double(1), "od": .double(0), "k": .list([.double(1), .double(1)]), "kd": .double(0.2), "kr": .int(0), "s": record(["w": .double(40), "h": .double(50), "gx": .double(0), "gw": .double(40), "ax": .double(0), "ay": .double(5), "aw": .double(40), "ah": .double(40), "idle": .bool(true), "motion": .double(0)])]),
            "pause": round(680, 380),
            "once": round(680, 330),
            "tr": round(680, 280, tip: "Dictate"),
        ])
        XCTAssertTrue(runtime.handle("update", [value]))
        layout(runtime, size: CGSize(width: 800, height: 600))
        let blob = try XCTUnwrap(element("overlay.blob", in: runtime.root), legacyBehaviors[2])
        XCTAssertEqual(blob.kind, .media, legacyBehaviors[2])
        XCTAssertEqual(blob.style.image, "recording:blob", legacyBehaviors[2])
        XCTAssertEqual(frameInRoot(blob), CGRect(x: 655, y: 455, width: 90, height: 90), legacyBehaviors[2])
        XCTAssertEqual(element("lock.idle", in: runtime.root)?.style.image, "recording:lock:idle", legacyBehaviors[2])
        for name in ["pause", "once", "transcribe"] {
            let button = try XCTUnwrap(element(name, in: runtime.root), legacyBehaviors[2])
            XCTAssertNotNil(button.style.onTap, legacyBehaviors[2])
            XCTAssertNotNil(button.style.onMenu, legacyBehaviors[2])
        }
        XCTAssertNotNil(element("overlay.fade", in: runtime.root)?.style.onMenu, legacyBehaviors[2])
        let transcribe = try XCTUnwrap(element("transcribe", in: runtime.root))
        XCTAssertEqual(transcribe.style.tooltip, "", "Convert uses Telegram's anchored tooltip")
    }

    func testOverlayAsWindowContentKeepsHitRegionsInWindowCoordinates() throws {
        _ = NSApplication.shared
        let libraries = LoomTelegramLibraries.registry()
        var taps: [String] = []
        libraries.implementAction("chatInputRecording.round") { arguments, _ in
            taps.append(arguments[0].text)
        }
        let runtime = try runtime("chat.input.recording.overlay", libraries: libraries)
        let frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: runtime.document, context: context, frame: frame, trust: .app, rendersInitially: false)
        window.contentView = view

        for width in [400, 480] {
            let hidden: Value = .record(["on": false])
            window.setContentSize(CGSize(width: width, height: 300))
            XCTAssertTrue(view.runtime.handle("update", [record([
                "w": .int(width), "h": 300, "m": 0,
                "blob": hidden, "lock": hidden, "tr": hidden,
                "once": hidden, "pause": round(Double(width - 60), 90),
            ])]))
            view.updateNow()
            let pause = try XCTUnwrap(view.element(id: "pause"))
            XCTAssertEqual(view.convert(view.rect(of: pause), to: nil), CGRect(x: width - 60, y: 170, width: 40, height: 40))
            let action = try XCTUnwrap(pause.style.onTap)
            view.runtime.perform(action: action, on: pause, directInput: true)
        }
        XCTAssertEqual(taps, ["pause", "pause"])
    }

    func testDisabledRecorderControlsDoNotDispatchTapActions() throws {
        var taps: [String] = []
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("chatInputRecording.round") { arguments, _ in
            taps.append(arguments[0].text)
        }
        let runtime = try runtime("chat.input.recording.overlay", libraries: libraries)

        for enabled in [false, true] {
            let hidden = record(["on": .bool(false)])
            XCTAssertTrue(runtime.handle("update", [record([
                "w": .int(200), "h": .int(200), "m": .int(0),
                "blob": hidden, "lock": hidden, "tr": hidden,
                "pause": round(20, 20, enabled: enabled),
                "once": round(20, 70, enabled: enabled),
            ])]))
            layout(runtime, size: CGSize(width: 200, height: 200))
            for name in ["pause", "once"] {
                let control = try XCTUnwrap(element(name, in: runtime.root))
                let action = try XCTUnwrap(control.style.onTap)
                runtime.perform(action: action, on: control, directInput: true)
            }
            XCTAssertEqual(taps, enabled ? ["pause", "once"] : [])
            taps.removeAll()
        }
    }

    func testActionChipsLayOutAsLegacyCapsules() throws {
        let runtime = try runtime("chat.input.actionchips")
        let chip: (String, Int, Double, Double) -> Value = { id, index, width, lead in
            self.record(["id": .string(id), "i": .int(index), "w": .double(width), "h": .double(28), "y": .double(3), "lead": .double(lead), "add": .bool(false), "plus": .string(""), "px": .double(0), "py": .double(0), "text": .string(id), "fg": .string("text"), "tx": .double(13), "ty": .double(6), "tw": .double(width - 26), "emoji": .string(""), "ex": .double(0), "ey": .double(6), "es": .double(16), "running": .bool(false), "flown": .bool(false), "label": .string(id)])
        }
        XCTAssertTrue(runtime.handle("update", [record(["w": .double(400), "h": .double(34), "m": .double(0), "glass": .bool(true), "tint": .null, "chips": .list([chip("a", 0, 80, 2), chip("b", 1, 60, 8)])])]))
        layout(runtime, size: CGSize(width: 400, height: 34))
        let first = try XCTUnwrap(element("chip.a", in: runtime.root), legacyBehaviors[3])
        let second = try XCTUnwrap(element("chip.b", in: runtime.root), legacyBehaviors[3])
        XCTAssertEqual(frameInRoot(first).size, CGSize(width: 80, height: 28), legacyBehaviors[3])
        XCTAssertEqual(frameInRoot(second).minX - frameInRoot(first).maxX, 8, accuracy: 0.5, legacyBehaviors[3])
        XCTAssertNotNil(first.style.onTap, legacyBehaviors[3])
        XCTAssertNotNil(first.style.onMenu, legacyBehaviors[3])
    }

    func testTranscriptionAuraFillsTheFieldFrame() throws {
        let runtime = try runtime("chat.input.transcription")
        XCTAssertTrue(runtime.handle("update", [record(["on": .bool(true), "w": .double(300), "h": .double(60)])]))
        layout(runtime, size: CGSize(width: 300, height: 60))
        let aura = try XCTUnwrap(element("transcription.aura", in: runtime.root), legacyBehaviors[4])
        XCTAssertEqual(aura.style.image, "transcription:aura", legacyBehaviors[4])
        XCTAssertEqual(frameInRoot(aura), CGRect(x: 0, y: 0, width: 300, height: 60), legacyBehaviors[4])
    }

    func testDictationEnhancePillSplitsEnhanceAndStyleTaps() throws {
        let runtime = try runtime("chat.input.dictation.enhance")
        let value = record([
            "pill": .bool(true), "w": .double(140), "h": .double(28), "tint": .null, "accent": .string("accent"), "icon": .string(""), "iy": .double(6), "label": .string("Enhance"), "fg": .string("white"), "lx": .double(33), "ly": .double(7), "dx": .double(100), "dy": .double(7), "dw": .double(0.5), "dc": .string("clear"), "chevron": .string(""), "cx": .double(110), "cy": .double(9), "cw": .double(7), "ch": .double(10), "split": .double(98), "band": .double(46),
            "sheen": .list([.string("clear"), .string("white"), .string("clear")]), "rim": .list([.string("clear"), .string("white"), .string("clear")]),
            "sx": .list([.double(-46), .double(140)]), "st": .list([.double(0), .double(1)]), "sd": .double(2.7), "ox": .list([.double(-46), .double(140)]), "ot": .list([.double(0), .double(1)]), "od": .double(2.82), "sr": .int(0), "working": .bool(false),
            "o": .double(1), "fd": .double(0), "as": .list([.double(0.3), .double(1)]), "at": .list([.double(0), .double(1)]), "ay": .list([.double(9.8), .double(0)]), "ar": .int(1), "shrink": .bool(false), "a11y": .string("Enhance"), "flow": record(["on": .bool(false)]),
        ])
        XCTAssertTrue(runtime.handle("update", [value]))
        layout(runtime, size: CGSize(width: 140, height: 28))
        let enhance = try XCTUnwrap(element("enhance.tap", in: runtime.root))
        let styles = try XCTUnwrap(element("enhance.styles", in: runtime.root))
        XCTAssertEqual(frameInRoot(enhance), CGRect(x: 0, y: 0, width: 98, height: 28))
        XCTAssertEqual(frameInRoot(styles), CGRect(x: 98, y: 0, width: 42, height: 28))
        XCTAssertNotNil(enhance.style.onTap)
        XCTAssertNotNil(styles.style.onTap)
    }
}
