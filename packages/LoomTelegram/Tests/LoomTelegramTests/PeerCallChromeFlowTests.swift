import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class PeerCallChromeFlowTests: XCTestCase {
    static let legacyBehaviors = [
        "1. Status block (PeerCallStatusView): the peer name in medium 26 centred in 300 pt at statusTop (10 with large video, else the avatar's maxY + 32); 5 pt under it either rounded 15 pt status text (connecting, ringing, requesting, busy, ended, failed, switching) or the active or reconnecting timer. The timer pairs a 24 × 10 pt signal view (4 bars, those at or above reception at 0.4) with the rounded 13 pt elapsed time, 4 pt apart. Both centre vertically on whole points using their measured heights. Chrome updates centre the row on a whole point using the current duration width. Ticks change the width while keeping the leading edge fixed. The timer displays the current whole seconds immediately, ticks on the call's own second boundary, follows a changed reference time and stops on text status or disposal",
        "2. Action buttons (PeerCallActionView): one 50 pt round button per PeerCallState action in the state's order, 36 pt apart and centred at height - 110. Each rounded 12 pt title is measured at width 100, centred with whole-point rounding and placed 55 pt down. The 50 pt active artwork and mask have continuous 25 pt corners. The mask bitmap's alpha defines the edge of the same-size light backdrop. Layout restores disabled actions to opacity 1 and clicks stay disabled. Attract starts a repeating green spring on activation, on a 44 pt rounded layer inset by 3 pt with a circular 22 pt corner and default edge antialiasing. It keeps its phase on updates, autoreverses and stops when attraction ends. Loading shows the spinner and blocks the tap. A tap runs only that action's own closure (peerCallChrome.action(id)); the chrome adds no confirmations, validation, errors or server calls of its own",
        "3. VoiceOver: mute reads Mute/Unmute by its active state, video and screencast read On/Off, end reads Decline while an accept button is shown and End Call otherwise",
        "4. Settings and Add People buttons at the top right: hidden in a conference, Add People also hidden when conference calls aren't supported, disabled while the call isn't active; taps open settings and the conference picker",
        "5. Status tooltip (weak network or low battery InfoHelpView) centres 12 pt below the 58 pt status frame, with static shimmer clipped to the continuously rounded light backdrop and 13 pt medium text centred on whole points in a box 20 pt wider and 10 pt taller than the text. Microphone tooltips (yours muted, the peer muted) use the microphone bitmap's size, round the vertical centres and stack with 10 pt gaps above the actions. The settled edge is a single circular capsule path fitted to the bounds of the light backdrop. The tooltips update with mute status and have no action",
        "6. While large video is shown and the pointer leaves the window during an active call, every control fades out (hideOutside)",
        "7. The call state machine, native video views, Metal avatar blob on arm64 and window stay native; PeerCallScreenView always mounts PeerCallChromeLoomLibrary for the call chrome, conference participants, avatar host and video layout.",
        "8. With no key, the defaults and subsequent state updates render no key UI. A concealed key uses the shared 50 pt emoji bitmap, aspect-fits in 100x25 at y=10, centres unless large video is present, and fades with hideOutside. Press scales the key, VoiceOver reads the emoji, and a tap calls toggleSecretKey.",
        "9. Revealing moves the same key to 200x50 centred 30 pt up. The 300 pt ultra-dark panel has a 10 pt continuously rounded outer layer, individually rounded material and a shape-derived shadow. It centres the measured localized E2E header and explanation (bold-detected compact title and 100%). The 260×40 pt OK button rounds the title origin horizontally and floors it vertically. The panel fades and scales in from 0.8 over 0.2 seconds and fades out. OK scales on press and toggles the key.",
        "10. The transparent full-window overlay appears under the revealed panel and key, reads Hide in VoiceOver and toggles the key on click. The panel background consumes clicks without toggling.",
        "11. Escape conceals the revealed key and Space or Return toggles an available key through the existing window handlers. The Loom view declines first responder. The window shortcuts require a manual check.",
        "12. PeerCallChromeLazyTests checks that the Loom path mounts its key, panel and overlay at the expected frames, skips the empty-string placeholder and can draw a first update that is already revealed.",
        "13. The conference pill is visible for a nonempty participant list. On an animated update it springs from the top-left corner into position and fades to zero over 0.2 seconds with easeOut on removal.",
        "14. hideOutside leaves the pill at full opacity.",
        "15. The 30 pt pill uses a plain 15 pt radius and white at 15%. It has 3 pt before the 24 pt avatar stack, 5 pt before the measured white 13 pt medium member count, and 8 pt after it. Both are vertically centered with whole-point rounding.",
        "16. The pill is centered with whole-point rounding, 10 pt below the 58 pt status frame. The status tooltip draws above it when they overlap.",
        "17. The first three participants draw 24 pt avatars at 4 pt steps, first on top. Avatars after the first use the 15 pt cut. The stack reserves the sum of the avatar widths. An empty image name reserves that space without drawing an image.",
        "18. The pill passes clicks through for window dragging and has no press effect, action, validation, error, confirmation, navigation or server call. VoiceOver reads the text and skips the decorative avatars.",
        "19. Count updates remeasure and resize the pill. Participant updates replace images by peer ID and preserve unchanged avatars. The count uses the full list even when only three avatars are shown.",
        "20. PeerCallChromeLazyTests checks that PeerCallScreenView positions the Loom participant pill at status.maxY + 10, resizes all call chrome elements with the window and removes the pill when the list empties.",
    ]

    private final class ChromeMeasurer: TextMeasurer {
        private let fixed = FixedMeasurer()

        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            if element.style.id == "secretKeyOKTitle" {
                return CGSize(width: 55, height: 17)
            }
            if element.style.id == "callDuration", element.style.text == "01:06" {
                return CGSize(width: 36, height: 16)
            }
            return fixed.measureText(element, maxWidth: maxWidth)
        }

        func imageSize(_ element: Element) -> CGSize { fixed.imageSize(element) }
    }

    private final class Harness {
        var pushData: ((Value) -> Void)?
        var pushVideo: ((Value) -> Void)?
        var pushCaptions: ((Value) -> Void)?
        var pushElapsed: ((Value) -> Void)?
        var clock = 1065.64
        var timerStart: Double?
        var disposedTimers = 0
        var calls: [(String, [Value])] = []
        var data: [String: Value] = [
            "width": .double(720),
            "height": .double(560),
            "backingScale": .int(2),
            "title": .string("Alice Smith"),
            "titleHeight": .int(30),
            "statusKind": .string("text"),
            "statusText": .string("Ringing..."),
            "statusTextHeight": .int(17),
            "timerStart": .double(0),
            "timerRowX": .int(0),
            "timerTextHeight": .int(16),
            "reception": .int(4),
            "avatarVisible": .bool(true),
            "insertingAvatar": .bool(false),
            "metal": .bool(false),
            "backgroundColors": .list([.string("#568fd6"), .string("#626ed5"), .string("#a667d5"), .string("#7664da")]),
            "avatar": .string(""),
            "blobColor": .string("#568fd6"),
            "statusTooltip": .string(""),
            "statusTooltipWidth": .int(0),
            "statusTooltipHeight": .int(0),
            "participants": .null,
            "tooltips": .list([]),
            "microWidth": .int(24),
            "microHeight": .int(24),
            "actions": .list([]),
            "declines": .bool(false),
            "settingsVisible": .bool(true),
            "inviteVisible": .bool(true),
            "controlsEnabled": .bool(true),
            "hideOutside": .bool(false),
            "settingsWidth": .int(24),
            "settingsHeight": .int(20),
            "inviteWidth": .int(20),
            "inviteHeight": .int(20),
            "secretKey": .string(""),
            "secretKeyRevealed": .bool(false),
            "largeVideo": .bool(false),
            "keyAnimationDuration": .double(0),
            "secretKeyInfo": .list([]),
            "secretKeyOKColor": .string("clear"),
        ]
        var video: [String: Value] = [
            "width": .double(720),
            "height": .double(560),
            "duration": .double(0),
            "largeVideo": .bool(false),
            "corner": .string("bottomRight"),
            "videos": .list([]),
        ]
        let runtime: LoomRuntime

        init(sendInitialData: Bool = true) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("PrivateCallScreen/Sources/Loom/call.peer.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            weak var box: Harness?
            libraries.implementSource("peerCallChrome.state") { _, _, update in
                box?.pushData = update
                return { box?.pushData = nil }
            }
            libraries.implementSource("peerCallVideo.state") { _, _, update in
                box?.pushVideo = update
                return { box?.pushVideo = nil }
            }
            libraries.implementSource("peerCallChrome.captions") { _, _, update in
                box?.pushCaptions = update
                return { box?.pushCaptions = nil }
            }
            libraries.implement("peerCallChrome.captionLayout") { args in
                let width = args[1].asDouble ?? 0
                let height = args[2].asDouble ?? 0
                guard width >= 200, height >= 34 else { return .null }
                return .record([
                    "width": .int(200),
                    "height": .int(height >= 54 ? 54 : 34),
                    "text": args[0],
                    "spans": .list([.record(["text": args[0]])]),
                ])
            }
            libraries.implementSource("peerCallChrome.elapsed") { args, _, update in
                guard let start = args.first?.asDouble, let harness = box else { return {} }
                harness.timerStart = start
                harness.pushElapsed = update
                harness.setTime(harness.clock)
                return {
                    box?.timerStart = nil
                    box?.pushElapsed = nil
                    box?.disposedTimers += 1
                }
            }
            libraries.implement("peerCallChrome.duration") { args in
                let elapsed = Int(args.first?.asDouble ?? 0)
                let hours = elapsed / 3600
                let minutes = (elapsed / 60) % 60
                let seconds = elapsed % 60
                return .string(hours > 0
                    ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
                    : String(format: "%02d:%02d", minutes, seconds))
            }
            for name in ["action", "settings", "invite", "toggleSecretKey"] {
                libraries.implementAction("peerCallChrome.\(name)") { args, _ in
                    box?.calls.append((name, args))
                }
            }
            for name in ["swap", "snap"] {
                libraries.implementAction("peerCallVideo.\(name)") { args, _ in
                    box?.calls.append((name, args))
                }
            }
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let document = try Document(data: compiled.encoded())
            XCTAssertEqual(document.meta["background"]?.asString, "clear")
            XCTAssertEqual(document.meta["acceptsFocus"], .bool(false), PeerCallChromeFlowTests.legacyBehaviors[10])
            runtime = LoomRuntime(document: document, initialState: [:], libraries: libraries, trust: .app)
            box = self
            runtime.activateSources()
            if sendInitialData {
                send([:])
                sendVideo([:])
            }
        }

        @discardableResult
        func send(_ values: [String: Value]) -> UpdateResult {
            for (k, v) in values { data[k] = v }
            pushData?(.record(data))
            return runtime.flush()
        }

        @discardableResult
        func sendVideo(_ values: [String: Value]) -> UpdateResult {
            for (k, v) in values { video[k] = v }
            pushVideo?(.record(video))
            return runtime.flush()
        }

        func avatarFrame() throws -> CGRect {
            try frame("callAvatarGroup").insetBy(dx: 40, dy: 40)
        }

        func setTime(_ time: Double) {
            clock = time
            if let timerStart {
                pushElapsed?(.double(max(0, floor(time - timerStart))))
            }
        }

        func layout() {
            _ = runtime.flush()
            let layout = LayoutEngine(measurer: ChromeMeasurer())
            layout.scale = CGFloat(data["backingScale"]?.asDouble ?? 1)
            layout.layout(runtime.root, in: CGSize(width: data["width"]?.asDouble ?? 720, height: data["height"]?.asDouble ?? 560))
        }

        func elements() -> [Element] {
            layout()
            var found: [Element] = []
            func visit(_ e: Element) { found.append(e); e.children.forEach(visit) }
            visit(runtime.root)
            return found
        }

        func element(_ id: String) -> Element? {
            elements().first { $0.style.id == id }
        }

        func frame(_ id: String) throws -> CGRect {
            layout()
            var result: CGRect?
            func visit(_ e: Element, _ origin: CGPoint) {
                let frame = e.frame.offsetBy(dx: origin.x, dy: origin.y)
                if e.style.id == id { result = frame }
                e.layoutChildren.forEach { visit($0, frame.origin) }
            }
            visit(runtime.root, .zero)
            return try XCTUnwrap(result, id)
        }

        func tap(_ id: String) throws {
            let e = try XCTUnwrap(element(id), id)
            guard !e.style.disabled else { return }
            runtime.perform(action: try XCTUnwrap(e.style.onTap, id), on: e)
            _ = runtime.flush()
        }

        func click(at point: CGPoint) {
            layout()
            func action(at point: CGPoint, in element: Element) -> (Element, Int32)? {
                guard element.frame.contains(point), !element.style.hidden else { return nil }
                let local = CGPoint(x: point.x - element.frame.minX, y: point.y - element.frame.minY)
                for child in element.layoutChildren.reversed() {
                    if let result = action(at: local, in: child) { return result }
                }
                guard !element.style.disabled, let tap = element.style.onTap else { return nil }
                return (element, tap)
            }
            if let (element, tap) = action(at: point, in: runtime.root) {
                runtime.perform(action: tap, on: element)
                _ = runtime.flush()
            }
        }
    }

    private static func statusTop(scale: Int, height: Double = 560) -> Double {
        floor(height / 3.0 * Double(scale)) / Double(scale) - 78.0 + 152.0
    }

    private static func smallVideo(_ width: Int = 190, _ height: Int = 190) -> Value {
        .list([.record(["id": .string("v1"), "media": .string("peerCall:video:v1"), "small": .bool(true), "smallWidth": .int(width), "smallHeight": .int(height)])])
    }

    private static func action(_ id: String, title: String, active: Bool = false, enabled: Bool = true, loading: Bool = false, attractSince: Double? = nil) -> Value {
        .record(["id": .string(id), "key": .string("\(id):1"), "title": .string(title), "titleWidth": .int(min(title.count * 7, 100)), "active": .bool(active), "interactive": .bool(true), "enabled": .bool(enabled), "loading": .bool(loading), "attract": .bool(attractSince != nil), "attractSince": attractSince.map(Value.double) ?? .null])
    }

    private static func participants(_ ids: [Int], textWidth: Int = 81, drawsAvatars: Bool = true) -> Value {
        let avatars: [Value] = ids.prefix(3).enumerated().map { index, id in
            .record(["id": .string(String(id)), "image": .string(drawsAvatars ? "peerContent:24:15:\(index == 0 ? 0 : 1):\(id)" : "")])
        }
        return .record(["title": .string("\(ids.count) members"), "textWidth": .int(textWidth), "textHeight": .int(17), "avatars": .list(avatars)])
    }

    func testCaptionsRespectChromeAndPictureInPictureWithoutAnEncryptionKey() throws {
        let h = try Harness()
        XCTAssertNil(h.element("callCaptions"))
        h.pushCaptions?("Alice: Hello")
        XCTAssertEqual(try h.frame("callCaptions"), CGRect(x: 260, y: 386, width: 200, height: 54))
        XCTAssertEqual(h.element("callCaptionText")?.style.text, "Alice: Hello")

        h.sendVideo(["corner": .string("bottomRight"), "videos": Self.smallVideo()])
        XCTAssertEqual(try h.frame("callCaptions"), CGRect(x: 164, y: 386, width: 200, height: 54))
        h.sendVideo(["corner": .string("bottomLeft")])
        XCTAssertEqual(try h.frame("callCaptions"), CGRect(x: 356, y: 386, width: 200, height: 54))
        h.sendVideo(["corner": .string("topRight")])
        XCTAssertEqual(try h.frame("callCaptions"), CGRect(x: 260, y: 386, width: 200, height: 54))
        h.send(["tooltips": [["id": 0, "text": "Your mic is off", "textWidth": 90, "textHeight": 16]]])
        XCTAssertEqual(try h.frame("callCaptions"), CGRect(x: 260, y: 350, width: 200, height: 54))
        h.send(["statusTooltip": "Weak connection", "statusTooltipHeight": 55, "hideOutside": true])
        XCTAssertNil(h.element("callCaptions"))
        h.send(["tooltips": []])
        XCTAssertEqual(try h.frame("callCaptions"), CGRect(x: 260, y: 406, width: 200, height: 34))

        h.send(["secretKey": "🐱🐶🐭🐹", "secretKeyRevealed": true])
        XCTAssertNil(h.element("callCaptions"))
        h.pushCaptions?("Alice: Updated")
        h.send(["secretKeyRevealed": false])
        XCTAssertEqual(h.element("callCaptionText")?.style.text, "Alice: Updated")
        h.pushCaptions?("")
        XCTAssertNil(h.element("callCaptions"))
    }

    func testParticipantsPillMatchesLegacyLayoutAndUpdates() throws {
        let h = try Harness(sendInitialData: false)
        XCTAssertNil(h.element("participantsPill"), Self.legacyBehaviors[12])
        h.send(["participants": .null])
        XCTAssertNil(h.element("participantsPill"))
        h.send(["participants": Self.participants([])])
        XCTAssertNil(h.element("participantsPill"))
        h.send(["statusTooltip": .string("Weak network"), "statusTooltipWidth": .int(83), "statusTooltipHeight": .int(17)])
        for scale in [1, 2] {
            h.send(["backingScale": .int(scale)])
            for count in [1, 2, 3, 5] {
                let textWidth = 80 + count
                let ids = Array(401..<(401 + count))
                h.send(["participants": Self.participants(ids, textWidth: textWidth)])
                let pill = try XCTUnwrap(h.element("participantsPill"))
                let width = 3 + 24 * min(count, 3) + 5 + textWidth + 8
                let x = (Double(720 - width) / 2).rounded()
                let y = Self.statusTop(scale: scale) + 58 + 10
                XCTAssertEqual(try h.frame("participantsPill"), CGRect(x: x, y: y, width: Double(width), height: 30), Self.legacyBehaviors[15])
                XCTAssertEqual(pill.style.background, ColorRef(string: "white@0.15"), Self.legacyBehaviors[14])
                guard case let .record(pillCorners) = pill.style.corners else { return XCTFail("participantsPill corners") }
                XCTAssertEqual(pillCorners["all"]?.asDouble, 15)
                XCTAssertEqual(pillCorners["curve"]?.asString, "continuous")
                XCTAssertTrue(pill.style.clip)
                let elements = h.elements()
                let pillIndex = try XCTUnwrap(elements.firstIndex { $0 === pill })
                XCTAssertLessThan(try XCTUnwrap(elements.firstIndex { $0.style.id == "statusBlock" }), pillIndex)
                XCTAssertLessThan(pillIndex, try XCTUnwrap(elements.firstIndex { $0.style.id == "statusTooltip" }))
                for (index, id) in ids.prefix(3).enumerated() {
                    let elementId = "participantAvatar_\(id)"
                    let avatar = try XCTUnwrap(h.element(elementId))
                    XCTAssertEqual(try h.frame(elementId), CGRect(x: x + 3 + Double(4 * index), y: y + 3, width: 24, height: 24))
                    XCTAssertEqual(avatar.style.zIndex, Double(10 - index), Self.legacyBehaviors[16])
                    XCTAssertEqual(avatar.style.image, "peerContent:24:15:\(index == 0 ? 0 : 1):\(id)")
                    XCTAssertEqual(avatar.style.accessibilityRole, "none", Self.legacyBehaviors[17])
                }
                XCTAssertEqual(elements.filter { $0.style.id.hasPrefix("participantAvatar_") }.count, min(count, 3))
                let text = try XCTUnwrap(h.element("participantsText")?.style)
                XCTAssertEqual(try h.frame("participantsText"), CGRect(x: x + Double(3 + 24 * min(count, 3) + 5), y: y + 7, width: Double(textWidth), height: 17))
                XCTAssertEqual(text.text, "\(count) members", Self.legacyBehaviors[18])
                XCTAssertEqual(text.font.size, 13)
                XCTAssertEqual(text.font.weight, "medium")
                XCTAssertEqual(text.foreground, ColorRef(string: "#ffffff"))
                XCTAssertEqual(text.accessibilityRole, "text")
            }
        }
        let unchanged = try XCTUnwrap(h.element("participantAvatar_401"))
        h.send(["participants": Self.participants([401, 406, 403, 404, 405], textWidth: 85), "hideOutside": .bool(true)])
        XCTAssertTrue(h.element("participantAvatar_401") === unchanged)
        XCTAssertNil(h.element("participantAvatar_402"))
        XCTAssertEqual(h.element("participantAvatar_406")?.style.image, "peerContent:24:15:1:406")
        let pill = try XCTUnwrap(h.element("participantsPill"))
        XCTAssertEqual(pill.style.opacity, 1, Self.legacyBehaviors[13])
        XCTAssertEqual(h.element("statusBlock")?.style.opacity, 0)
        XCTAssertNil(pill.style.onTap)
        XCTAssertNil(pill.style.onLongPress)
        XCTAssertEqual(pill.style.pressScale, 1)
        let frame = try h.frame("participantsPill")
        h.click(at: CGPoint(x: frame.midX, y: frame.midY))
        XCTAssertTrue(h.calls.isEmpty, Self.legacyBehaviors[17])
        h.send(["participants": Self.participants([401, 406, 403, 404, 405], textWidth: 85, drawsAvatars: false)])
        XCTAssertEqual(try h.frame("participantsPill"), frame)
        XCTAssertFalse(h.elements().contains { $0.style.id.hasPrefix("participantAvatar_") })
    }

    func testParticipantsPillMovesFromTheOriginAndFadesOut() throws {
        let h = try Harness()
        h.send(["participants": Self.participants([401]), "keyAnimationDuration": .double(0.2), "insertingParticipants": .bool(true)])
        XCTAssertEqual(try h.frame("participantsPill").origin, .zero, Self.legacyBehaviors[12])
        let pill = try XCTUnwrap(h.element("participantsPill"))
        h.send(["insertingParticipants": .bool(false)])
        XCTAssertEqual(try h.frame("participantsPill").minY, Self.statusTop(scale: 2) + 58 + 10, Self.legacyBehaviors[12])
        XCTAssertEqual(pill.style.animationCurve?.kind, .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5))
        h.send(["retiringParticipants": .bool(true)])
        XCTAssertEqual(pill.style.transition, "|fade", Self.legacyBehaviors[12])
        XCTAssertEqual(pill.style.animation, 0.2)
        XCTAssertEqual(pill.style.animationCurve?.kind, .timing("easeOut"))
        let removed = h.send(["participants": .null, "keyAnimationDuration": .double(0.2)]).removed
        let chain = Array(sequence(first: pill, next: { $0.parent }))
        XCTAssertTrue(removed.contains { root in chain.contains { $0 === root } })
        XCTAssertEqual(pill.style.transition, "|fade")
        XCTAssertNil(h.element("participantsPill"))
    }

    func testStatusTextAndTimer() throws {
        let h = try Harness()
        XCTAssertEqual(h.element("callTitle")?.style.text, "Alice Smith", Self.legacyBehaviors[0])
        XCTAssertEqual(h.element("callStatus")?.style.text, "Ringing...", Self.legacyBehaviors[0])
        XCTAssertNil(h.element("callTimer"), Self.legacyBehaviors[0])
        XCTAssertEqual(try h.frame("statusBlock").minY, Self.statusTop(scale: 2), Self.legacyBehaviors[0])
        XCTAssertEqual(try h.frame("statusBlock").minX, 210, Self.legacyBehaviors[0])
        XCTAssertEqual(try h.frame("callTitle"), CGRect(x: 210, y: Self.statusTop(scale: 2), width: 300, height: 30))
        XCTAssertEqual(try h.frame("callStatus"), CGRect(x: 325, y: Self.statusTop(scale: 2) + 35, width: 70, height: 17))
        XCTAssertEqual(h.element("callStatus")?.style.font.size, 15)
        XCTAssertEqual(h.element("callStatus")?.style.font.designName, "rounded")
        let ringing = try XCTUnwrap(h.element("callStatus"))
        h.send(["statusText": .string("Busy!"), "keyAnimationDuration": .double(0.2)])
        XCTAssertEqual(h.element("callStatus")?.style.text, "Busy!")
        XCTAssertFalse(h.element("callStatus") === ringing)
        XCTAssertEqual(h.element("callStatus")?.style.transition, "softGrow@0.01/0.2|shrink@0.01")
        XCTAssertEqual(try h.frame("callStatus"), CGRect(x: 343, y: Self.statusTop(scale: 2) + 35, width: 35, height: 17))

        h.send(["statusKind": .string("timer"), "timerStart": .double(1000.25), "timerRowX": .int(119), "reception": .int(2), "avatarVisible": .bool(false)])
        XCTAssertEqual(h.timerStart, 1000.25)
        XCTAssertNil(h.element("callStatus"), Self.legacyBehaviors[0])
        XCTAssertEqual(h.element("callDuration")?.style.text, "01:05", Self.legacyBehaviors[0])
        XCTAssertEqual(try h.frame("statusBlock").minY, 10, Self.legacyBehaviors[0])
        XCTAssertEqual(try h.frame("callTimer"), CGRect(x: 329, y: 45, width: 63, height: 20))
        XCTAssertEqual(try h.frame("signalBars"), CGRect(x: 329, y: 50, width: 24, height: 10))
        XCTAssertEqual(try h.frame("callDuration"), CGRect(x: 357, y: 47, width: 35, height: 16))
        XCTAssertEqual(h.element("callDuration")?.style.font.size, 13)
        XCTAssertEqual(h.element("callDuration")?.style.font.designName, "rounded")
        for bar in 0..<4 {
            let id = "signalBar_\(bar)"
            XCTAssertEqual(try h.frame(id), CGRect(x: 329 + 5 * bar, y: 56 - 2 * bar, width: 3, height: 4 + 2 * bar))
            let style = try XCTUnwrap(h.element(id)?.style)
            guard case let .record(corners) = style.corners else {
                return XCTFail(id)
            }
            XCTAssertEqual(corners["all"]?.asDouble, 1)
            XCTAssertEqual(corners["curve"], .string("drawn"))
            XCTAssertEqual(style.opacity, bar < 2 ? 1 : 0.4)
        }
        h.setTime(1066.249)
        XCTAssertEqual(h.element("callDuration")?.style.text, "01:05")
        h.setTime(1066.25)
        XCTAssertEqual(h.element("callDuration")?.style.text, "01:06")
        XCTAssertEqual(try h.frame("callTimer"), CGRect(x: 329, y: 45, width: 64, height: 20))
        XCTAssertEqual(try h.frame("callDuration"), CGRect(x: 357, y: 47, width: 36, height: 16))
        h.send(["timerRowX": .int(118), "reception": .int(4), "backingScale": .int(1)])
        XCTAssertEqual(try h.frame("callTimer"), CGRect(x: 328, y: 45, width: 64, height: 20))
        XCTAssertEqual(try h.frame("signalBars").minX, 328)
        XCTAssertEqual(h.element("signalBar_3")?.style.opacity, 1)
        h.setTime(4600.25)
        XCTAssertEqual(h.element("callDuration")?.style.text, "1:00:00")
        XCTAssertEqual(try h.frame("callTimer"), CGRect(x: 328, y: 45, width: 77, height: 20))
        XCTAssertEqual(h.disposedTimers, 0)
        h.send(["timerStart": .double(4599), "timerRowX": .int(119)])
        XCTAssertEqual(h.disposedTimers, 1)
        XCTAssertEqual(h.element("callDuration")?.style.text, "00:01")
        XCTAssertEqual(try h.frame("callTimer").minX, 329)
        h.send(["statusKind": .string("text")])
        XCTAssertNil(h.element("callDuration"))
        XCTAssertNil(h.pushElapsed)
        XCTAssertEqual(h.disposedTimers, 2)
        h.send(["statusKind": .string("timer")])
        h.runtime.stopSources()
        XCTAssertNil(h.pushElapsed)
        XCTAssertEqual(h.disposedTimers, 3)
    }

    func testActionsRunTheirOwnClosures() throws {
        let h = try Harness()
        h.send(["actions": .list([
            Self.action("mute", title: "Mute", active: true),
            Self.action("video", title: "Video", enabled: false),
            Self.action("screencast", title: "Share Screen?", loading: true),
            Self.action("end", title: "End"),
        ])])
        let first = try h.frame("action_mute")
        let last = try h.frame("action_end")
        XCTAssertEqual(first.width, 50, Self.legacyBehaviors[1])
        XCTAssertEqual(last.minX - first.minX, 3 * 86, Self.legacyBehaviors[1])
        XCTAssertEqual(first.minY, 560 - 110, Self.legacyBehaviors[1])
        XCTAssertEqual(first.minX, floor((720 - (4 * 50 + 3 * 36)) / 2), Self.legacyBehaviors[1])
        XCTAssertEqual(try h.frame("actionTitle_mute"), CGRect(x: 217, y: 505, width: 28, height: 16))
        XCTAssertEqual(try h.frame("actionTitle_video"), CGRect(x: 300, y: 505, width: 35, height: 16))
        XCTAssertEqual(try h.frame("actionTitle_screencast"), CGRect(x: 357, y: 505, width: 91, height: 16))
        XCTAssertEqual(h.element("actionTitle_mute")?.style.font.size, 12)
        XCTAssertEqual(h.element("actionTitle_mute")?.style.font.designName, "rounded")
        XCTAssertEqual(h.element("actionTitle_mute")?.style.lineLimit, 1)
        let backdrop = try XCTUnwrap(h.element("actionBackdrop_mute"))
        XCTAssertEqual(backdrop.style.mask, .string("content"))
        XCTAssertEqual(backdrop.children.count, 2)
        let backdropContent = try XCTUnwrap(backdrop.children.first { !$0.style.maskContent })
        let maskContent = try XCTUnwrap(backdrop.children.first { $0.style.maskContent })
        XCTAssertEqual(maskContent.layoutChildren.count, 1)
        let mask = try XCTUnwrap(maskContent.layoutChildren.first)
        let artwork = try XCTUnwrap(backdropContent.layoutChildren.first { $0.style.id == "image_mute" })
        XCTAssertEqual(mask.style.id, "actionMask_mute")
        for element in [backdrop, maskContent] {
            XCTAssertFalse(element.style.clip)
            XCTAssertEqual(element.style.cornerRadius, 0)
            XCTAssertEqual(element.style.corners, .null)
        }
        XCTAssertTrue(backdropContent.style.clip)
        guard case let .record(backdropCorners) = backdropContent.style.corners else {
            return XCTFail(Self.legacyBehaviors[1])
        }
        XCTAssertEqual(backdropCorners["all"]?.asDouble, 25)
        XCTAssertEqual(backdropCorners["curve"], .string("circular"))
        XCTAssertEqual(backdropContent.style.mask, .null)
        XCTAssertEqual(try h.frame("actionBackdrop_mute"), try h.frame("image_mute"))
        XCTAssertEqual(try h.frame("actionMask_mute"), try h.frame("image_mute"))
        XCTAssertEqual(try h.frame("image_mute"), CGRect(x: first.minX, y: first.minY, width: 50, height: 50))
        XCTAssertEqual(mask.style.image, "peerCall:actionMask:mute:1")
        XCTAssertEqual(artwork.style.image, "peerCall:action:mute:1:active")
        for layer in [mask, artwork] {
            XCTAssertEqual(layer.style.contentMode, "fill")
            XCTAssertFalse(layer.style.clip)
            guard case let .record(corners) = layer.style.corners else {
                return XCTFail(Self.legacyBehaviors[1])
            }
            XCTAssertEqual(corners["all"]?.asDouble, 25)
            XCTAssertEqual(corners["curve"], .string("continuous"))
        }
        guard case let .record(material) = backdropContent.style.backdrop else {
            return XCTFail(Self.legacyBehaviors[1])
        }
        XCTAssertEqual(material["material"], .string("light"))
        let loading = try XCTUnwrap(h.element("actionBackdrop_screencast")?.layoutChildren.first)
        XCTAssertTrue(loading.layoutChildren.contains { $0.kind == .infiniteProgress })
        h.send(["width": .int(721)])
        XCTAssertEqual(try h.frame("action_mute").minX, 206.5)
        XCTAssertEqual(try h.frame("actionTitle_mute").minX, 217.5)
        h.send(["backingScale": .int(1)])
        XCTAssertEqual(try h.frame("action_mute").minX, 206)

        try h.tap("action_mute")
        try h.tap("action_video")
        try h.tap("action_screencast")
        try h.tap("action_end")
        XCTAssertEqual(h.calls.map(\.0), ["action", "action"], Self.legacyBehaviors[1])
        XCTAssertEqual(h.calls.map { $0.1.first?.text ?? "" }, ["mute", "end"], Self.legacyBehaviors[1])
        XCTAssertEqual(h.element("action_video")?.style.opacity, 1, Self.legacyBehaviors[1])
        XCTAssertEqual(h.element("action_screencast")?.style.opacity, 1, Self.legacyBehaviors[1])
        XCTAssertEqual(h.element("action_mute")?.style.opacity, 1, Self.legacyBehaviors[1])
        XCTAssertEqual(h.element("actionTitle_video")?.style.opacity, 1, Self.legacyBehaviors[1])
        XCTAssertEqual(h.element("action_mute")?.style.accessibilityLabel, "VoiceOver.Common.Unmute", Self.legacyBehaviors[2])
        XCTAssertEqual(h.element("action_video")?.style.accessibilityValue, "VoiceOver.Common.Off", Self.legacyBehaviors[2])
        XCTAssertEqual(h.element("action_end")?.style.accessibilityLabel, "VoiceOver.Common.EndCall", Self.legacyBehaviors[2])

        let muteArtwork = try XCTUnwrap(h.element("image_mute"))
        h.send(["keyAnimationDuration": .double(0.2), "actions": .list([
            Self.action("mute", title: "Mute"),
            Self.action("video", title: "Video", active: true),
            Self.action("screencast", title: "Screen", active: true),
            Self.action("redial", title: "Recall"),
        ])])
        XCTAssertEqual(h.element("action_mute")?.style.accessibilityLabel, "VoiceOver.Common.Mute", Self.legacyBehaviors[2])
        XCTAssertTrue(h.element("image_mute") === muteArtwork)
        XCTAssertNil(h.element("actionMask_mute"))
        for id in ["video", "screencast"] {
            XCTAssertEqual(h.element("action_\(id)")?.style.accessibilityValue, "VoiceOver.Common.On", Self.legacyBehaviors[2])
            XCTAssertEqual(h.element("image_\(id)")?.style.image, "peerCall:action:\(id):1:active")
            try h.tap("action_\(id)")
        }
        try h.tap("action_redial")
        XCTAssertEqual(h.calls.compactMap { $0.1.first?.text }, ["mute", "end", "video", "screencast", "redial"])
    }

    func testAcceptAndAttract() throws {
        let h = try Harness()
        let accept = Self.action("accept", title: "Accept", attractSince: 42.25)
        h.send(["declines": .bool(true), "actions": .list([
            Self.action("end", title: "Decline"),
            accept,
        ])])
        let pulse = try XCTUnwrap(h.element("attract_accept"))
        XCTAssertEqual(try h.frame("attract_accept"), CGRect(x: 381, y: 453, width: 44, height: 44))
        XCTAssertEqual(pulse.kind, .rect)
        XCTAssertEqual(pulse.style.cornerRadius, 22)
        XCTAssertEqual(pulse.style.corners, .null)
        XCTAssertFalse(pulse.style.clip)
        XCTAssertFalse(pulse.style.hardEdges)
        XCTAssertEqual(pulse.style.foreground, ColorRef("#63da6e@0.45"))
        let heartbeat = try XCTUnwrap(pulse.style.keyframes)
        let scales = try XCTUnwrap(heartbeat.values["scale"])
        XCTAssertEqual(heartbeat.duration, 1.3)
        XCTAssertEqual(heartbeat.since, 42.25)
        XCTAssertEqual(heartbeat.repeatCount, .infinity)
        XCTAssertTrue(heartbeat.autoreverse)
        XCTAssertEqual(heartbeat.curve, "linear")
        let times = try XCTUnwrap(heartbeat.times)
        XCTAssertEqual(times.count, 64)
        XCTAssertEqual(times.last, 1)
        XCTAssertEqual(try XCTUnwrap(scales.first), 0.4, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(scales.last), 1.35, accuracy: 0.000001)
        let reverseTime = 2 * heartbeat.duration - 2
        let reversePhase = reverseTime / heartbeat.duration
        let upper = try XCTUnwrap(times.firstIndex(where: { $0 >= reversePhase }))
        let lower = upper - 1
        let fraction = (reversePhase - times[lower]) / (times[upper] - times[lower])
        let scaleAtTwoSeconds = scales[lower] + fraction * (scales[upper] - scales[lower])
        XCTAssertEqual(scaleAtTwoSeconds, 1.349797699, accuracy: 0.000001)
        let springPhase = reverseTime * sqrt(1000.0 / 3)
        let legacyScaleAtTwoSeconds = 1.35 - (1.35 - 0.4) * (1 + springPhase) * exp(-springPhase)
        XCTAssertEqual(scaleAtTwoSeconds, legacyScaleAtTwoSeconds, accuracy: 0.00001)
        XCTAssertNil(h.element("attract_end"), Self.legacyBehaviors[1])
        XCTAssertEqual(h.element("action_end")?.style.accessibilityLabel, "VoiceOver.Common.Decline", Self.legacyBehaviors[2])
        try h.tap("action_accept")
        XCTAssertEqual(h.calls.first?.1.first?.text, "accept", Self.legacyBehaviors[1])
        h.send(["width": .int(722)])
        XCTAssertTrue(pulse === h.element("attract_accept"))
        XCTAssertEqual(h.element("attract_accept")?.style.keyframes, heartbeat)
        h.send(["actions": .list([Self.action("accept", title: "Accept")])])
        XCTAssertNil(h.element("attract_accept"))
        h.send(["actions": .list([Self.action("accept", title: "Accept", attractSince: 44)])])
        XCTAssertEqual(h.element("attract_accept")?.style.keyframes?.since, 44)
    }

    func testTopButtons() throws {
        let h = try Harness()
        try h.tap("settings")
        try h.tap("invite")
        XCTAssertEqual(h.calls.map(\.0), ["settings", "invite"], Self.legacyBehaviors[3])

        h.calls.removeAll()
        h.send(["controlsEnabled": .bool(false)])
        try h.tap("settings")
        try h.tap("invite")
        XCTAssertTrue(h.calls.isEmpty, Self.legacyBehaviors[3])

        h.send(["inviteVisible": .bool(false)])
        XCTAssertNil(h.element("invite"), Self.legacyBehaviors[3])
        XCTAssertNotNil(h.element("settings"), Self.legacyBehaviors[3])
        h.send(["settingsVisible": .bool(false)])
        XCTAssertNil(h.element("settings"), Self.legacyBehaviors[3])
    }

    func testTooltipsAndHideOutside() throws {
        let h = try Harness()
        XCTAssertNil(h.element("statusTooltip"), Self.legacyBehaviors[4])
        h.send([
            "statusTooltip": .string("Weak network signal"),
            "statusTooltipWidth": .int(127),
            "statusTooltipHeight": .int(15),
            "tooltips": .list([
                .record(["id": .int(0), "text": .string("Your microphone is off"), "textWidth": .int(131), "textHeight": .int(15)]),
                .record(["id": .int(1), "text": .string("Alice's microphone is off"), "textWidth": .int(154), "textHeight": .int(15)]),
            ]),
        ])
        let tooltipTop = Self.statusTop(scale: 2) + 58 + 12
        let statusTooltip = CGRect(x: 287, y: tooltipTop, width: 147, height: 25)
        XCTAssertEqual(try h.frame("statusTooltip"), statusTooltip)
        XCTAssertEqual(try h.frame("statusTooltipText"), CGRect(x: 297, y: tooltipTop + 5, width: 127, height: 15))
        XCTAssertEqual(try h.frame("statusTooltipShimmer"), statusTooltip)
        guard case let .record(shimmer)? = h.element("statusTooltipShimmer")?.style.gradient else {
            return XCTFail(Self.legacyBehaviors[4])
        }
        XCTAssertEqual(shimmer["type"]?.asString, "shimmer")
        XCTAssertEqual(shimmer["static"], .bool(true))
        XCTAssertEqual(shimmer["band"]?.asDouble, 320)
        XCTAssertEqual(shimmer["duration"]?.asDouble, 0.7)
        XCTAssertEqual(shimmer["colors"]?.asList, [.string("#748391@0.2"), .string("#ffffff@0.3"), .string("clear")])
        XCTAssertEqual(try h.frame("tooltip_0"), CGRect(x: 273, y: 415, width: 175, height: 25))
        XCTAssertEqual(try h.frame("tooltipIcon_0"), CGRect(x: 278, y: 416, width: 24, height: 24))
        XCTAssertEqual(try h.frame("tooltipText_0"), CGRect(x: 307, y: 420, width: 131, height: 15))
        XCTAssertEqual(try h.frame("tooltip_1"), CGRect(x: 261, y: 380, width: 198, height: 25))
        XCTAssertEqual(try h.frame("tooltipIcon_1"), CGRect(x: 266, y: 381, width: 24, height: 24))
        XCTAssertEqual(try h.frame("tooltipText_1"), CGRect(x: 295, y: 385, width: 154, height: 15))
        func materialElement(in e: Element) -> Element? {
            if case .record = e.style.backdrop { return e }
            for child in e.children {
                if let found = materialElement(in: child) { return found }
            }
            return nil
        }
        for id in ["statusTooltip", "tooltip_0", "tooltip_1"] {
            let wrapper = try XCTUnwrap(h.element(id))
            let style = try XCTUnwrap(materialElement(in: wrapper)?.style.snapshot, id)
            XCTAssertEqual(wrapper.style.animation, id == "statusTooltip" ? 0 : 0.2, id)
            XCTAssertEqual(wrapper.style.transition, id == "statusTooltip" ? "|shrink@0.01" : "scale", id)
            if id != "statusTooltip" {
                XCTAssertEqual(style.width, wrapper.style.width, id)
                XCTAssertEqual(style.height, wrapper.style.height, id)
            }
            guard case let .record(backdrop) = style.backdrop else {
                return XCTFail(id)
            }
            XCTAssertEqual(backdrop["material"], .string("light"))
            if id == "statusTooltip" {
                guard case let .record(corners) = style.corners else { return XCTFail(id) }
                XCTAssertEqual(corners["all"]?.asDouble, 12.5)
                XCTAssertEqual(corners["curve"], .string("continuous"))
                XCTAssertTrue(style.clip)
                XCTAssertEqual(style.mask, .null)
            } else {
                guard case let .record(corners) = style.corners else { return XCTFail(id) }
                XCTAssertEqual(corners["all"]?.asDouble, (style.height ?? 0) / 2)
                XCTAssertEqual(corners["curve"], .string("continuous"))
                XCTAssertTrue(style.clip)
                XCTAssertEqual(style.mask, .string("capsule"))
                XCTAssertNil(style.onTap)
            }
        }
        h.send(["microWidth": .int(22), "microHeight": .int(22), "backingScale": .int(1)])
        XCTAssertEqual(try h.frame("tooltip_0"), CGRect(x: 274, y: 415, width: 173, height: 25))
        XCTAssertEqual(try h.frame("tooltipIcon_0"), CGRect(x: 279, y: 417, width: 22, height: 22))
        XCTAssertEqual(try h.frame("tooltipText_0"), CGRect(x: 306, y: 420, width: 131, height: 15))

        XCTAssertEqual(h.element("actions")?.style.opacity, 1, Self.legacyBehaviors[5])
        h.send(["hideOutside": .bool(true)])
        for id in ["actions", "statusBlock", "topButtons", "statusTooltip", "tooltip_0", "tooltip_1"] {
            XCTAssertEqual(h.element(id)?.style.opacity, 0, "\(id): \(Self.legacyBehaviors[5])")
        }
        try h.tap("settings")
        try h.tap("invite")
        XCTAssertTrue(h.calls.isEmpty)
        let peerTooltip = try XCTUnwrap(h.data["tooltips"]?.asList?.last)
        h.send(["statusTooltip": .string(""), "tooltips": .list([peerTooltip])])
        XCTAssertNil(h.element("statusTooltip"))
        XCTAssertNil(h.element("tooltip_0"))
        XCTAssertEqual(try h.frame("tooltip_1").maxY, 440)
    }

    func testNewMicrophoneTooltipSlidesFromItsCollapsedCentre() throws {
        let h = try Harness()
        let tooltip: [String: Value] = ["id": .int(0), "text": .string("Your microphone is off"), "textWidth": .int(131), "textHeight": .int(15)]
        var collapsed = tooltip
        collapsed["maskPath"] = .string("M 0 0 L 34 0 L 34 25 L 0 25 Z")
        collapsed["collapsed"] = .bool(true)
        h.send(["tooltips": .list([.record(collapsed)])])
        let start = try XCTUnwrap(h.element("tooltipMotion_0")?.style.snapshot, "PeerCallTooltipStatusView.reveal starts the tooltip shifted by (width - (microphone + 10)) / 2")
        XCTAssertEqual(start.offsetX, (175 - 34) / 2)
        XCTAssertEqual(start.animation, 0)
        var revealing = tooltip
        revealing["maskPath"] = .string("M 0 0 L 175 0 L 175 25 L 0 25 Z")
        revealing["revealing"] = .bool(true)
        h.send(["tooltips": .list([.record(revealing)])])
        let settled = try XCTUnwrap(h.element("tooltipMotion_0")?.style.snapshot, "and slides to its place on the TGUIKit spring over 0.5 s")
        XCTAssertEqual(settled.offsetX, 0)
        XCTAssertEqual(settled.animation, 0.5, accuracy: 0.0001)
        XCTAssertEqual(settled.animationCurve?.kind, .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5))
        XCTAssertEqual(try h.frame("tooltip_0"), CGRect(x: 273, y: 415, width: 175, height: 25))
    }

    func testCapabilityTrust() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("PrivateCallScreen/Sources/Loom/call.peer.loom"), encoding: .utf8)
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user), Self.legacyBehaviors[6])
    }

    func testSecretKeyDefaultsAndRemoval() throws {
        let h = try Harness(sendInitialData: false)
        let ids = ["secretKey", "secretKeyPanel", "secretKeyOverlay"]
        for id in ids {
            XCTAssertNil(h.element(id), Self.legacyBehaviors[7])
        }
        h.send(["secretKey": .string("😀🐶🚗🍎"), "secretKeyRevealed": .bool(true)])
        for id in ids {
            XCTAssertNotNil(h.element(id), Self.legacyBehaviors[11])
        }
        h.send(["secretKey": .string("")])
        for id in ids {
            XCTAssertNil(h.element(id), Self.legacyBehaviors[7])
        }
    }

    func testConcealedSecretKeyFrameFadeAndTap() throws {
        let h = try Harness()
        let key = "😀🐶🚗🍎"
        h.send(["secretKey": .string(key)])
        let element = try XCTUnwrap(h.element("secretKey"))
        let artwork = try XCTUnwrap(h.element("secretKeyArtwork"))
        XCTAssertEqual(artwork.style.image, "peerCall:secretKey:\(key)")
        XCTAssertEqual(artwork.style.contentMode, "fit")
        XCTAssertEqual(element.style.accessibilityLabel, key)
        XCTAssertEqual(element.style.accessibilityRole, "button")
        XCTAssertEqual(element.style.pressScale, 1.03)
        XCTAssertEqual(try h.frame("secretKey"), CGRect(x: 310, y: 10, width: 100, height: 25))
        XCTAssertNil(h.element("secretKeyPanel"))
        XCTAssertNil(h.element("secretKeyOverlay"))

        h.send(["largeVideo": .bool(true), "keyAnimationDuration": .double(0.2)])
        XCTAssertTrue(element === h.element("secretKey"))
        XCTAssertEqual(try h.frame("secretKey"), CGRect(x: 561, y: 10, width: 100, height: 25))
        h.send(["inviteVisible": .bool(false)])
        XCTAssertEqual(try h.frame("secretKey"), CGRect(x: 586, y: 10, width: 100, height: 25))
        h.send(["inviteVisible": .bool(true)])
        XCTAssertEqual(element.style.animation, 0.2)
        XCTAssertEqual(element.style.animationCurve?.kind, .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5))
        XCTAssertEqual(element.style.opacity, 1)
        h.send(["hideOutside": .bool(true)])
        XCTAssertEqual(element.style.opacity, 0)
        h.send(["hideOutside": .bool(false)])
        XCTAssertEqual(element.style.opacity, 1)
        try h.tap("secretKey")
        XCTAssertEqual(h.calls.map(\.0), ["toggleSecretKey"], Self.legacyBehaviors[7])
    }

    func testRevealedSecretKeyPanelLayoutAndDismissal() throws {
        let h = try Harness()
        h.send(["secretKey": .string("😀🐶🚗🍎"), "largeVideo": .bool(true)])
        let key = try XCTUnwrap(h.element("secretKey"))
        try h.tap("secretKey")
        let info: Value = .list([
            .record(["text": .string("If emoji on ")]),
            .record(["text": .string("Alice"), "weight": .string("medium")]),
            .record(["text": .string(" screen are the same, this call is 100% secure.")]),
        ])
        h.send(["secretKeyRevealed": .bool(true), "keyAnimationDuration": .double(0.2), "secretKeyInfo": info, "secretKeyOKColor": .string("#757676")])
        XCTAssertTrue(key === h.element("secretKey"))
        XCTAssertEqual(try h.frame("secretKey"), CGRect(x: 260, y: 225, width: 200, height: 50))

        let panel = try h.frame("secretKeyPanel")
        let header = try h.frame("secretKeyHeader")
        let explanation = try h.frame("secretKeyInfo")
        let ok = try h.frame("secretKeyOK")
        let okTitle = try h.frame("secretKeyOKTitle")
        XCTAssertEqual(panel.width, 300)
        XCTAssertEqual(panel.height, 20 + header.height + 20 + 40 + 20 + explanation.height + 20 + 40 + 20)
        XCTAssertEqual(panel.origin, CGPoint(x: 210, y: round((560 - panel.height) / 2)))
        XCTAssertEqual(try h.frame("secretKeyPanelSurface"), panel)
        XCTAssertEqual(try h.frame("secretKeyMaterial"), panel)
        XCTAssertNil(h.element("secretKeyPanelSurface")?.style.foreground)
        XCTAssertEqual(h.element("secretKeyPanelSurface")?.style.accessibilityRole, "none")
        XCTAssertEqual(header.minY - panel.minY, 20)
        XCTAssertEqual(explanation.minY - header.maxY, 80)
        XCTAssertEqual(ok.minY - explanation.maxY, 20)
        XCTAssertEqual(panel.maxY - ok.maxY, 20)
        XCTAssertEqual(header.width, CGFloat("PeerCall.Screen.E2E".count * 7))
        XCTAssertEqual([explanation.width, ok.width], [260, 260])
        XCTAssertEqual(header.minX, panel.minX + round((300 - header.width) / 2))
        XCTAssertEqual([explanation.midX, ok.midX], [360, 360])
        XCTAssertEqual(ok.height, 40)
        XCTAssertEqual(okTitle.minX, ok.minX + round((260 - okTitle.width) / 2))
        XCTAssertEqual(okTitle.minY, ok.minY + floor((40 - okTitle.height) / 2))
        XCTAssertEqual(h.element("secretKeyHeader")?.style.text, "PeerCall.Screen.E2E")
        XCTAssertEqual(h.element("secretKeyHeader")?.style.font.size, 14)
        XCTAssertEqual(h.element("secretKeyHeader")?.style.font.weight, "medium")
        XCTAssertEqual(h.element("secretKeyInfo")?.style.text, LoomSpans.plainText(info))
        XCTAssertEqual(h.element("secretKeyInfo")?.style.spans, info)
        XCTAssertEqual(h.element("secretKeyInfo")?.style.font.size, 13)
        XCTAssertEqual(h.element("secretKeyInfo")?.style.foreground, ColorRef("#ffffff@0.8"))
        XCTAssertEqual(h.element("secretKeyOKTitle")?.style.text, "Modal.OK")
        XCTAssertEqual(h.element("secretKeyOKTitle")?.style.font.weight, "medium")
        guard case let .record(okCorners)? = h.element("secretKeyOK")?.style.corners else { return XCTFail("secretKeyOK corners") }
        XCTAssertEqual(okCorners["all"]?.asDouble, 10)
        XCTAssertEqual(okCorners["curve"]?.asString, "continuous")
        XCTAssertEqual(h.element("secretKeyOK")?.style.background, ColorRef("#757676@0.35"))
        XCTAssertEqual(h.element("secretKeyOK")?.style.pressScale, 1.03)

        let panelStyle = try XCTUnwrap(h.element("secretKeyPanel")?.style.snapshot)
        let material = try XCTUnwrap(h.element("secretKeyMaterial")?.style)
        guard case let .record(backdrop) = material.backdrop,
              case let .record(corners) = panelStyle.corners,
              case let .record(shadow) = panelStyle.shadowStyle else {
            return XCTFail(Self.legacyBehaviors[8])
        }
        XCTAssertEqual(backdrop["material"], .string("ultraDark"))
        XCTAssertEqual(material.cornerRadius, 10)
        XCTAssertFalse(panelStyle.clip)
        XCTAssertEqual(corners["all"]?.asDouble, 10)
        XCTAssertEqual(corners["curve"], .string("continuous"))
        XCTAssertEqual(shadow["radius"]?.asDouble, 10)
        XCTAssertEqual(shadow["opacity"]?.asDouble, 0.35)
        XCTAssertEqual(shadow["x"]?.asDouble, 0)
        XCTAssertEqual(shadow["y"]?.asDouble, 0)
        XCTAssertEqual(shadow["color"], .string("#000000"))
        XCTAssertEqual(shadow["path"], .bool(false))
        XCTAssertEqual(panelStyle.transition, "softGrow@0.8/0.2|fade")
        XCTAssertEqual(panelStyle.animation, 0.2)
        XCTAssertEqual(try h.frame("secretKeyOverlay"), CGRect(x: 0, y: 0, width: 720, height: 560))
        XCTAssertEqual(h.element("secretKeyOverlay")?.style.accessibilityLabel, "VoiceOver.Common.Hide")
        XCTAssertNil(h.element("secretKeyOverlay")?.style.foreground)
        try h.tap("secretKeyPanelSurface")
        XCTAssertEqual(h.calls.count, 1)

        for id in ["secretKeyOK", "secretKeyOverlay", "secretKey"] {
            try h.tap(id)
            h.send(["secretKeyRevealed": .bool(false)])
            XCTAssertNil(h.element("secretKeyPanel"))
            XCTAssertNil(h.element("secretKeyOverlay"))
            XCTAssertEqual(try h.frame("secretKey"), CGRect(x: 561, y: 10, width: 100, height: 25))
            h.send(["secretKeyRevealed": .bool(true)])
        }
        XCTAssertEqual(h.calls.map(\.0), Array(repeating: "toggleSecretKey", count: 4))
        XCTAssertEqual(h.calls.map(\.1), [[.bool(true)], [], [], [.bool(true)]])
    }

    func testWindowResizeRepositionsChromeElements() throws {
        let h = try Harness()
        h.send([
            "avatarVisible": .bool(true),
            "secretKey": .string("😀🐶🚗🍎"),
            "actions": .list([Self.action("mute", title: "Mute"), Self.action("end", title: "End")]),
            "participants": Self.participants([401, 402], textWidth: 72),
        ])
        let initialAvatarTop = floor(560.0 / 3.0 * 2.0) / 2.0 - 78.0
        XCTAssertEqual(try h.avatarFrame(), CGRect(x: 300, y: initialAvatarTop, width: 120, height: 120))
        XCTAssertEqual(try h.frame("statusBlock").minY, initialAvatarTop + 120 + 32)
        XCTAssertEqual(try h.frame("actions").minY, 560 - 110)

        h.send(["width": .double(960), "height": .double(680)])
        let resizedAvatarTop = floor(680.0 / 3.0 * 2.0) / 2.0 - 78.0
        XCTAssertEqual(try h.avatarFrame(), CGRect(x: 420, y: resizedAvatarTop, width: 120, height: 120))
        XCTAssertEqual(try h.frame("statusBlock").minX, 330)
        XCTAssertEqual(try h.frame("statusBlock").minY, resizedAvatarTop + 120 + 32)
        XCTAssertEqual(try h.frame("actions").minY, 680 - 110)
        XCTAssertEqual(try h.frame("settings").maxX, 960 - 5)
        XCTAssertEqual(try h.frame("secretKey").minX, 430)
        XCTAssertEqual(try h.frame("participantsPill").minY, resizedAvatarTop + 120 + 32 + 58 + 10)
    }
}
