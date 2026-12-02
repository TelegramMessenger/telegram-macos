import AppKit
import XCTest
import TelegramCore
import TGUIKit
import InputDataUI
import Localization
import LoomUI
@testable import CallVideoLayer
@testable import PrivateCallScreen

final class PeerCallChromeLazyTests: XCTestCase {
    static let behaviors = [
        "1. PeerCallScreenView always mounts PeerCallSurfaceHost on its first state and drives top buttons, actions, status, tooltips, secret key and conference participants through PeerCallChromeLoomLibrary",
        "2. The participant pill draws at status.maxY + 10, passes clicks through, fades out when emptied, and leaves the native avatar at its expected frame",
        "3. The Loom secret key, panel and overlay render at their expected concealed, large-video and revealed frames, reject first responder and toggle via key, OK and overlay taps while the panel surface absorbs clicks",
        "4. Resizing PeerCallScreenView immediately repositions the Loom chrome, avatar, top buttons, actions, secret key and hosted videos",
    ]

    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: _NSLocalizedString) }
    private var windows: [NSWindow] = []

    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private final class Calls {
        var settings = 0
        var invite = 0
        var toggleSecretKey = 0
        var actions: [PeerCallActionType] = []
    }

    private func makeArguments(calls: Calls) -> Arguments {
        let arguments = Arguments(toggleSecretKey: { calls.toggleSecretKey += 1 }, openSettings: { calls.settings += 1 }, addMembers: { calls.invite += 1 })
        let environment = self.environment
        arguments.loomEnvironment = { environment }
        return arguments
    }

    private func makeScreen(
        _ external: ExternalPeerCallState,
        size: NSSize = NSMakeSize(720, 560),
        revealed: Bool = false,
        largeVideo: Bool = false,
        tooltip: String? = nil,
        calls: Calls = Calls(),
        transition: ContainedViewLayoutTransition = .immediate
    ) -> (PeerCallScreenView, NSWindow) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let view = PeerCallScreenView(frame: NSRect(origin: .zero, size: size))
        window.contentView = view
        let actions = peerCallActionSpecs(external).map { spec in
            makeAction(type: spec.type, text: spec.type.title, resource: spec.type.resource, active: spec.active, enabled: spec.enabled, interactive: spec.interactive, attract: spec.attract, action: {
                calls.actions.append(spec.type)
            })
        }
        var state = peerCallState(makeState(external, peer: makeUser(firstName: "Alice"), accountPeer: makeUser(id: 2, firstName: "Me")), applying: external, actions: actions)
        state.statusTooltip = tooltip
        let arguments = makeArguments(calls: calls)
        var video = PeerCallVideoViewState()
        if largeVideo {
            let incoming = CallVideoView(frame: .zero)
            incoming.videoMetrics = .init(resolution: size, rotationAngle: 0, followsDeviceOrientation: false, sourceId: 0)
            video.incomingView = incoming
        }
        view.updateState(state, videoViewState: video, arguments: arguments, transition: transition)
        view.updateLayout(size: view.frame.size, transition: transition)
        if revealed {
            state.secretKeyViewState = .revealed
            view.updateState(state, videoViewState: video, arguments: arguments, transition: .immediate)
            view.updateLayout(size: view.frame.size, transition: .immediate)
        }
        return (view, window)
    }

    private var muted: ExternalPeerCallState {
        makeExternal(.active(startTime: startedSecondsAgo(65), reception: 1, emoji: "😀🐶🚗🍎"), videoState: .inactive(true), isMuted: true, remoteAudioState: .muted)
    }

    func testActionsSpringFromTheCenterAndShrinkOnRemoval() throws {
        let frame = NSRect(x: 0, y: 0, width: 720, height: 560)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let host = try XCTUnwrap(PeerCallSurfaceHost(environment: environment))
        host.frame = frame
        window.contentView = host
        let loomView = try XCTUnwrap(host.loomView)
        let arguments = makeArguments(calls: Calls())
        let ringing = makeExternal(.ringing)
        func state(_ external: ExternalPeerCallState) -> PeerCallState {
            let actions = peerCallActionSpecs(external).map { spec in
                makeAction(type: spec.type, text: spec.type.title, resource: spec.type.resource, active: spec.active,
                           enabled: spec.enabled, interactive: spec.interactive, attract: spec.attract, action: {})
            }
            return peerCallState(makeState(external), applying: external, actions: actions)
        }
        host.update(state(ringing), arguments: arguments, hideOutside: false, largeVideo: false, keyAnimationDuration: 0)
        loomView.updateNow()
        let accept = try XCTUnwrap(loomView.element(withId: "action_accept")?.renderObject as? CALayer)
        let mute = try XCTUnwrap(loomView.element(withId: "action_mute")?.renderObject as? CALayer)
        let muteStart = mute.position
        XCTAssertNil(accept.animation(forKey: "appear"))

        let active = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""), videoState: .inactive(true))
        host.update(state(active), arguments: arguments, hideOutside: false, largeVideo: false, keyAnimationDuration: 0.2)
        XCTAssertNil(loomView.element(withId: "action_accept"))
        XCTAssertEqual((accept.animation(forKey: "retireScale") as? CABasicAnimation)?.toValue as? Double, 0.01)
        XCTAssertEqual(loomView.element(withId: "action_mute")?.renderObject as? CALayer, mute)
        XCTAssertNotEqual(mute.position.x, muteStart.x)
        XCTAssertTrue((mute.animationKeys() ?? []).contains { (mute.animation(forKey: $0) as? CASpringAnimation)?.keyPath == "position" })

        let video = try XCTUnwrap(loomView.element(withId: "action_video")?.renderObject as? CALayer)
        XCTAssertEqual((video.animation(forKey: "appear") as? CASpringAnimation)?.fromValue as? Double, 0.01)
        let move = try XCTUnwrap((video.animationKeys() ?? []).compactMap { video.animation(forKey: $0) as? CASpringAnimation }.first { $0.keyPath == "position" })
        XCTAssertEqual((move.fromValue as? NSValue)?.pointValue.x, 360)

        let artwork = try XCTUnwrap(loomView.element(withId: "image_mute")?.renderObject as? CALayer)
        var muted = active
        muted.isMuted = true
        host.update(state(muted), arguments: arguments, hideOutside: false, largeVideo: false, keyAnimationDuration: 0.2)
        loomView.updateNow()
        XCTAssertTrue(loomView.element(withId: "image_mute")?.renderObject as? CALayer === artwork)
        XCTAssertEqual((artwork.animation(forKey: "contents") as? CABasicAnimation)?.duration, 0.2)
        let mask = try XCTUnwrap(loomView.element(withId: "actionMask_mute")?.renderObject as? CALayer)
        XCTAssertNil(mask.animation(forKey: "contents"))
    }

    func testPointerRoutingForInactiveLoadingAndFadedControls() throws {
        let frame = NSRect(x: 0, y: 0, width: 720, height: 560)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let container = NSView(frame: frame)
        let background = NSView(frame: frame)
        window.contentView = container
        container.addSubview(background)
        let host = try XCTUnwrap(PeerCallSurfaceHost(environment: environment))
        host.frame = frame
        container.addSubview(host)
        let loomView = try XCTUnwrap(host.loomView)
        let calls = Calls()
        let arguments = makeArguments(calls: calls)
        let active = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: "😀🐶🚗🍎"), videoState: .inactive(true))

        func update(_ external: ExternalPeerCallState, loading: Bool = false, faded: Bool = false, render: Bool = true) {
            let actions = peerCallActionSpecs(external).map { spec in
                makeAction(type: spec.type, text: spec.type.title, resource: spec.type.resource, active: spec.active,
                           enabled: spec.enabled, loading: spec.type == .screencast && loading, interactive: spec.interactive, attract: spec.attract,
                           action: { calls.actions.append(spec.type) })
            }
            let state = peerCallState(makeState(external), applying: external, actions: actions)
            host.update(state, arguments: arguments, hideOutside: faded, largeVideo: faded, keyAnimationDuration: 0)
            if render { loomView.updateNow() }
        }

        func event(_ type: NSEvent.EventType, on id: String) throws -> NSEvent {
            let element = try XCTUnwrap(loomView.element(withId: id), id)
            let bounds = loomView.rect(of: element)
            let point = loomView.convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }

        func receiver(_ down: NSEvent) -> NSView? {
            let location = container.superview?.convert(down.locationInWindow, from: nil) ?? down.locationInWindow
            return container.hitTest(location)
        }

        update(makeExternal(.ringing, videoState: .inactive(true)))
        for id in ["settings", "invite"] {
            let element = try XCTUnwrap(loomView.element(withId: id), id)
            XCTAssertEqual(element.style.opacity, 1, id)
            XCTAssertTrue(receiver(try event(.leftMouseDown, on: id)) === background, id)
        }

        update(makeExternal(.connecting, videoState: .inactive(true)))
        XCTAssertEqual(loomView.element(withId: "action_video")?.style.opacity, 1)
        XCTAssertTrue(receiver(try event(.leftMouseDown, on: "action_video")) === background)

        update(active, loading: true)
        XCTAssertTrue(receiver(try event(.leftMouseDown, on: "action_screencast")) === background)
        for id in ["action_video", "settings", "invite", "secretKey"] {
            let down = try event(.leftMouseDown, on: id)
            let up = try event(.leftMouseUp, on: id)
            let target = try XCTUnwrap(receiver(down), id)
            XCTAssertTrue(target === host, id)
            target.mouseDown(with: down)
            target.mouseUp(with: up)
        }
        XCTAssertEqual(calls.actions, [.video])
        XCTAssertEqual(calls.settings, 1)
        XCTAssertEqual(calls.invite, 1)
        XCTAssertEqual(calls.toggleSecretKey, 1)

        for id in ["action_video", "settings", "invite", "secretKey"] {
            update(active)
            let down = try event(.leftMouseDown, on: id)
            let up = try event(.leftMouseUp, on: id)
            host.mouseDown(with: down)
            update(active, faded: true, render: false)
            host.mouseUp(with: up)
            loomView.updateNow()
            XCTAssertTrue(receiver(try event(.leftMouseDown, on: id)) === background, id)
        }
        XCTAssertEqual(calls.actions, [.video])
        XCTAssertEqual(calls.settings, 1)
        XCTAssertEqual(calls.invite, 1)
        XCTAssertEqual(calls.toggleSecretKey, 1)
    }

    private func avatarFrame(in view: LoomView) throws -> NSRect {
        try loomFrame("callAvatarGroup", in: view).insetBy(dx: 40, dy: 40)
    }

    private func loomFrame(_ id: String, in view: LoomView) throws -> NSRect {
        let element = try XCTUnwrap(view.element(withId: id), id)
        var frame = element.frame
        var parent = element.layoutParent
        while let current = parent {
            frame = frame.offsetBy(dx: current.frame.minX, dy: current.frame.minY)
            parent = current.layoutParent
        }
        return frame
    }

    private func conference(participantCount: Int) -> ExternalPeerCallState {
        var external = makeExternal(.ringing, conferenceReference: conferenceMessageId)
        external.participants = (0..<participantCount).map { makeUser(id: Int64(401 + $0), firstName: "Member \($0 + 1)") }
        return external
    }

    private func removeParticipants(from view: PeerCallScreenView, calls: Calls, transition: ContainedViewLayoutTransition) {
        let external = conference(participantCount: 0)
        let state = makeState(external, peer: makeUser(firstName: "Alice"), accountPeer: makeUser(id: 2, firstName: "Me"))
        view.updateState(state, videoViewState: PeerCallVideoViewState(), arguments: makeArguments(calls: calls), transition: transition)
        view.updateLayout(size: view.frame.size, transition: transition)
    }

    func testLoomChromeMountsAndHandlesTopButtonsAndActions() throws {
        let calls = Calls()
        let (view, _) = makeScreen(muted, tooltip: "Weak network", calls: calls)
        XCTAssertEqual(view.subviews.filter { $0 is PeerCallSurfaceHost }.count, 1, Self.behaviors[0])
        let chrome = try XCTUnwrap(view.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first)
        let loomView = try XCTUnwrap(chrome.loomView)
        loomView.updateNow()

        let settings = try loomFrame("settings", in: loomView)
        XCTAssertEqual(settings.maxX, 720 - 5)
        XCTAssertEqual(settings.minY, 5)
        XCTAssertEqual(settings.size, PeerCallChromeLoomLibrary.settingsSize)
        XCTAssertNotNil(loomView.element(withId: "invite"))
        XCTAssertNotNil(loomView.element(withId: "statusTooltip"))
        XCTAssertNotNil(loomView.element(withId: "tooltip_0"))
        XCTAssertNotNil(loomView.element(withId: "tooltip_1"))

        for id in ["settings", "invite", "action_mute"] {
            let element = try XCTUnwrap(loomView.element(withId: id), id)
            XCTAssertFalse(element.style.disabled, id)
            loomView.runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        }
        XCTAssertEqual(calls.settings, 1)
        XCTAssertEqual(calls.invite, 1)
        XCTAssertEqual(calls.actions, [.mute])

        let (ringing, _) = makeScreen(makeExternal(.ringing))
        let ringingView = try XCTUnwrap(ringing.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first?.loomView)
        ringingView.updateNow()
        XCTAssertEqual(ringingView.element(withId: "settings")?.style.disabled, true)
        XCTAssertEqual(ringingView.element(withId: "invite")?.style.disabled, true)

        var noConference = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""))
        noConference.supportsConferenceCalls = false
        let (active, _) = makeScreen(noConference)
        let activeView = try XCTUnwrap(active.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first?.loomView)
        activeView.updateNow()
        XCTAssertNil(activeView.element(withId: "invite"))
        XCTAssertNotNil(activeView.element(withId: "settings"))

        let (confView, _) = makeScreen(makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""), conferenceReference: conferenceMessageId))
        let confLoomView = try XCTUnwrap(confView.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first?.loomView)
        confLoomView.updateNow()
        XCTAssertNil(confLoomView.element(withId: "invite"))
        XCTAssertNil(confLoomView.element(withId: "settings"))
    }

    func testParticipantsPillLayoutAndRemoval() throws {
        for count in [1, 2, 3, 5] {
            let external = conference(participantCount: count)
            let calls = Calls()
            let (loom, _) = makeScreen(external, calls: calls)
            let chrome = try XCTUnwrap(loom.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first)
            let loomView = try XCTUnwrap(chrome.loomView)
            loomView.updateNow()

            let title = L.chat.groupCallMembers(count)
            let textLayout = TextViewLayout(.initialize(string: title, color: .white, font: .medium(.text)))
            textLayout.measure(width: .greatestFiniteMagnitude)
            let expectedWidth = 3 + CGFloat(24 * min(count, 3)) + 5 + textLayout.layoutSize.width + 8
            let avatarTop = floorToScreenPixels(560.0 / 3.0) - 78
            let expectedY = avatarTop + 120 + 32 + 58 + 10
            let expectedPill = NSRect(x: round((720 - expectedWidth) / 2), y: expectedY, width: expectedWidth, height: 30)

            XCTAssertEqual(try loomFrame("participantsPill", in: loomView), expectedPill, Self.behaviors[1])
            XCTAssertEqual(loomView.element(withId: "participantsText")?.style.text, title)
            XCTAssertNil(loomView.element(withId: "participantAvatar_\(external.participants[0].id.toInt64())"))
            XCTAssertNil(loomView.element(withId: "settings"))
            XCTAssertNil(loomView.element(withId: "invite"))
            XCTAssertEqual(try avatarFrame(in: loomView), NSRect(x: (720 - 120) / 2, y: avatarTop, width: 120, height: 120))
            XCTAssertNil(chrome.hitTest(CGPoint(x: expectedPill.midX, y: expectedPill.midY)))

            removeParticipants(from: loom, calls: calls, transition: .immediate)
            loomView.updateNow()
            XCTAssertNil(loomView.element(withId: "participantsPill"))
        }
    }

    func testLoomParticipantPillFadesWithoutScaling() throws {
        let animated = ContainedViewLayoutTransition.animated(duration: 0.2, curve: .spring)
        for insertion in [ContainedViewLayoutTransition.immediate, animated] {
            let calls = Calls()
            let (view, _) = makeScreen(conference(participantCount: 3), calls: calls, transition: insertion)
            let chrome = try XCTUnwrap(view.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first)
            let loomView = try XCTUnwrap(chrome.loomView)
            loomView.updateNow()
            let pill = try XCTUnwrap(loomView.element(withId: "participantsPill"))
            let layer = try XCTUnwrap(pill.renderObject as? CALayer)
            XCTAssertNil(layer.animation(forKey: "appear"))
            XCTAssertNil(layer.animation(forKey: "appearOpacity"))
            removeParticipants(from: view, calls: calls, transition: animated)
            loomView.updateNow()
            XCTAssertNil(loomView.element(withId: "participantsPill"))
            XCTAssertNil(layer.animation(forKey: "retireScale"))
            let fade = try XCTUnwrap(layer.animation(forKey: "retire") as? CABasicAnimation)
            XCTAssertEqual(fade.keyPath, "opacity")
            XCTAssertEqual(fade.duration, 0.2)
            XCTAssertEqual(fade.fromValue as? Float, 1)
            XCTAssertEqual(fade.toValue as? Float, 0)
            let timing = try XCTUnwrap(fade.timingFunction)
            let expectedTiming = CAMediaTimingFunction(name: .easeOut)
            for index in 0..<4 {
                var point = [Float](repeating: 0, count: 2)
                var expected = point
                timing.getControlPoint(at: index, values: &point)
                expectedTiming.getControlPoint(at: index, values: &expected)
                XCTAssertEqual(point, expected)
            }
        }
    }

    func testSecretKeyFramesAndRevealDismissFlow() throws {
        for (revealed, largeVideo) in [(false, false), (false, true), (true, false)] {
            let calls = Calls()
            let (loom, _) = makeScreen(muted, revealed: revealed, largeVideo: largeVideo, calls: calls)
            let chrome = try XCTUnwrap(loom.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first)
            let loomView = try XCTUnwrap(chrome.loomView)
            loomView.updateNow()
            XCTAssertFalse(chrome.acceptsFirstResponder, Self.behaviors[2])
            XCTAssertFalse(loomView.acceptsFirstResponder)
            XCTAssertTrue(chrome.acceptsFirstMouse(for: nil))

            let key = try loomFrame("secretKey", in: loomView)
            if revealed {
                XCTAssertEqual(key, NSRect(x: 260, y: 225, width: 200, height: 50))
            } else if largeVideo {
                let invite = try loomFrame("invite", in: loomView)
                XCTAssertEqual(key, NSRect(x: invite.minX - 105, y: 10, width: 100, height: 25))
            } else {
                XCTAssertEqual(key, NSRect(x: 310, y: 10, width: 100, height: 25))
            }

            let keyCenter = CGPoint(x: key.midX, y: key.midY)
            XCTAssertTrue(chrome.hitTest(keyCenter) === chrome)
            XCTAssertEqual(loomView.interactiveElement(at: keyCenter)?.style.id, "secretKey")
            let outside = CGPoint(x: 12, y: 180)

            if revealed {
                let panel = try loomFrame("secretKeyPanel", in: loomView)
                XCTAssertEqual(panel.width, 300)
                XCTAssertEqual(panel.minX, 210)
                XCTAssertEqual(try loomFrame("secretKeyOverlay", in: loomView), loom.bounds)
                let info = NSAttributedString.initialize(string: L.peerCall.screenE2EInfo("Alice", "100%"))
                    .detectBold(with: .medium(.text))
                XCTAssertEqual(loomView.element(withId: "secretKeyInfo")?.style.text, info.string)
                XCTAssertTrue(chrome.hitTest(outside) === chrome)
                XCTAssertEqual(loomView.interactiveElement(at: outside)?.style.id, "secretKeyOverlay")
                let ok = try loomFrame("secretKeyOK", in: loomView)
                XCTAssertEqual(loomView.interactiveElement(at: CGPoint(x: ok.midX, y: ok.midY))?.style.id, "secretKeyOK")
                let surface = try XCTUnwrap(loomView.interactiveElement(at: CGPoint(x: panel.minX + 15, y: panel.minY + 15)))
                XCTAssertEqual(surface.style.id, "secretKeyPanelSurface")
                loomView.runtime.perform(action: try XCTUnwrap(surface.style.onTap), on: surface)
                XCTAssertEqual(calls.toggleSecretKey, 0)
            } else {
                XCTAssertNil(loomView.element(withId: "secretKeyOverlay"))
                XCTAssertNil(loomView.element(withId: "secretKeyPanel"))
                XCTAssertNil(chrome.hitTest(outside))
            }

            let ids = revealed ? ["secretKey", "secretKeyOK", "secretKeyOverlay"] : ["secretKey"]
            for id in ids {
                let element = try XCTUnwrap(loomView.element(withId: id))
                loomView.runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            }
            XCTAssertEqual(calls.toggleSecretKey, ids.count)
        }
    }

    func testLargeVideoKeepsTheEncryptionKeyClearOfTheInviteButton() throws {
        let calls = Calls()
        let (view, _) = makeScreen(muted, largeVideo: true, calls: calls)
        let chrome = try XCTUnwrap(view.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first)
        let loomView = try XCTUnwrap(chrome.loomView)
        loomView.updateNow()

        let key = try loomFrame("secretKey", in: loomView)
        let invite = try loomFrame("invite", in: loomView)
        XCTAssertEqual(invite.minX - key.maxX, 5)
        let point = CGPoint(x: invite.midX, y: invite.midY)
        let target = try XCTUnwrap(loomView.interactiveElement(at: point))
        XCTAssertEqual(target.style.id, "invite")
        loomView.runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
        XCTAssertEqual(calls.invite, 1)
        XCTAssertEqual(calls.toggleSecretKey, 0)
    }

    func testMountedCompactCallKeepsBetaAvatarAndTitleOrigins() throws {
        let size = NSSize(width: 360, height: 620)
        let (audio, audioWindow) = makeScreen(makeExternal(.ringing), size: size)
        XCTAssertTrue(audio.window === audioWindow)
        let audioChrome = try XCTUnwrap(audio.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first?.loomView)
        let avatarTop = floorToScreenPixels(size.height / 3) - 78
        audioChrome.updateNow()
        XCTAssertEqual(try avatarFrame(in: audioChrome), NSRect(x: 120, y: avatarTop, width: 120, height: 120))
        XCTAssertEqual(try loomFrame("callTitle", in: audioChrome).minY, avatarTop + 120 + 32)

        let (video, videoWindow) = makeScreen(muted, size: size, largeVideo: true)
        XCTAssertTrue(video.window === videoWindow)
        let videoChrome = try XCTUnwrap(video.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first?.loomView)
        videoChrome.updateNow()
        XCTAssertNil(videoChrome.element(withId: "callAvatarGroup"))
        XCTAssertEqual(try loomFrame("callTitle", in: videoChrome).minY, 10)
    }

    func testWindowResizeRelayoutsChromeAndAvatar() throws {
        let (view, _) = makeScreen(muted, size: NSMakeSize(720, 560))
        let chrome = try XCTUnwrap(view.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first)
        let loomView = try XCTUnwrap(chrome.loomView)
        loomView.updateNow()

        XCTAssertEqual(chrome.frame, NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[3])
        XCTAssertEqual(try avatarFrame(in: loomView), NSRect(x: 300, y: floorToScreenPixels(560.0 / 3.0) - 78, width: 120, height: 120))
        XCTAssertEqual(try loomFrame("actions", in: loomView).minY, 560 - 110)

        view.frame = NSRect(x: 0, y: 0, width: 960, height: 680)
        view.layout()
        loomView.updateNow()

        XCTAssertEqual(chrome.frame, NSRect(x: 0, y: 0, width: 960, height: 680), Self.behaviors[3])
        XCTAssertEqual(try avatarFrame(in: loomView), NSRect(x: 420, y: floorToScreenPixels(680.0 / 3.0) - 78, width: 120, height: 120))
        XCTAssertEqual(try loomFrame("actions", in: loomView).minY, 680 - 110)
        XCTAssertEqual(try loomFrame("settings", in: loomView).maxX, 960 - 5)
        XCTAssertEqual(try loomFrame("secretKey", in: loomView).minX, 430)

        let (conf, _) = makeScreen(conference(participantCount: 2), size: NSMakeSize(380, 600))
        let confChrome = try XCTUnwrap(conf.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first)
        let confView = try XCTUnwrap(confChrome.loomView)
        confView.updateNow()
        XCTAssertEqual(confChrome.frame, NSRect(x: 0, y: 0, width: 380, height: 600))

        conf.frame = NSRect(x: 0, y: 0, width: 480, height: 720)
        conf.layout()
        confView.updateNow()
        XCTAssertEqual(confChrome.frame, NSRect(x: 0, y: 0, width: 480, height: 720))
        XCTAssertEqual(try avatarFrame(in: confView).minX, 180)
        XCTAssertEqual(try loomFrame("actions", in: confView).minY, 720 - 110)
    }

    func testSecretKeyImageIsCachedAndClearedWhenTheKeyChanges() throws {
        let images = PeerCallChromeImages()
        let first = "😀🐶🚗🍎"
        let second = "🍎🚗🐶😀"
        func load(_ key: String, size: CGSize, expectation: XCTestExpectation? = nil, update: @escaping (CGImage?) -> Void) -> LoomImageRequest? {
            images.loadImage("peerCall:secretKey:\(key)", size: size, scale: 2) { image, animated in
                XCTAssertFalse(animated)
                update(image)
                expectation?.fulfill()
            }
        }

        images.updateSecretKey(first)
        let loaded = expectation(description: "first emoji image")
        let concealed = CGSize(width: 100, height: 25)
        var firstImage: CGImage?
        let firstRequest = load(first, size: concealed, expectation: loaded) { firstImage = $0 }
        wait(for: [loaded], timeout: 15)
        withExtendedLifetime(firstRequest) {}
        let cached = try XCTUnwrap(firstImage)

        images.updateSecretKey(first)
        let revealed = CGSize(width: 200, height: 50)
        let cachedRequest = load(first, size: revealed) { XCTAssertTrue($0 === cached) }
        withExtendedLifetime(cachedRequest) {}
        images.updateSecretKey(second)
        XCTAssertNil(load(first, size: concealed) { XCTAssertNil($0) })

        let replaced = expectation(description: "replacement emoji image")
        let secondRequest = load(second, size: concealed, expectation: replaced) {
            XCTAssertNotNil($0)
            XCTAssertFalse($0 === cached)
        }
        wait(for: [replaced], timeout: 15)
        withExtendedLifetime(secondRequest) {}
        images.updateSecretKey(nil)
        XCTAssertNil(load(second, size: concealed) { XCTAssertNil($0) })
    }
}
