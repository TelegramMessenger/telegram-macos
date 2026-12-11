import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class DesktopCapturerFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "open: the microphone starts at !microIsOff and an initial on state is saved (FastSettings.updateVCShareMicro): testInitiallyUnmutedPersistsAndSharingReturnsLatestSourceWithMicrophoneChoice",
        "updateDefaultMuted follows the call's mute state until the user toggles the microphone, saving each change: testMicrophoneStartsAtCallDefaultAndTracksChangesUntilManuallyToggled",
        "the microphone button toggles, saves and plays the mute or unmute animation: testMicrophoneStartsAtCallDefaultAndTracksChangesUntilManuallyToggled",
        "selecting a screen, window or camera in the strip swaps the native preview (desktopCapturer.preview): testInitiallyUnmutedPersistsAndSharingReturnsLatestSourceWithMicrophoneChoice",
        "Share is enabled only for an available source and returns the selected source with the microphone choice: testInitiallyUnmutedPersistsAndSharingReturnsLatestSourceWithMicrophoneChoice, testNoSourceOrPermissionDisablesShareAndTheMatchingSystemSettingsLinkOpens",
        "Cancel closes the window without selecting: testCancelDismissesWithoutSelectingAndShareCanReturnMutedChoice",
        "a call that asks for the picker again brings the same window back, and its Cancel and Share work again: testCancelDismissesWithoutSelectingAndShareCanReturnMutedChoice",
        "without access the preview shows the unavailable text, and its System Settings link opens Screen Recording or Camera: testNoSourceOrPermissionDisablesShareAndTheMatchingSystemSettingsLinkOpens",
        "the title, the 660x360 preview, the 90 pt strip and the Cancel and Share buttons keep their legacy places: testChromeLeavesTheNativePreviewAndSourceStripAtTheirLegacyPositions",
        "the title and permission message round each center to the nearest whole point: testChromeLeavesTheNativePreviewAndSourceStripAtTheirLegacyPositions",
        "button labels round the horizontal center and floor the vertical center: testChromeLeavesTheNativePreviewAndSourceStripAtTheirLegacyPositions",
        "closing the window stops the selection and mute subscriptions: testPickerReleasesItsSelectionAndMuteSubscriptions",
    ]

    func testMicrophoneStartsAtCallDefaultAndTracksChangesUntilManuallyToggled() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(runtime.value(of: "micOn"), .bool(false))
        XCTAssertEqual(calls.microphoneWrites, [])
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "desktopCapturer:microphone:mute:still" })

        try XCTUnwrap(calls.publishDefaultMuted)(.bool(false))
        XCTAssertEqual(runtime.value(of: "micOn"), .bool(true))
        XCTAssertEqual(calls.microphoneWrites, [true])
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "desktopCapturer:microphone:unmute:play" })

        try XCTUnwrap(calls.publishDefaultMuted)(.bool(true))
        XCTAssertEqual(runtime.value(of: "micOn"), .bool(false))
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "desktopCapturer:microphone:mute:play" })
        try tap("microphone", in: runtime)
        XCTAssertEqual(runtime.value(of: "micOverridden"), .bool(true))
        XCTAssertEqual(runtime.value(of: "micOn"), .bool(true))
        try XCTUnwrap(calls.publishDefaultMuted)(.bool(false))
        try XCTUnwrap(calls.publishDefaultMuted)(.bool(true))
        XCTAssertEqual(runtime.value(of: "micOn"), .bool(true))
        XCTAssertEqual(calls.microphoneWrites, [true, false, true])
        XCTAssertEqual(calls.results, [])
    }

    func testInitiallyUnmutedPersistsAndSharingReturnsLatestSourceWithMicrophoneChoice() throws {
        let calls = Calls()
        let runtime = try screen(calls, initiallyMuted: false)
        XCTAssertEqual(calls.microphoneWrites, [true])
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "desktopCapturer:microphone:unmute:play" })
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "desktopCapturer:strip" })

        try XCTUnwrap(calls.publishSelection)(selection("desktop:display", kind: "screen"))
        try XCTUnwrap(calls.publishSelection)(selection("camera:front", kind: "camera"))
        XCTAssertEqual(calls.previews, [.string("desktop:display"), .string("camera:front")])
        XCTAssertFalse(try element("share", in: runtime).style.disabled)
        try tap("share", in: runtime)
        XCTAssertEqual(calls.results, [.record(["id": .string("camera:front"), "microphone": .bool(true)])])
    }

    func testCancelDismissesWithoutSelectingAndShareCanReturnMutedChoice() throws {
        let calls = Calls()
        let runtime = try screen(calls, initiallyMuted: false)
        try XCTUnwrap(calls.publishSelection)(selection("desktop:window", kind: "screen"))
        try tap("microphone", in: runtime)
        try tap("cancel", in: runtime)
        XCTAssertEqual(calls.results, [.null])
        XCTAssertEqual(calls.microphoneWrites, [true, false])
        XCTAssertEqual(runtime.value(of: "micOverridden"), .bool(true))
        try tap("share", in: runtime)
        XCTAssertEqual(calls.results, [.null, .record(["id": .string("desktop:window"), "microphone": .bool(false)])])

        let shareCalls = Calls()
        let shareRuntime = try screen(shareCalls)
        try XCTUnwrap(shareCalls.publishSelection)(selection("desktop:window", kind: "screen"))
        try tap("share", in: shareRuntime)
        XCTAssertEqual(shareCalls.results, [.record(["id": .string("desktop:window"), "microphone": .bool(false)])])
    }

    func testNoSourceOrPermissionDisablesShareAndTheMatchingSystemSettingsLinkOpens() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(try element("share", in: runtime).style.disabled)
        try tap("share", in: runtime)
        XCTAssertTrue(calls.results.isEmpty)

        let publish = try XCTUnwrap(calls.publishSelection)
        publish(selection("desktop:display", kind: "screen", available: false))
        XCTAssertTrue(try element("share", in: runtime).style.disabled)
        let screenMessage = LoomSpans.parse(try element("unavailable", in: runtime).style.spans)
        XCTAssertEqual(screenMessage.string, "Screen access is needed in System Settings.")
        XCTAssertEqual(screenMessage.links.map { $0.target }, ["screen"])
        XCTAssertEqual(screenMessage.runs.first(where: { $0.link == "screen" })?.color, .token("accent"))
        try follow("camera", in: runtime)
        try follow("other", in: runtime)
        try follow("screen", in: runtime)
        XCTAssertEqual(calls.permissionTargets, ["screen"])
        try tap("share", in: runtime)
        XCTAssertTrue(calls.results.isEmpty)

        publish(selection("camera:front", kind: "camera", available: false))
        let cameraMessage = LoomSpans.parse(try element("unavailable", in: runtime).style.spans)
        XCTAssertEqual(cameraMessage.string, "Camera access is needed in System Settings.")
        XCTAssertEqual(cameraMessage.links.map { $0.target }, ["camera"])
        XCTAssertTrue(calls.formattedMessages.contains("Screen access is needed in [System Settings](screen)."))
        XCTAssertTrue(calls.formattedMessages.contains("Camera access is needed in [System Settings](camera)."))
        try follow("camera", in: runtime)
        XCTAssertEqual(calls.permissionTargets, ["screen", "camera"])

        publish(selection("camera:front", kind: "camera"))
        XCTAssertFalse(try element("share", in: runtime).style.disabled)
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "unavailable" })

        publish(.null)
        XCTAssertTrue(try element("share", in: runtime).style.disabled)
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "unavailable" })
        XCTAssertEqual(calls.previews, [.string("desktop:display"), .string("camera:front"), .string("camera:front"), .null])
        XCTAssertTrue(calls.results.isEmpty)
    }

    func testChromeLeavesTheNativePreviewAndSourceStripAtTheirLegacyPositions() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publishSelection)(selection("desktop:display", kind: "screen", available: false))
        let title = try XCTUnwrap(elements(runtime).first { $0.style.text == "Video Source" })
        let cancelLabel = try XCTUnwrap(elements(runtime).first { $0.style.text == "Cancel" })
        let permission = try element("unavailable", in: runtime)
        let microphone = try element("microphone", in: runtime)
        let microphoneImage = try XCTUnwrap(elements(runtime).first { $0.style.image == "desktopCapturer:microphone:mute:still" })
        let cancel = try element("cancel", in: runtime)
        let share = try element("share", in: runtime)
        let preview = try XCTUnwrap(elements(runtime).first { $0.style.image == "desktopCapturer:preview" })
        let strip = try XCTUnwrap(elements(runtime).first { $0.style.image == "desktopCapturer:strip" })
        let layout = LayoutEngine(measurer: PickerTextMeasurer())
        layout.layout(runtime.root, in: CGSize(width: 700, height: 600))

        func absoluteFrame(_ element: Element) -> CGRect {
            let frame = element.frame.offsetBy(dx: element.style.offsetX, dy: element.style.offsetY)
            guard let parent = element.layoutParent else { return frame }
            let origin = absoluteFrame(parent).origin
            return frame.offsetBy(dx: origin.x, dy: origin.y)
        }

        XCTAssertEqual(absoluteFrame(preview), CGRect(x: 20, y: 53, width: 660, height: 360))
        XCTAssertEqual(absoluteFrame(title).origin, CGPoint(x: 307, y: 19))
        XCTAssertEqual(absoluteFrame(permission).origin, CGPoint(x: 307, y: 225))
        XCTAssertEqual(absoluteFrame(microphone), CGRect(x: 30, y: 363, width: 40, height: 40))
        XCTAssertEqual(absoluteFrame(microphoneImage), CGRect(x: 25, y: 358, width: 50, height: 50))
        XCTAssertEqual(absoluteFrame(strip), CGRect(x: 0, y: 430, width: 700, height: 90))
        XCTAssertEqual(absoluteFrame(cancel), CGRect(x: 245, y: 545, width: 100, height: 30))
        XCTAssertEqual(absoluteFrame(cancelLabel).origin, CGPoint(x: 252, y: 552))
        XCTAssertEqual(absoluteFrame(share), CGRect(x: 355, y: 545, width: 100, height: 30))

        layout.layout(runtime.root, in: CGSize(width: 760, height: 640))
        XCTAssertEqual(absoluteFrame(preview), CGRect(x: 20, y: 53, width: 660, height: 360))
        XCTAssertEqual(absoluteFrame(strip), CGRect(x: 0, y: 470, width: 760, height: 90))
        XCTAssertEqual(absoluteFrame(share), CGRect(x: 385, y: 585, width: 100, height: 30))
    }

    func testPickerReleasesItsSelectionAndMuteSubscriptions() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(runtime.activeSubscriptions, 2)
        runtime.stopSources()
        XCTAssertNil(calls.publishSelection)
        XCTAssertNil(calls.publishDefaultMuted)
        XCTAssertEqual(runtime.activeSubscriptions, 0)
    }

    private final class Calls {
        var publishSelection: ((Value) -> Void)?
        var publishDefaultMuted: ((Value) -> Void)?
        var previews: [Value] = []
        var microphoneWrites: [Bool] = []
        var permissionTargets: [String] = []
        var formattedMessages: [String] = []
        var results: [Value] = []
    }

    private final class PickerTextMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: 87, height: element.style.text == "Cancel" ? 15 : 16)
        }

        func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
    }

    private func screen(_ calls: Calls, initiallyMuted: Bool = true) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CallsUI/Sources/CallsUI/Loom/calls.desktopcapturer.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("desktopCapturer.selection") { _, _, update in
            calls.publishSelection = update
            update(.null)
            return { calls.publishSelection = nil }
        }
        libraries.implementSource("desktopCapturer.defaultMuted") { _, _, update in
            calls.publishDefaultMuted = update
            update(.bool(initiallyMuted))
            return { calls.publishDefaultMuted = nil }
        }
        libraries.implement("desktopCapturer.permissionText") { args in
            let text = args[0].text
            calls.formattedMessages.append(text)
            let screen = text.hasPrefix("Screen")
            return .list([
                .record(["text": .string(screen ? "Screen access is needed in " : "Camera access is needed in ")]),
                .record(["text": .string("System Settings"), "link": .string(screen ? "screen" : "camera")]),
                .record(["text": .string(".")]),
            ])
        }
        libraries.implementAction("desktopCapturer.preview") { args, _ in calls.previews.append(args[0]) }
        libraries.implementAction("desktopCapturer.saveMicrophone") { args, _ in calls.microphoneWrites.append(args[0].isTruthy) }
        libraries.implementAction("desktopCapturer.openPermissionSettings") { args, _ in calls.permissionTargets.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let strings = [
            "VoiceChat.Video.VideoSource": "Video Source",
            "VoiceChat.Video.VideoSource.Cancel": "Cancel",
            "VoiceChat.ScreenShare.Unavailable": "Screen access is needed in [System Settings](screen).",
            "VoiceChat.VideoShare.Unavailable": "Camera access is needed in [System Settings](camera).",
        ]
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: DefaultEnvironment(strings: strings), initialState: ["micOn": .bool(!initiallyMuted)], libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertTrue(runtime.handle("appear"))
        return runtime
    }

    private func selection(_ id: String, kind: String, available: Bool = true) -> Value {
        .record(["id": .string(id), "kind": .string(kind), "available": .bool(available)])
    }

    private func elements(_ runtime: LoomRuntime) -> [Element] {
        func descendants(_ element: Element) -> [Element] {
            [element] + element.children.flatMap(descendants)
        }
        _ = runtime.flush()
        return descendants(runtime.root)
    }

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        try XCTUnwrap(elements(runtime).first { $0.style.id == id }, id)
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let button = try element(id, in: runtime)
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
    }

    private func follow(_ target: String, in runtime: LoomRuntime) throws {
        let label = try element("unavailable", in: runtime)
        runtime.perform(action: try XCTUnwrap(label.style.onLink), on: label, arguments: [.string(target)])
    }
}
