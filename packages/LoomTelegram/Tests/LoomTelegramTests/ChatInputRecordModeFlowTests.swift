import Foundation
import LoomCore
import XCTest

final class ChatInputRecordModeFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The microphone holder, capsule and stem, and the video outline and lens use 30 × 30 canvases, no fill, and 1.2 pt round-capped strokes in the theme text color",
        "The microphone holder shows only the stroke from 0.2533 to 0.7463. The microphone body and camera use their full outlines",
        "Voice mode shows the microphone and video mode shows the camera. The active pose is scale 1, opacity 1 and blur 0. The inactive pose is scale 0.5, opacity 0 and blur 5",
        "Both directions use the same undelayed spring with mass 1, stiffness 555.027 and damping 47.118",
        "The glyph is a clear, non-focusable decoration with no separate VoiceOver label or gesture handlers",
    ]

    private let hostOnlyBehaviors = [
        "The 30 pt canvas starts at (5, 5) in the 40 pt voice button, and the native layer uses the current backing scale",
        "First display, theme updates with the same mode, and nonanimated changes set the pose immediately. Animated changes spring scale, opacity and blur for their settling duration, resume from visible opacity on reversal, and clear blur filters on completion",
        "Click toggles the saved voice/video mode and shows the mode tooltip unless the assistant layout is active. Long press starts recording with the control and long-press source. The context menu requests transcription languages",
        "The native button exposes Voice message or Video message, a mode-switch hint and a Record action that starts locked recording",
    ]

    private let canvas = CGSize(width: 30, height: 30)

    private func update(_ flow: ChatInputDrawingFlow, video: Bool, color: String) {
        let record: Value = .record(LoomRecord(["video": .bool(video), "color": .string(color)]))
        flow.update(record, size: canvas)
        XCTAssertEqual(flow.runtime.value(of: "s"), record, legacyBehaviors[2])
    }

    func testVoiceVideoThemeChangeAndReturnToVoice() throws {
        let flow = try ChatInputDrawingFlow("recordmode")
        let updates: [(Bool, String, UInt32)] = [
            (false, "#222222ff", 0x2222_22ff),
            (true, "#222222ff", 0x2222_22ff),
            (true, "#eeeeeeff", 0xeeee_eeff),
            (false, "#eeeeeeff", 0xeeee_eeff),
        ]
        for (videoMode, color, rgba) in updates {
            update(flow, video: videoMode, color: color)
            let voice = try XCTUnwrap(flow.element("voice"))
            let video = try XCTUnwrap(flow.element("video"))
            XCTAssertEqual(flow.root.style.width, 30, legacyBehaviors[0])
            XCTAssertEqual(flow.root.style.height, 30, legacyBehaviors[0])
            for (glyph, active) in [(voice, !videoMode), (video, videoMode)] {
                XCTAssertEqual(flow.frameInRoot(glyph), CGRect(origin: .zero, size: canvas), legacyBehaviors[0])
                XCTAssertEqual(glyph.style.scale, active ? 1 : 0.5, legacyBehaviors[2])
                XCTAssertEqual(glyph.style.opacity, active ? 1 : 0, legacyBehaviors[2])
                XCTAssertEqual(glyph.style.blur, active ? 0 : 5, legacyBehaviors[2])
                let curve = try XCTUnwrap(glyph.style.animationCurve)
                XCTAssertEqual(curve.kind, .spring(mass: 1, stiffness: 555.027, damping: 47.118), legacyBehaviors[3])
                XCTAssertEqual(curve.delay, 0, legacyBehaviors[3])
            }
            XCTAssertEqual(voice.children.map { $0.style.foreground }, [.rgba(rgba), .rgba(rgba)], legacyBehaviors[0])
            XCTAssertEqual(video.style.foreground, .rgba(rgba), legacyBehaviors[0])
        }
        XCTAssertEqual(flow.root.style.accessibilityRole, "none", legacyBehaviors[4])
        flow.assertDrawingOnly(legacyBehaviors[4])
    }

    func testMicrophoneAndCameraVectors() throws {
        let flow = try ChatInputDrawingFlow("recordmode")
        update(flow, video: false, color: "#222222ff")
        let voice = try XCTUnwrap(flow.element("voice"))
        let holder = try XCTUnwrap(voice.children.first)
        let body = try XCTUnwrap(voice.children.dropFirst().first)
        let camera = try XCTUnwrap(flow.element("video"))
        let holderVector = try vector(holder, in: flow)
        let bodyVector = try vector(body, in: flow)
        let cameraVector = try vector(camera, in: flow)

        XCTAssertEqual(holder.style.stroke, .record(LoomRecord(["start": .double(0.2533), "end": .double(0.7463)])), legacyBehaviors[1])
        XCTAssertEqual(body.style.stroke, .null, legacyBehaviors[1])
        XCTAssertEqual(camera.style.stroke, .null, legacyBehaviors[1])

        let holderCurves: [Float] = [
            15, 6,
            12.116, 6, 10.674, 6, 9.562, 6.536,
            8.458, 7.068, 7.568, 7.958, 7.036, 9.062,
            6.5, 10.174, 6.5, 11.616, 6.5, 14.5,
            6.5, 16.493, 7.165, 17.995, 7.795, 19.052,
            8.425, 20.109, 9.585, 21.137, 10.414, 21.672,
            11.243, 22.207, 12.542, 23, 15, 23,
            17.458, 23, 18.821, 22.154, 19.614, 21.672,
            20.407, 21.19, 21.839, 19.679, 22.19, 19.052,
            22.541, 18.425, 23.5, 16.93, 23.5, 14.5,
            23.5, 11.616, 23.5, 10.174, 22.964, 9.062,
            22.432, 7.958, 21.542, 7.068, 20.438, 6.536,
            19.326, 6, 17.884, 6, 15, 6,
        ]
        let cameraCurves: [Float] = [
            15, 4,
            11.268, 4, 9.402, 4, 7.963, 4.693,
            6.534, 5.381, 5.381, 6.534, 4.693, 7.963,
            4, 9.402, 4, 11.268, 4, 15,
            4, 18.732, 4, 20.598, 4.693, 22.037,
            5.381, 23.466, 6.534, 24.619, 7.963, 25.307,
            9.402, 26, 11.268, 26, 15, 26,
            18.732, 26, 20.598, 26, 22.037, 25.307,
            23.466, 24.619, 24.619, 23.466, 25.307, 22.037,
            26, 20.598, 26, 18.732, 26, 15,
            26, 11.268, 26, 9.402, 25.307, 7.963,
            24.619, 6.534, 23.466, 5.381, 22.037, 4.693,
            20.598, 4, 18.732, 4, 15, 4,
        ]
        let outline = [VectorVerb.move] + Array(repeating: .cubic, count: 12) + [.close]
        XCTAssertEqual(holderVector.verbs, outline.map(\.rawValue), legacyBehaviors[0])
        XCTAssertEqual(holderVector.points, holderCurves, legacyBehaviors[0])
        let lens = [VectorVerb.move] + Array(repeating: .cubic, count: 4) + [.close]
        XCTAssertEqual(cameraVector.verbs, (outline + lens).map(\.rawValue), legacyBehaviors[0])
        XCTAssertEqual(Array(cameraVector.points.prefix(cameraCurves.count)), cameraCurves, legacyBehaviors[0])
        XCTAssertEqual(bounds(of: cameraVector.points.dropFirst(cameraCurves.count)), CGRect(x: 10, y: 10, width: 10, height: 10), legacyBehaviors[0])
        XCTAssertEqual(bounds(of: bodyVector.points.dropLast(4)), CGRect(x: 10.5, y: 4, width: 9, height: 15), legacyBehaviors[0])
        XCTAssertEqual(bodyVector.verbs.filter { $0 == VectorVerb.cubic.rawValue }.count, 4, legacyBehaviors[0])
        XCTAssertEqual(Array(bodyVector.verbs.suffix(2)), [VectorVerb.move, .line].map(\.rawValue), legacyBehaviors[0])
        XCTAssertEqual(Array(bodyVector.points.suffix(4)), [15, 27, 15, 23], legacyBehaviors[0])
    }

    private func vector(_ element: Element, in flow: ChatInputDrawingFlow) throws -> VectorContent {
        XCTAssertEqual(element.kind, .svg, legacyBehaviors[0])
        XCTAssertEqual(flow.frameInRoot(element), CGRect(origin: .zero, size: canvas), legacyBehaviors[0])
        XCTAssertEqual(element.style.rasterize, .bool(false), legacyBehaviors[0])
        let vector = try XCTUnwrap(element.style.vector)
        XCTAssertEqual(vector.size, canvas, legacyBehaviors[0])
        XCTAssertEqual(vector.content.viewBox, [0, 0, 30, 30], legacyBehaviors[0])
        XCTAssertEqual(vector.content.nodes.count, 1, legacyBehaviors[0])
        let shape = try XCTUnwrap(vector.content.nodes.first)
        XCTAssertEqual(shape.stroke, .current, legacyBehaviors[0])
        XCTAssertEqual(shape.fill, VectorPaint.none, legacyBehaviors[0])
        XCTAssertEqual(shape.strokeWidth, 1.2, legacyBehaviors[0])
        XCTAssertEqual(shape.cap, 1, legacyBehaviors[0])
        return vector.content
    }

    private func bounds(of coordinates: ArraySlice<Float>) -> CGRect {
        let points = stride(from: coordinates.startIndex, to: coordinates.endIndex - 1, by: 2).map {
            CGPoint(x: CGFloat(coordinates[$0]), y: CGFloat(coordinates[$0 + 1]))
        }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return .null }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
