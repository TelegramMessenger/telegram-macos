import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputSendClusterDocumentFlowTests: XCTestCase {
    private let behaviors = [
        "In document mode each active send-cluster part is one Loom control with the legacy gestures: send taps, long-presses and right-clicks for the schedule/silent menu, voice taps to switch mode, holds 0.35 s to record, right-clicks for the dictation language menu and drags its glass; stop drags its glass; cancel, slow mode, inline progress and paid stars tap",
        "A part that finished fading out is hidden, so an invisible slot never takes a click meant for the active one",
        "VoiceOver reads the document-mode parts as buttons with the legacy labels, help and the Record custom action",
        "Switched off (embedded cluster under the legacy buttons) the cluster stays a drawing without gestures or labels",
        "The dictation waveform is seven 2 pt bars in a 26 x 22 box at (7, 5) of the send pill",
        "Inline progress is a 22 pt spinner in a 40 pt interactive glass capsule; paid stars is a pill of the provider's width and 32 pt height",
    ]

    private final class Flow: LoomRuntimeDelegate {
        let runtime: LoomRuntime
        private let engine = LayoutEngine(measurer: FixedMeasurer())
        private let log = ChatInputCallLog()
        var events: [(String, [Value])] { log.calls }

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.sendcluster.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = log.registry()
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
            runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
            runtime.delegate = self
            engine.scale = 2
        }

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {}

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

        func layout(size: CGSize = CGSize(width: 40, height: 40)) {
            _ = runtime.flush()
            engine.layout(runtime.root, in: size)
        }

        func element(_ id: String) -> Element? {
            all(runtime.root).first { $0.style.id == id }
        }

        func all(_ root: Element) -> [Element] {
            [root] + root.children.flatMap { all($0) }
        }
    }

    private func part(_ fields: [String: Value] = [:]) -> Value {
        var base: [String: Value] = [
            "built": .bool(true), "on": .bool(true), "vis": .bool(true), "x": .double(0), "y": .double(0), "w": .double(40), "h": .double(40),
            "pressed": .bool(false), "mirror": .bool(false),
            "fo": .list([.double(1), .double(1)]), "fd": .double(0.01), "fs": .double(0),
            "bs": .list([.double(1), .double(1)]), "bt": .list([.double(0), .double(1)]), "bd": .double(0.01), "bsince": .double(0),
            "video": .bool(false), "color": .string("#222222ff"),
            "icon": .string(""), "iconX": .double(13), "iconY": .double(13), "iconW": .double(14), "iconH": .double(14),
            "text": .string("00:42"), "tx": .double(10), "ty": .double(12), "boost": .bool(false), "tint": .list([]),
            "price": .string("25"), "textX": .double(30), "textY": .double(8), "pw": .double(64), "bg": .string("#4488ccff"), "fg": .string("#ffffffff"), "shown": .bool(true),
        ]
        for (key, value) in fields {
            base[key] = value
        }
        return .record(LoomRecord(base))
    }

    private func off() -> Value {
        part(["built": .bool(false), "on": .bool(false), "vis": .bool(false)])
    }

    private func cluster(doc: Bool, progress: Value? = nil, paid: Value? = nil, wave: Value? = nil) -> Value {
        let fields: [String: Value] = [
            "w": .double(40), "h": .double(40), "pressSpring": .double(0.6), "doc": .bool(doc), "se": .bool(true),
            "lSend": .string("Send"), "lVoice": .string("Record Voice Message"), "hVoice": .string("Hint"), "lRecord": .string("Record"),
            "lStop": .string("Stop"), "lCancel": .string("Cancel"), "lProgress": .string("Cancel"), "vProgress": .string("Loading"), "lPaid": .string("Send"),
            "pgc": .string("#888888ff"),
            "wave": wave ?? .record(LoomRecord(["on": .bool(false), "fade": .bool(false), "ad": .double(0), "bars": .list([]), "since": .double(0), "o": .list([.double(1), .double(1)]), "t": .list([.double(0), .double(1)]), "d": .double(0.01)])),
            "bub": .record(LoomRecord(["on": .bool(false), "d": .string(""), "fill": .string("accent"), "gx": .double(0), "gy": .double(0), "gw": .double(0), "gh": .double(0)])),
            "df": .record(LoomRecord(["since": .double(0), "x": .list([.double(0), .double(0)]), "y": .list([.double(0), .double(0)]), "o": .list([.double(1), .double(1)]), "t": .list([.double(0), .double(1)]), "d": .double(0.01)])),
            "di": .record(LoomRecord(["on": .bool(false), "icon": .string(""), "since": .double(0), "o": .list([.double(1), .double(1)]), "t": .list([.double(0), .double(1)]), "d": .double(0.01)])),
            "pg": progress ?? off(),
            "pd": paid ?? off(),
        ]
        return .record(LoomRecord(fields))
    }

    private func sendRecord() -> Value {
        .record(LoomRecord([
            "icon": .string("chatSend:send:1"), "key": .string("send"),
            "iconX": .double(9), "iconY": .double(5.5), "iconW": .double(22), "iconH": .double(21),
            "hidden": .bool(false), "morph": .bool(false), "sparkles": .bool(false), "twinkle": .bool(true),
            "spark": .string("#ffffffff"), "w": .double(40), "h": .double(32),
        ]))
    }

    private func capsule() -> Value {
        .record(LoomRecord(["visible": .bool(true), "fill": .string("#4488ccff"), "pressedFill": .string("#4488cccc"), "radius": .double(16)]))
    }

    func testDocumentModePartsCarryTheLegacyGestures() throws {
        let flow = try Flow()
        XCTAssertTrue(flow.runtime.handle("cluster", [cluster(doc: true)]))
        XCTAssertTrue(flow.runtime.handle("sendBuild", [sendRecord(), capsule(), .bool(true), .bool(false), part(["y": .double(4), "h": .double(32), "on": .bool(false), "vis": .bool(false)])]))
        XCTAssertTrue(flow.runtime.handle("parts", [part(), part(["y": .double(4), "h": .double(32), "on": .bool(false), "vis": .bool(false)]), part(["on": .bool(false), "vis": .bool(false)]), part(["on": .bool(false), "vis": .bool(false)]), part(["on": .bool(false), "vis": .bool(false)])]))
        flow.layout()

        let voice = try XCTUnwrap(flow.element("voice.tap"), behaviors[0])
        XCTAssertNotNil(voice.style.onTap, behaviors[0])
        XCTAssertNotNil(voice.style.onLongPress, behaviors[0])
        XCTAssertNotNil(voice.style.onMenu, behaviors[0])
        XCTAssertNotNil(voice.style.onDrag, behaviors[0])
        XCTAssertNotNil(voice.style.onHover, behaviors[0])
        XCTAssertEqual(voice.style.accessibilityLabel, "Record Voice Message", behaviors[2])
        XCTAssertEqual(voice.style.accessibilityRole, "button", behaviors[2])
        XCTAssertEqual(voice.style.accessibilityAction, "Record", behaviors[2])
        XCTAssertNotNil(voice.style.onAccessibilityAction, behaviors[2])
        XCTAssertEqual(voice.frame.size, CGSize(width: 40, height: 40), behaviors[0])

        for id in ["send", "stop", "cancel", "slow"] {
            XCTAssertEqual(flow.element(id)?.style.hidden, true, "\(id): \(behaviors[1])")
        }
        XCTAssertEqual(flow.element("voice")?.style.hidden, false, behaviors[1])

        if let tap = voice.style.onTap {
            flow.runtime.perform(action: tap, on: voice)
        }
        XCTAssertEqual(flow.events.last?.0, "chatInputSend.tap", behaviors[0])
        XCTAssertEqual(flow.events.last?.1, [.string("voice")], behaviors[0])
    }

    func testSendStopCancelAndSlowEmitTheirPartNames() throws {
        let flow = try Flow()
        XCTAssertTrue(flow.runtime.handle("cluster", [cluster(doc: true)]))
        XCTAssertTrue(flow.runtime.handle("sendBuild", [sendRecord(), capsule(), .bool(true), .bool(false), part(["y": .double(4), "h": .double(32)])]))
        XCTAssertTrue(flow.runtime.handle("parts", [off(), part(["y": .double(4), "h": .double(32)]), part(), part(), part()]))
        flow.layout()
        let send = try XCTUnwrap(flow.element("send.tap"), behaviors[0])
        XCTAssertNotNil(send.style.onLongPress, behaviors[0])
        XCTAssertNotNil(send.style.onMenu, behaviors[0])
        XCTAssertNil(send.style.onDrag, behaviors[0])
        XCTAssertEqual(send.style.accessibilityLabel, "Send", behaviors[2])
        XCTAssertNotNil(flow.element("stop.tap")?.style.onDrag, behaviors[0])
        XCTAssertNil(flow.element("cancel.tap")?.style.onDrag, behaviors[0])
        for (id, name) in [("send.tap", "send"), ("stop.tap", "stop"), ("cancel.tap", "cancel"), ("slow.tap", "slow")] {
            let element = try XCTUnwrap(flow.element(id), id)
            let action = try XCTUnwrap(element.style.onTap, id)
            flow.runtime.perform(action: action, on: element)
            XCTAssertEqual(flow.events.last?.1.first, .string(name), "\(id): \(behaviors[0])")
        }
    }

    func testEmbeddedClusterStaysADrawing() throws {
        let flow = try Flow()
        XCTAssertTrue(flow.runtime.handle("cluster", [cluster(doc: false)]))
        XCTAssertTrue(flow.runtime.handle("parts", [part(), off(), part(), part(), part()]))
        flow.layout()
        for element in flow.all(flow.runtime.root) {
            XCTAssertNil(element.style.onTap, behaviors[3])
            XCTAssertNil(element.style.onLongPress, behaviors[3])
            XCTAssertNil(element.style.onDrag, behaviors[3])
            XCTAssertTrue(element.style.accessibilityLabel.isEmpty, behaviors[3])
            XCTAssertFalse(element.style.hidden, behaviors[3])
        }
        XCTAssertTrue(flow.all(flow.runtime.root).contains { $0.style.accessibilityRole == "none" }, behaviors[3])
    }

    func testDictationWaveformBars() throws {
        let flow = try Flow()
        let bars: [Value] = (0..<7).map { index in
            .list([.double(1.5 + Double(index) * 3.5), .double(9), .double(4), .int(index)])
        }
        let wave: Value = .record(LoomRecord(["on": .bool(true), "fade": .bool(true), "ad": .double(0.1), "bars": .list(bars), "since": .double(0), "o": .list([.double(1), .double(1)]), "t": .list([.double(0), .double(1)]), "d": .double(0.01)]))
        XCTAssertTrue(flow.runtime.handle("cluster", [cluster(doc: true, wave: wave)]))
        XCTAssertTrue(flow.runtime.handle("sendBuild", [sendRecord(), capsule(), .bool(true), .bool(false), part(["y": .double(4), "h": .double(32)])]))
        flow.layout()
        let box = try XCTUnwrap(flow.element("wave"), behaviors[4])
        XCTAssertEqual(box.frame.size, CGSize(width: 26, height: 22), behaviors[4])
        for index in 0..<7 {
            let bar = try XCTUnwrap(flow.element("wave.\(index)"), behaviors[4])
            XCTAssertEqual(bar.frame.size, CGSize(width: 2, height: 4), behaviors[4])
        }
    }

    func testProgressAndPaidStarsParts() throws {
        let flow = try Flow()
        XCTAssertTrue(flow.runtime.handle("cluster", [cluster(doc: true, progress: part(), paid: part(["x": .double(-12), "y": .double(4), "w": .double(64), "h": .double(32)]))]))
        flow.layout()
        let progress = try XCTUnwrap(flow.element("progress.tap"), behaviors[5])
        XCTAssertEqual(progress.frame.size, CGSize(width: 40, height: 40), behaviors[5])
        XCTAssertEqual(flow.element("progress.spinner")?.frame.size, CGSize(width: 22, height: 22), behaviors[5])
        XCTAssertEqual(progress.style.accessibilityLabel, "Cancel", behaviors[5])
        let paid = try XCTUnwrap(flow.element("paid.tap"), behaviors[5])
        XCTAssertEqual(paid.frame.size, CGSize(width: 64, height: 32), behaviors[5])
        XCTAssertEqual(paid.kind, .media)
        XCTAssertEqual(paid.style.image, "chatInput:paidStars")
        XCTAssertNil(paid.style.onTap)
    }
}
