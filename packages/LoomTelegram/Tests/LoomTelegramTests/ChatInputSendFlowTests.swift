import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputSendFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputSendButton.send: the send (or done while editing) icon centred in the 40 x 32 field pill at its backing size, unrounded",
        "Toggling editing while the pill shows morphs the icon: the old one shrinks to 0.2 and fades, the new one grows from 0.2 and fades in, 0.2 s easeInEaseOut; without animation it swaps",
        "AI rewrite sparkles: four 4-point stars in underSelectedColor at 0.72 around the centre, twinkling 0.22-1-0.22 over 1.4 s, each 0.27 s later; static without animations",
        "Plane flight: the icon springs in from (-22, 18) (stiffness 555.027, damping 47.118); after dictation it also fades in 0.04 s late over 0.2 s; an icon created later (the editing morph) joins the ended timeline instead of replaying it",
        "Dictating hides the icon",
        "The show event can collapse and blur the field",
    ]

    private func sourceURL(_ name: String) -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.\(name).loom")
    }

    private func compile(_ name: String = "send", libraries: LoomLibraries) throws -> Document {
        let source = try String(contentsOf: sourceURL(name), encoding: .utf8)
        return try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
    }

    private func runtime() throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        let document = try compile(libraries: libraries)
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

    private func record(editing: Bool = false, hidden: Bool = false, morph: Bool = false, sparkles: Bool = false, twinkle: Bool = true) -> Value {
        .record(LoomRecord([
            "icon": .string(editing ? "chatSend:done:1" : "chatSend:send:1"), "key": .string(editing ? "done" : "send"),
            "iconX": .double(9), "iconY": .double(5.5), "iconW": .double(22), "iconH": .double(21),
            "hidden": .bool(hidden), "morph": .bool(morph), "sparkles": .bool(sparkles), "twinkle": .bool(twinkle),
            "spark": .string("#ffffffff"), "w": .double(40), "h": .double(32),
        ]))
    }

    private func flightRecord() -> Value {
        .record(LoomRecord([
            "since": .double(1000), "x": .list([.double(-22), .double(0)]), "y": .list([.double(18), .double(0)]),
            "o": .list([.double(1), .double(1)]), "t": .list([.double(0), .double(1)]), "d": .double(0.4),
        ]))
    }

    private func layout(_ runtime: LoomRuntime, size: CGSize = CGSize(width: 40, height: 32)) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
    }

    private func assertTreesEqual(_ seeded: Element, _ legacy: Element, at path: String) {
        XCTAssertEqual(seeded.node, legacy.node, path)
        XCTAssertEqual(seeded.kind, legacy.kind, path)
        XCTAssertEqual(seeded.key, legacy.key, path)
        XCTAssertEqual(seeded.style.snapshot, legacy.style.snapshot, path)
        XCTAssertEqual(seeded.frame, legacy.frame, path)
        XCTAssertEqual(seeded.children.count, legacy.children.count, path)
        for (index, pair) in zip(seeded.children, legacy.children).enumerated() {
            assertTreesEqual(pair.0, pair.1, at: "\(path)/\(index)")
        }
    }

    func testSeededSendMatchesLegacyHandles() throws {
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: compile(libraries: libraries).encoded())
        let cases: [(name: String, state: Value, capsuleVisible: Bool, pressed: Bool)] = [
            ("editing", record(editing: true), true, true),
            ("dictation", record(hidden: true), false, false),
            ("twinkling sparkles", record(sparkles: true, twinkle: true), true, false),
            ("static sparkles", record(sparkles: true, twinkle: false), true, false),
        ]
        for test in cases {
            let capsule = Value.record([
                "visible": .bool(test.capsuleVisible), "fill": .string("#4488ccff"),
                "pressedFill": .string("#4488cccc"), "radius": .double(16),
            ])
            for shown in [false, true] {
                let path = "\(test.name), shown: \(shown)"
                let seeded = LoomRuntime(document: document, initialState: [
                    "s": test.state, "capsule": capsule, "shown": .bool(shown), "pressed": .bool(test.pressed),
                ], libraries: libraries, trust: .app)
                let legacy = LoomRuntime(document: document, libraries: libraries, trust: .app)
                XCTAssertTrue(legacy.handle("update", [test.state]), path)
                _ = legacy.flush()
                XCTAssertTrue(legacy.handle("capsule", [capsule]), path)
                _ = legacy.flush()
                XCTAssertTrue(legacy.handle("field", [.bool(false)]), path)
                _ = legacy.flush()
                XCTAssertTrue(legacy.handle("press", [.bool(test.pressed)]), path)
                _ = legacy.flush()
                if shown {
                    XCTAssertTrue(legacy.handle("field", [.bool(true)]), path)
                }
                layout(legacy)
                layout(seeded)
                assertTreesEqual(seeded.root, legacy.root, at: path)
            }
        }
    }

    func testSeededSlowModeMatchesLegacyUpdate() throws {
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: compile("slowmode", libraries: libraries).encoded())
        let state = Value.record([
            "text": .string("0:20"), "color": .string("#8899aaff"), "x": .double(10), "y": .double(12),
            "w": .double(48), "h": .double(40),
        ])
        let seeded = LoomRuntime(document: document, initialState: ["s": state], libraries: libraries, trust: .app)
        let legacy = LoomRuntime(document: document, libraries: libraries, trust: .app)
        XCTAssertTrue(legacy.handle("update", [state]))
        let size = CGSize(width: 48, height: 40)
        layout(legacy, size: size)
        layout(seeded, size: size)
        assertTreesEqual(seeded.root, legacy.root, at: "slow mode")
    }

    func testIconGeometryAndHiding() throws {
        let runtime = try runtime()
        XCTAssertTrue(runtime.handle("update", [record()]))
        layout(runtime)
        let icon = try XCTUnwrap(element("icon.send", in: runtime.root))
        XCTAssertEqual(frameInRoot(icon), CGRect(x: 9, y: 5.5, width: 22, height: 21), legacyBehaviors[0])
        XCTAssertFalse(icon.style.hidden, legacyBehaviors[4])
        XCTAssertTrue(runtime.handle("update", [record(hidden: true)]))
        layout(runtime)
        XCTAssertTrue(try XCTUnwrap(element("icon.send", in: runtime.root)).style.hidden, legacyBehaviors[4])
    }

    func testEditingMorphsTheIcon() throws {
        let runtime = try runtime()
        XCTAssertTrue(runtime.handle("update", [record()]))
        layout(runtime)
        XCTAssertEqual(try XCTUnwrap(element("icon.send", in: runtime.root)).style.transition, "", legacyBehaviors[1])
        XCTAssertTrue(runtime.handle("update", [record(editing: true)]))
        layout(runtime)
        XCTAssertEqual(try XCTUnwrap(element("icon.done", in: runtime.root)).style.transition, "", legacyBehaviors[1])
        XCTAssertTrue(runtime.handle("update", [record(morph: true)]))
        layout(runtime)
        XCTAssertNotNil(element("icon.send", in: runtime.root), legacyBehaviors[1])
        XCTAssertTrue(runtime.handle("update", [record(editing: true, morph: true)]))
        layout(runtime)
        let done = try XCTUnwrap(element("icon.done", in: runtime.root))
        XCTAssertEqual(done.style.transition, "grow|shrink", legacyBehaviors[1])
        XCTAssertEqual(done.style.animation, 0.2, accuracy: 0.001, legacyBehaviors[1])
    }

    func testSparkles() throws {
        let runtime = try runtime()
        XCTAssertTrue(runtime.handle("update", [record(sparkles: true)]))
        layout(runtime)
        let expected: [(CGFloat, CGFloat, CGFloat)] = [(-10, -5, 1.7), (9, 7, 1.5), (10, -7, 1.0), (-7, 8, 1.0)]
        for (i, p) in expected.enumerated() {
            let spark = try XCTUnwrap(element("spark.\(i)", in: runtime.root))
            let frame = frameInRoot(spark)
            XCTAssertEqual(frame.midX, 20 + p.0, accuracy: 0.001, legacyBehaviors[2])
            XCTAssertEqual(frame.midY, 16 + p.1, accuracy: 0.001, legacyBehaviors[2])
            XCTAssertEqual(frame.width, p.2 * 2, accuracy: 0.001, legacyBehaviors[2])
            XCTAssertEqual(spark.style.opacity, 0.72, accuracy: 0.001, legacyBehaviors[2])
            XCTAssertEqual(spark.style.keyframes?.values["opacity"], [0.22, 1, 0.22], legacyBehaviors[2])
            XCTAssertEqual(spark.style.keyframes?.duration ?? 0, 1.4, accuracy: 0.001, legacyBehaviors[2])
        }
        XCTAssertTrue(runtime.handle("update", [record(sparkles: true, twinkle: false)]))
        layout(runtime)
        XCTAssertEqual(try XCTUnwrap(element("spark.0", in: runtime.root)).style.keyframes?.values["opacity"], [0.72, 0.72], legacyBehaviors[2])
        XCTAssertTrue(runtime.handle("update", [record()]))
        layout(runtime)
        XCTAssertNil(element("spark.0", in: runtime.root), legacyBehaviors[2])
    }

    func testFlightRestartsTheIconTimeline() throws {
        let runtime = try runtime()
        XCTAssertTrue(runtime.handle("update", [record()]))
        XCTAssertTrue(runtime.handle("fly", [flightRecord()]))
        layout(runtime)
        let keyframes = try XCTUnwrap(element("icon.send", in: runtime.root)?.style.keyframes)
        XCTAssertEqual(keyframes.values["x"], [-22, 0], legacyBehaviors[3])
        XCTAssertEqual(keyframes.values["y"], [18, 0], legacyBehaviors[3])
        XCTAssertEqual(keyframes.since, 1000, legacyBehaviors[3])
        XCTAssertEqual(keyframes.duration, 0.4, accuracy: 0.001, legacyBehaviors[3])
    }

    func testShowCanHideTheField() throws {
        let runtime = try runtime()
        XCTAssertTrue(runtime.handle("show", [.bool(false), flightRecord()]), legacyBehaviors[5])
        layout(runtime)
        XCTAssertEqual(runtime.value(of: "shown"), .bool(false), legacyBehaviors[5])
        XCTAssertEqual(try XCTUnwrap(element("field", in: runtime.root)).style.scale, 0.1, accuracy: 0.001, legacyBehaviors[5])
        XCTAssertEqual(try XCTUnwrap(element("fieldBlur", in: runtime.root)).style.blur, 6, legacyBehaviors[5])
    }

    func testCompiledSourceMatchesShippedDocument() throws {
        let document = try compile(libraries: LoomTelegramLibraries.registry())
        let bundled = sourceURL("send").deletingPathExtension().appendingPathExtension("loomb")
        XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: bundled, profile: .telegram))
    }
}

final class ChatInputSendClusterFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputSendButton draws every action icon of the send cluster (send pill, record-mode glyph, stop, inline cancel, slow-mode timer) in one Loom view, each at its button's frame, with the per-part documents' pixels",
        "A part becomes visible with the button's transition: a 0.08 s easeOut fade for field transitions, a 0.1 s easeOut fade with a 0.6 s bounce spring (mass 5, stiffness 900, damping 88) from 0.1 for the other actions, and a 0.2 s (0.08 s field) fade out",
        "A pressed send, inline cancel or plain slow-mode button springs to 1.03 (mass 5, stiffness 900, damping 88, 0.3 s); voice and stop follow their glass press instead",
        "The send pill built hidden at idle and shown later ends in the same state as one built visible (S-404 L1 prewarm)",
        "The cluster and standalone microphone share the same holder trim and body paths",
        "The cluster is a clear, non-focusable decoration without library functions, sources or handlers of its own",
    ]

    private let hostOnlyBehaviors = [
        "The cluster view sits below the native send button, is hit-test transparent and hidden from VoiceOver; the native buttons keep clicks, long press, menus and accessibility",
        "Voice and stop glass presses transform the cluster container through interactiveGlassTransformView",
        "Parts are built on first use; the send pill is prewarmed at idle while the voice button shows",
    ]

    private func part(_ fields: [String: Value] = [:]) -> Value {
        var base: [String: Value] = [
            "built": .bool(true), "on": .bool(true), "x": .double(0), "y": .double(0), "w": .double(40), "h": .double(40),
            "pressed": .bool(false), "mirror": .bool(true),
            "fo": .list([.double(1), .double(1)]), "fd": .double(0.01), "fs": .double(0),
            "bs": .list([.double(1), .double(1)]), "bt": .list([.double(0), .double(1)]), "bd": .double(0.01), "bsince": .double(0),
            "video": .bool(false), "color": .string("#222222ff"),
            "icon": .string(""), "iconX": .double(0), "iconY": .double(0), "iconW": .double(0), "iconH": .double(0),
            "text": .string(""), "tx": .double(0), "ty": .double(0),
        ]
        for (key, value) in fields {
            base[key] = value
        }
        return .record(LoomRecord(base))
    }

    private func off() -> Value {
        part(["built": .bool(false), "on": .bool(false)])
    }

    private func sendRecord(editing: Bool = false, hidden: Bool = false, sparkles: Bool = false) -> Value {
        .record(LoomRecord([
            "icon": .string(editing ? "chatSend:done:1" : "chatSend:send:1"), "key": .string(editing ? "done" : "send"),
            "iconX": .double(9), "iconY": .double(5.5), "iconW": .double(22), "iconH": .double(21),
            "hidden": .bool(hidden), "morph": .bool(false), "sparkles": .bool(sparkles), "twinkle": .bool(true),
            "spark": .string("#ffffffff"), "w": .double(40), "h": .double(32),
        ]))
    }

    private func capsule(visible: Bool = true) -> Value {
        .record(LoomRecord(["visible": .bool(visible), "fill": .string("#4488ccff"), "pressedFill": .string("#4488cccc"), "radius": .double(16)]))
    }

    private func flight() -> Value {
        .record(LoomRecord([
            "since": .double(1000), "x": .list([.double(-22), .double(0)]), "y": .list([.double(18), .double(0)]),
            "o": .list([.double(1), .double(1)]), "t": .list([.double(0), .double(1)]), "d": .double(0.4),
        ]))
    }

    private func parts(voice: Value? = nil, send: Value? = nil, stop: Value? = nil, cancel: Value? = nil, slow: Value? = nil) -> [Value] {
        [voice ?? off(), send ?? off(), stop ?? off(), cancel ?? off(), slow ?? off()]
    }

    private func assertSameSubtree(_ lhs: Element, _ rhs: Element, at path: String) {
        XCTAssertEqual(lhs.kind, rhs.kind, path)
        XCTAssertEqual(lhs.key, rhs.key, path)
        XCTAssertEqual(lhs.style.snapshot, rhs.style.snapshot, path)
        XCTAssertEqual(lhs.frame.size, rhs.frame.size, path)
        XCTAssertEqual(lhs.children.count, rhs.children.count, path)
        for (index, pair) in zip(lhs.children, rhs.children).enumerated() {
            XCTAssertEqual(pair.0.frame, pair.1.frame, "\(path)/\(index)")
            assertSameSubtree(pair.0, pair.1, at: "\(path)/\(index)")
        }
    }

    func testSendPartMatchesTheSendDocument() throws {
        let cluster = try ChatInputDrawingFlow("sendcluster")
        let single = try ChatInputDrawingFlow("send")
        let size = CGSize(width: 40, height: 40)
        for (state, key, pressed) in [(sendRecord(), "send", false), (sendRecord(editing: true), "done", true), (sendRecord(sparkles: true), "send", false), (sendRecord(hidden: true), "send", false)] {
            XCTAssertTrue(cluster.runtime.handle("sendBuild", [state, capsule(), .bool(true), .bool(pressed), part(["y": .double(4), "h": .double(32)])]))
            XCTAssertTrue(single.runtime.handle("update", [state]))
            XCTAssertTrue(single.runtime.handle("capsule", [capsule()]))
            XCTAssertTrue(single.runtime.handle("press", [.bool(pressed)]))
            XCTAssertTrue(single.runtime.handle("field", [.bool(true)]))
            cluster.layout(size: size)
            single.layout(size: CGSize(width: 40, height: 32))
            let lhs = try XCTUnwrap(cluster.element("field"))
            let rhs = try XCTUnwrap(single.element("field"))
            assertSameSubtree(lhs, rhs, at: "field")
            let icon = try XCTUnwrap(cluster.element("icon.\(key)"))
            XCTAssertEqual(cluster.frameInRoot(icon), CGRect(x: 9, y: 9.5, width: 22, height: 21), legacyBehaviors[0])
        }
    }

    func testPrewarmedSendEndsLikeAVisibleBuild() throws {
        for name in ["send", "sendcluster"] {
            let prewarmed = try ChatInputDrawingFlow(name)
            let visible = try ChatInputDrawingFlow(name)
            if name == "send" {
                for (flow, shown) in [(prewarmed, false), (visible, true)] {
                    XCTAssertTrue(flow.runtime.handle("update", [sendRecord()]))
                    XCTAssertTrue(flow.runtime.handle("capsule", [capsule()]))
                    XCTAssertTrue(flow.runtime.handle("field", [.bool(shown)]))
                }
            } else {
                XCTAssertTrue(prewarmed.runtime.handle("sendBuild", [sendRecord(), capsule(), .bool(false), .bool(false), part(["on": .bool(false), "y": .double(4), "h": .double(32)])]))
                XCTAssertTrue(visible.runtime.handle("sendBuild", [sendRecord(), capsule(), .bool(true), .bool(false), part(["y": .double(4), "h": .double(32)])]))
                XCTAssertTrue(prewarmed.runtime.handle("parts", parts(send: part(["y": .double(4), "h": .double(32)]))))
            }
            for flow in [prewarmed, visible] {
                XCTAssertTrue(flow.runtime.handle("show", [.bool(true), flight()]))
                flow.layout(size: CGSize(width: 40, height: 40))
            }
            for slot in ["shown", "flight", "s"] {
                XCTAssertEqual(prewarmed.runtime.value(of: slot), visible.runtime.value(of: slot), "\(name) \(slot): \(legacyBehaviors[3])")
            }
            let lhs = try XCTUnwrap(prewarmed.element("field"))
            let rhs = try XCTUnwrap(visible.element("field"))
            XCTAssertEqual(lhs.style.scale, 1, legacyBehaviors[3])
            assertSameSubtree(lhs, rhs, at: "\(name) field")
        }
    }

    func testVoiceGlyphMatchesTheRecordModeDocument() throws {
        let cluster = try ChatInputDrawingFlow("sendcluster")
        let single = try ChatInputDrawingFlow("recordmode")
        for video in [false, true, false] {
            XCTAssertTrue(cluster.runtime.handle("parts", parts(voice: part(["video": .bool(video), "mirror": .bool(false)]))))
            cluster.layout(size: CGSize(width: 40, height: 40))
            single.update(.record(LoomRecord(["video": .bool(video), "color": .string("#222222ff")])), size: CGSize(width: 30, height: 30))
            for (clusterId, singleId) in [("glyph.voice", "voice"), ("glyph.video", "video")] {
                let lhs = try XCTUnwrap(cluster.element(clusterId))
                let rhs = try XCTUnwrap(single.element(singleId))
                XCTAssertEqual(lhs.style.scale, rhs.style.scale, legacyBehaviors[0])
                XCTAssertEqual(lhs.style.opacity, rhs.style.opacity, legacyBehaviors[0])
                XCTAssertEqual(lhs.style.blur, rhs.style.blur, legacyBehaviors[0])
                XCTAssertEqual(lhs.style.animationCurve, rhs.style.animationCurve, legacyBehaviors[0])
                let frame = cluster.frameInRoot(lhs)
                XCTAssertEqual(frame, CGRect(x: 5, y: 5, width: 30, height: 30), legacyBehaviors[0])
            }
        }
        let voice = try XCTUnwrap(cluster.element("glyph.voice"))
        let standaloneVoice = try XCTUnwrap(single.element("voice"))
        let shapes = voice.children.filter { $0.kind == .svg }
        let standaloneShapes = standaloneVoice.children.filter { $0.kind == .svg }
        XCTAssertEqual(shapes.count, 2, legacyBehaviors[4])
        XCTAssertEqual(shapes.map { $0.style.vector?.digest }, standaloneShapes.map { $0.style.vector?.digest }, legacyBehaviors[4])
        XCTAssertEqual(shapes.map { $0.style.stroke }, standaloneShapes.map { $0.style.stroke }, legacyBehaviors[4])
        guard case let .record(stroke)? = shapes.first?.style.stroke else {
            return XCTFail("The microphone holder is missing its stroke trim")
        }
        XCTAssertEqual(stroke["start"]?.asDouble, 0.2533)
        XCTAssertEqual(stroke["end"]?.asDouble, 0.7463)
    }

    func testStopCancelAndSlowMatchTheirDocuments() throws {
        let cluster = try ChatInputDrawingFlow("sendcluster")
        let stop = part(["icon": .string("chatCluster:stop:1"), "iconX": .double(13), "iconY": .double(13), "iconW": .double(14), "iconH": .double(14), "mirror": .bool(false)])
        let cancel = part(["icon": .string("chatCluster:cancel:1"), "w": .double(16), "h": .double(16), "x": .double(12), "y": .double(12), "iconW": .double(16), "iconH": .double(16)])
        let slow = part(["x": .double(-6), "w": .double(52), "text": .string("0:42"), "color": .string("#9e9e9eff"), "tx": .double(10), "ty": .double(12)])
        XCTAssertTrue(cluster.runtime.handle("parts", parts(stop: stop, cancel: cancel, slow: slow)))
        cluster.layout(size: CGSize(width: 40, height: 40))
        XCTAssertEqual(cluster.frameInRoot(try XCTUnwrap(cluster.element("stop.icon"))), CGRect(x: 13, y: 13, width: 14, height: 14), legacyBehaviors[0])
        XCTAssertEqual(cluster.frameInRoot(try XCTUnwrap(cluster.element("cancel.icon"))), CGRect(x: 12, y: 12, width: 16, height: 16), legacyBehaviors[0])
        let timer = try XCTUnwrap(cluster.element("timer"))
        XCTAssertEqual(timer.style.text, "0:42", legacyBehaviors[0])
        XCTAssertEqual(timer.style.lineLimit, 1, legacyBehaviors[0])
        XCTAssertEqual(cluster.frameInRoot(timer).origin, CGPoint(x: 4, y: 12), legacyBehaviors[0])

        let single = try ChatInputDrawingFlow("slowmode")
        single.update(.record(LoomRecord(["text": .string("0:42"), "color": .string("#9e9e9eff"), "x": .double(10), "y": .double(12), "w": .double(52), "h": .double(40)])), size: CGSize(width: 52, height: 40))
        let reference = try XCTUnwrap(single.element("timer"))
        XCTAssertEqual(timer.style.foreground, reference.style.foreground, legacyBehaviors[0])
        XCTAssertEqual(timer.frame.size, reference.frame.size, legacyBehaviors[0])
    }

    func testPartTransitionsAndPress() throws {
        let cluster = try ChatInputDrawingFlow("sendcluster")
        let scale: [Value] = (0 ... 60).map { .double($0 == 0 ? 0.1 : 1) }
        let times: [Value] = (0 ... 60).map { .double(Double($0) / 60) }
        let bounce = part(["fo": .list([.double(0), .double(1)]), "fd": .double(0.1), "fs": .double(500), "bs": .list(scale), "bt": .list(times), "bd": .double(0.6), "bsince": .double(500), "mirror": .bool(false)])
        let fading = part(["on": .bool(false), "fo": .list([.double(1), .double(0)]), "fd": .double(0.2), "fs": .double(500), "mirror": .bool(true), "pressed": .bool(true)])
        XCTAssertTrue(cluster.runtime.handle("parts", parts(stop: bounce, cancel: fading)))
        cluster.layout(size: CGSize(width: 40, height: 40))
        let stop = try XCTUnwrap(cluster.element("stop"))
        XCTAssertEqual(stop.style.opacity, 1, legacyBehaviors[1])
        XCTAssertEqual(stop.style.keyframes?.values["opacity"], [0, 1], legacyBehaviors[1])
        XCTAssertEqual(stop.style.keyframes?.duration ?? 0, 0.1, accuracy: 0.001, legacyBehaviors[1])
        XCTAssertEqual(stop.style.keyframes?.since, 500, legacyBehaviors[1])
        let bounceFrames = try XCTUnwrap(cluster.element("stop.bounce")?.style.keyframes)
        XCTAssertEqual(bounceFrames.values["scale"]?.first, 0.1, legacyBehaviors[1])
        XCTAssertEqual(bounceFrames.values["scale"]?.last, 1, legacyBehaviors[1])
        XCTAssertEqual(bounceFrames.duration, 0.6, accuracy: 0.001, legacyBehaviors[1])
        XCTAssertEqual(try XCTUnwrap(cluster.element("stop.press")).style.scale, 1, legacyBehaviors[2])
        let cancel = try XCTUnwrap(cluster.element("cancel"))
        XCTAssertEqual(cancel.style.opacity, 0, legacyBehaviors[1])
        XCTAssertEqual(cancel.style.keyframes?.values["opacity"], [1, 0], legacyBehaviors[1])
        XCTAssertEqual(cancel.style.keyframes?.duration ?? 0, 0.2, accuracy: 0.001, legacyBehaviors[1])
        let press = try XCTUnwrap(cluster.element("cancel.press"))
        XCTAssertEqual(press.style.scale, 1.03, accuracy: 0.0001, legacyBehaviors[2])
        let curve = try XCTUnwrap(press.style.animationCurve)
        guard case let .spring(mass, stiffness, damping, _) = curve.kind else {
            return XCTFail(legacyBehaviors[2])
        }
        XCTAssertEqual(mass, 5, legacyBehaviors[2])
        XCTAssertEqual(stiffness, 900, legacyBehaviors[2])
        XCTAssertEqual(damping, 88, legacyBehaviors[2])
        XCTAssertEqual(curve.duration, 0.3, accuracy: 0.001, legacyBehaviors[2])
        XCTAssertNil(cluster.element("send"), legacyBehaviors[0])
        XCTAssertNil(cluster.element("voice"), legacyBehaviors[0])
    }

    func testClusterIsDrawingOnly() throws {
        let cluster = try ChatInputDrawingFlow("sendcluster")
        XCTAssertTrue(cluster.runtime.handle("sendBuild", [sendRecord(), capsule(), .bool(true), .bool(false), part()]))
        XCTAssertTrue(cluster.runtime.handle("parts", parts(voice: part(), send: part(), stop: part(), cancel: part(), slow: part())))
        cluster.layout(size: CGSize(width: 40, height: 40))
        XCTAssertEqual(cluster.root.style.accessibilityRole, "none", legacyBehaviors[5])
        cluster.assertDrawingOnly(legacyBehaviors[5], functions: Set(LoomTelegramLibraries.chatInputSend.functions.map(\.name)))
    }
}
