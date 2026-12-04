import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputRecordingControlsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Audio trim: an accent selection from the left handle's minX to the right handle's maxX, rounded by half the scrubber height, under the waveform; no dims",
        "Video trim: black 0.5 dims outside the handles, clipped to the scrubber's rounded rect; no selection; each handle fills its half of an accent capsule twice its width",
        "Handle grips: 3 x 12 pt, radius 1.5, 8 pt from the outer edge (10 pt in video), vertically centred and snapped down on backing pixels; underSelectedColor for audio, white for video",
        "Recordings shorter than 2 s hide both handles",
        "Trim frames follow the scrubber's layout transition: the TGUIKit spring (mass 3, stiffness 1000, damping 500 over 0.5 s, sped to the transition) or its timing curve; immediate updates don't animate",
        "The waveform spans the scrubber minus 16 pt each side and is absent without a waveform",
        "Recorder glyph: the state icon (mic, camera or send) centred in the 100 pt overlay, fading out while the transcribe lines fade in and scale from 0.6 to 1 with the swipe",
        "Starting transcription animates the lines to full opacity and scale and the icon out with the composer transition; ending it resets them without animation",
        "The recording control drawings are decorative: clicks, drags, cursors and VoiceOver stay on the native controls",
    ]

    private let hostOnlyBehaviors = [
        "The native seek area and the two handles keep their mouse tracking, resize cursors and hit slop above the Loom drawing; the play pill keeps its native glass and press scale",
        "The lock control keeps its native glass and bundle Lottie frames scrubbed by the drag; the round buttons and delete keep native glass, press scale and clicks with Loom icons",
        "Video thumbnails stay native under the Loom trim drawing",
    ]

    private let size = CGSize(width: 300, height: 34)

    private func trimRecord(video: Bool, handles: Bool = true, left: CGFloat = 20, right: CGFloat = 200, wave: Bool = true) -> Value {
        let hw: CGFloat = 16
        return .record(LoomRecord([
            "w": .double(Double(size.width)), "h": .double(Double(size.height)), "r": .double(Double(size.height / 2)),
            "video": .bool(video), "handles": .bool(handles), "hw": .double(Double(hw)),
            "leftX": .double(Double(left)), "rightX": .double(Double(right)),
            "selX": .double(Double(left)), "selW": .double(Double(right + hw - left)),
            "dimL": .double(Double(left + hw)), "dimR": .double(Double(right)),
            "dim": .string("#00000080"), "accent": .string("#3390ecff"), "grip": .string(video ? "#ffffffff" : "#fefefeff"),
            "gripOffset": .double(video ? 10 : 8), "gripY": .double(11),
            "wave": .bool(wave), "peaks": .list(wave ? [.double(0.5), .double(1), .double(0.25)] : []),
            "waveX": .double(16), "waveW": .double(Double(size.width - 32)),
            "lo": .double(Double(left + hw - 16)), "hi": .double(Double(right - 16)),
            "outside": .string("#60708066"), "unplayed": .string("#ffffff80"), "played": .string("#ffffffff"),
        ]))
    }

    func testAudioTrimDrawsSelectionWaveAndGrips() throws {
        let flow = try ChatInputDrawingFlow("recording.trim")
        flow.update(trimRecord(video: false), size: size)
        let selection = try XCTUnwrap(flow.element("selection"), legacyBehaviors[0])
        XCTAssertEqual(flow.frameInRoot(selection), CGRect(x: 20, y: 0, width: 196, height: 34), legacyBehaviors[0])
        XCTAssertEqual(selection.style.cornerRadius, 17, legacyBehaviors[0])
        XCTAssertEqual(selection.style.background, .rgba(0x3390_ecff), legacyBehaviors[0])
        XCTAssertNil(flow.element("dims"), legacyBehaviors[0])

        let wave = try XCTUnwrap(flow.element("wave"), legacyBehaviors[5])
        XCTAssertEqual(wave.kind, .waveform, legacyBehaviors[5])
        XCTAssertEqual(flow.frameInRoot(wave), CGRect(x: 16, y: 0, width: 268, height: 34), legacyBehaviors[5])

        let left = try XCTUnwrap(flow.element("handle.left"), legacyBehaviors[2])
        XCTAssertEqual(flow.frameInRoot(left), CGRect(x: 20, y: 0, width: 16, height: 34), legacyBehaviors[2])
        XCTAssertTrue(left.style.clip, legacyBehaviors[2])
        let leftGrip = try XCTUnwrap(flow.element("grip.left"), legacyBehaviors[2])
        XCTAssertEqual(flow.frameInRoot(leftGrip), CGRect(x: 28, y: 11, width: 3, height: 12), legacyBehaviors[2])
        XCTAssertEqual(leftGrip.style.cornerRadius, 1.5, legacyBehaviors[2])
        XCTAssertEqual(leftGrip.style.background, .rgba(0xfefe_feff), legacyBehaviors[2])
        let rightGrip = try XCTUnwrap(flow.element("grip.right"), legacyBehaviors[2])
        XCTAssertEqual(flow.frameInRoot(rightGrip), CGRect(x: 205, y: 11, width: 3, height: 12), legacyBehaviors[2])
        XCTAssertNil(flow.element("fill.left"), legacyBehaviors[1])
        XCTAssertEqual(flow.root.style.accessibilityRole, "none", legacyBehaviors[8])
        flow.assertDrawingOnly(legacyBehaviors[8])
    }

    func testVideoTrimDrawsDimsAndCapsuleHalves() throws {
        let flow = try ChatInputDrawingFlow("recording.trim")
        flow.update(trimRecord(video: true, wave: false), size: size)
        XCTAssertNil(flow.element("selection"), legacyBehaviors[1])
        XCTAssertNil(flow.element("wave"), legacyBehaviors[5])
        let dims = try XCTUnwrap(flow.element("dims"), legacyBehaviors[1])
        XCTAssertTrue(dims.style.clip, legacyBehaviors[1])
        XCTAssertEqual(dims.style.cornerRadius, 17, legacyBehaviors[1])
        let dimLeft = try XCTUnwrap(flow.element("dim.left"), legacyBehaviors[1])
        XCTAssertEqual(flow.frameInRoot(dimLeft), CGRect(x: 0, y: 0, width: 36, height: 34), legacyBehaviors[1])
        XCTAssertEqual(dimLeft.style.background, .rgba(0x0000_0080), legacyBehaviors[1])
        let dimRight = try XCTUnwrap(flow.element("dim.right"), legacyBehaviors[1])
        XCTAssertEqual(flow.frameInRoot(dimRight), CGRect(x: 200, y: 0, width: 100, height: 34), legacyBehaviors[1])

        let fillLeft = try XCTUnwrap(flow.element("fill.left"), legacyBehaviors[1])
        XCTAssertEqual(fillLeft.frame.size, CGSize(width: 32, height: 34), legacyBehaviors[1])
        XCTAssertEqual(fillLeft.style.offsetX, 0, legacyBehaviors[1])
        XCTAssertEqual(fillLeft.style.cornerRadius, 17, legacyBehaviors[1])
        let fillRight = try XCTUnwrap(flow.element("fill.right"), legacyBehaviors[1])
        XCTAssertEqual(fillRight.style.offsetX, -16, legacyBehaviors[1])

        let leftGrip = try XCTUnwrap(flow.element("grip.left"), legacyBehaviors[2])
        XCTAssertEqual(flow.frameInRoot(leftGrip), CGRect(x: 30, y: 11, width: 3, height: 12), legacyBehaviors[2])
        XCTAssertEqual(leftGrip.style.background, .rgba(0xffff_ffff), legacyBehaviors[2])
        let rightGrip = try XCTUnwrap(flow.element("grip.right"), legacyBehaviors[2])
        XCTAssertEqual(flow.frameInRoot(rightGrip), CGRect(x: 203, y: 11, width: 3, height: 12), legacyBehaviors[2])
        flow.assertDrawingOnly(legacyBehaviors[8])
    }

    func testShortRecordingHidesHandles() throws {
        let flow = try ChatInputDrawingFlow("recording.trim")
        flow.update(trimRecord(video: false, handles: false), size: size)
        XCTAssertNil(flow.element("handle.left"), legacyBehaviors[3])
        XCTAssertNil(flow.element("handle.right"), legacyBehaviors[3])
        XCTAssertNotNil(flow.element("selection"), legacyBehaviors[3])
    }

    func testTrimFramesFollowTheLayoutTransition() throws {
        let flow = try ChatInputDrawingFlow("recording.trim")
        flow.update(trimRecord(video: false), size: size)
        let immediate = try XCTUnwrap(flow.element("selection"))
        XCTAssertEqual(immediate.style.animation, 0, legacyBehaviors[4])
        XCTAssertNil(immediate.style.animationCurve, legacyBehaviors[4])

        let spring: Value = .record(LoomRecord(["mass": .double(3), "stiffness": .double(1000), "damping": .double(500), "springDuration": .double(0.5), "duration": .double(0.3)]))
        XCTAssertTrue(flow.runtime.handle("motion", [spring]), legacyBehaviors[4])
        flow.update(trimRecord(video: false, left: 40), size: size)
        for id in ["selection", "handle.left", "handle.right", "wave"] {
            let element = try XCTUnwrap(flow.element(id), id)
            XCTAssertEqual(element.style.animation, 0.3, accuracy: 0.0001, "\(id): \(legacyBehaviors[4])")
            XCTAssertEqual(element.style.animationCurve?.kind, .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), "\(id): \(legacyBehaviors[4])")
        }
        XCTAssertEqual(flow.frameInRoot(try XCTUnwrap(flow.element("selection"))), CGRect(x: 40, y: 0, width: 176, height: 34), legacyBehaviors[4])

        let easeOut: Value = .record(LoomRecord(["duration": .double(0.2), "curve": .string("easeOut")]))
        XCTAssertTrue(flow.runtime.handle("motion", [easeOut]), legacyBehaviors[4])
        flow.layout(size: size)
        let eased = try XCTUnwrap(flow.element("handle.left"))
        XCTAssertEqual(eased.style.animation, 0.2, accuracy: 0.0001, legacyBehaviors[4])
        XCTAssertEqual(eased.style.animationCurve?.kind, .timing("easeOut"), legacyBehaviors[4])

        XCTAssertTrue(flow.runtime.handle("motion", [.double(0)]), legacyBehaviors[4])
        flow.layout(size: size)
        XCTAssertEqual(try XCTUnwrap(flow.element("handle.left")).style.animation, 0, legacyBehaviors[4])
    }

    func testProgressMovesWithoutRebuildingTheTrim() throws {
        let flow = try ChatInputDrawingFlow("recording.trim")
        flow.update(trimRecord(video: false), size: size)
        let trim = flow.runtime.value(of: "t")
        for position in [4.0, 120.0, 184.0] {
            XCTAssertTrue(flow.runtime.handle("progress", [.double(position)]), legacyBehaviors[5])
            flow.layout(size: size)
            XCTAssertEqual(try XCTUnwrap(flow.element("wave")).style.progress, position, legacyBehaviors[5])
            XCTAssertEqual(flow.runtime.value(of: "t"), trim, legacyBehaviors[5])
        }
    }

    private func glyphRecord(send: Double, lines: Double, scale: Double, state: String = "chatRecGlyph:state:1") -> Value {
        .record(LoomRecord([
            "state": .string(state), "stateX": .double(39), "stateY": .double(39), "stateW": .double(22), "stateH": .double(22),
            "lines": .string("chatRecGlyph:lines:2"), "linesX": .double(35), "linesY": .double(35), "linesW": .double(30), "linesH": .double(30),
            "send": .double(send), "linesOpacity": .double(lines), "linesScale": .double(scale),
            "w": .double(100), "h": .double(100),
        ]))
    }

    func testGlyphCrossfadesWithTheTranscribeSwipe() throws {
        let flow = try ChatInputDrawingFlow("recording.glyph")
        let overlay = CGSize(width: 100, height: 100)
        flow.update(glyphRecord(send: 1, lines: 0, scale: 1), size: overlay)
        let state = try XCTUnwrap(flow.element("state"), legacyBehaviors[6])
        XCTAssertEqual(state.kind, .image, legacyBehaviors[6])
        XCTAssertEqual(flow.frameInRoot(state), CGRect(x: 39, y: 39, width: 22, height: 22), legacyBehaviors[6])
        XCTAssertEqual(state.style.opacity, 1, legacyBehaviors[6])
        let lines = try XCTUnwrap(flow.element("lines"), legacyBehaviors[6])
        XCTAssertEqual(flow.frameInRoot(lines), CGRect(x: 35, y: 35, width: 30, height: 30), legacyBehaviors[6])
        XCTAssertEqual(lines.style.opacity, 0, legacyBehaviors[6])

        for progress in [0.25, 0.5, 1.0] {
            flow.update(glyphRecord(send: 1 - progress, lines: progress, scale: 0.6 + 0.4 * progress), size: overlay)
            XCTAssertEqual(try XCTUnwrap(flow.element("state")).style.opacity, CGFloat(1 - progress), accuracy: 0.0001, legacyBehaviors[6])
            let swiped = try XCTUnwrap(flow.element("lines"))
            XCTAssertEqual(swiped.style.opacity, CGFloat(progress), accuracy: 0.0001, legacyBehaviors[6])
            XCTAssertEqual(swiped.style.scale, CGFloat(0.6 + 0.4 * progress), accuracy: 0.0001, legacyBehaviors[6])
            XCTAssertEqual(swiped.style.animation, 0, legacyBehaviors[6])
        }
        flow.update(glyphRecord(send: 1, lines: 0, scale: 1, state: "chatRecGlyph:state:3"), size: overlay)
        XCTAssertEqual(try XCTUnwrap(flow.element("state")).style.image, "chatRecGlyph:state:3", legacyBehaviors[6])
        XCTAssertEqual(flow.root.style.accessibilityRole, "none", legacyBehaviors[8])
        flow.assertDrawingOnly(legacyBehaviors[8])
    }

    func testTranscriptionStartAnimatesAndEndResets() throws {
        let flow = try ChatInputDrawingFlow("recording.glyph")
        let overlay = CGSize(width: 100, height: 100)
        flow.update(glyphRecord(send: 0.6, lines: 0.4, scale: 0.76), size: overlay)
        let spring: Value = .record(LoomRecord(["mass": .double(3), "stiffness": .double(1000), "damping": .double(500), "springDuration": .double(0.5), "duration": .double(0.35)]))
        XCTAssertTrue(flow.runtime.handle("motion", [spring]), legacyBehaviors[7])
        flow.update(glyphRecord(send: 0, lines: 1, scale: 1), size: overlay)
        for id in ["state", "lines"] {
            let element = try XCTUnwrap(flow.element(id))
            XCTAssertEqual(element.style.animation, 0.35, accuracy: 0.0001, "\(id): \(legacyBehaviors[7])")
        }
        XCTAssertEqual(try XCTUnwrap(flow.element("lines")).style.scale, 1, legacyBehaviors[7])
        XCTAssertEqual(try XCTUnwrap(flow.element("state")).style.opacity, 0, legacyBehaviors[7])

        XCTAssertTrue(flow.runtime.handle("motion", [.double(0)]), legacyBehaviors[7])
        flow.update(glyphRecord(send: 1, lines: 0, scale: 1), size: overlay)
        let reset = try XCTUnwrap(flow.element("lines"))
        XCTAssertEqual(reset.style.animation, 0, legacyBehaviors[7])
        XCTAssertEqual(reset.style.opacity, 0, legacyBehaviors[7])
    }

    func testDocumentsAreSelfContained() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        let libraries = LoomTelegramLibraries.registry()
        let allowedMeta: Set<String> = ["background", "acceptsFocus", "structuralAnimation"]
        for name in ["recording.trim", "recording.glyph"] {
            let sourceURL = directory.appendingPathComponent("chat.input.\(name).loom")
            let bundledURL = sourceURL.deletingPathExtension().appendingPathExtension("loomb")
            let source = try String(contentsOf: sourceURL, encoding: .utf8)
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
            let bundled = try Document(data: try LoomScreenBuild.binary(at: bundledURL, profile: .telegram))
            for (file, document) in [(sourceURL.lastPathComponent, compiled), (bundledURL.lastPathComponent, bundled)] {
                XCTAssertTrue(document.functions.isEmpty, "\(file): \(legacyBehaviors[8])")
                XCTAssertFalse(document.handlers.contains { $0.name == "appear" }, "\(file): no appear handler")
                XCTAssertTrue(allowedMeta.isSuperset(of: document.meta.keys), "\(file): unsupported metadata \(document.meta.keys)")
            }
        }
    }
}
