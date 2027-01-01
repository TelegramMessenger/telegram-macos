import XCTest
import TelegramCore
import Colors
import InputDataUI
import Localization
import LoomCore
import LoomUI
@testable import CallVideoLayer
@testable import PrivateCallScreen

final class PeerCallChromeLazyTests: PeerCallTestCase {
    static let behaviors = [
        "1. PeerCallPresenter mounts the standard Loom controller view on its first state and drives top buttons, actions, status, tooltips, secret key and conference participants through PeerCallChrome",
        "2. The participant pill draws at status.maxY + 10, passes clicks through, fades out when emptied, and leaves the native avatar at its expected frame",
        "3. The Loom secret key, panel and overlay render at their expected concealed, large-video and revealed frames, reject first responder and toggle via key, OK and overlay taps while the panel surface absorbs clicks",
        "4. Resizing PeerCallPresenter immediately repositions the Loom chrome, avatar, top buttons, actions, secret key and hosted videos",
    ]

    var windows: [CallTestWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    final class Calls {
        var settings = 0
        var invite = 0
        var actions: [PeerCallCommand] = []
        var camera: [Bool] = []
    }

    func makeArguments(calls: Calls) -> Arguments {
        let arguments = Arguments(openSettings: { calls.settings += 1 }, addMembers: { _ in calls.invite += 1 })
        arguments.performAction = { calls.actions.append($0) }
        arguments.setCamera = { calls.camera.append($0) }
        arguments.loomEnvironment = { [environment] in environment }
        return arguments
    }

    func makeScreen(
        _ external: ExternalPeerCallState, size: NSSize = NSMakeSize(720, 560),
        revealed: Bool = false, largeVideo: Bool = false, calls: Calls = Calls(), animated: Bool = false
    ) -> (PeerCallPresenter, CallTestWindow) {
        let view = PeerCallPresenter(frame: NSRect(origin: .zero, size: size))
        var state = peerCallState(makeState(external, peer: makeUser(firstName: "Alice"), accountPeer: makeUser(id: 2, firstName: "Me")), applying: external)
        let arguments = makeArguments(calls: calls)
        var video = PeerCallVideoViewState()
        if largeVideo {
            state.externalState.remoteVideoState = .active
            let incoming = CallVideoPictures(frames: .never())
            incoming.videoMetrics = .init(resolution: size, rotationAngle: 0, followsDeviceOrientation: false, sourceId: 0)
            video.incomingView = incoming
        }
        view.updateState(state, videoViewState: video, arguments: arguments)
        let window = hostCall(view.loomSurface?.view, size: size)
        windows.append(window)
        view.updateLayout(size: view.frame.size, animated: animated)
        if revealed { XCTAssertEqual(view.loomSurface?.controller.platformView?.handleTaking("windowKey", [.string("space")]), true) }
        return (view, window)
    }

    private var muted: ExternalPeerCallState {
        makeExternal(.active(startTime: startedSecondsAgo(65), reception: 1, emoji: "😀🐶🚗🍎"), videoState: .inactive(true), isMuted: true, remoteAudioState: .muted)
    }

    private func avatarFrame(in view: any LoomPageView) throws -> NSRect {
        try loomFrame("callAvatarGroup", in: view).insetBy(dx: 40, dy: 40)
    }

    func loomFrame(_ id: String, in view: any LoomPageView) throws -> NSRect {
        try XCTUnwrap(view.pageRect(id: id), id)
    }

    func conference(participantCount: Int) -> ExternalPeerCallState {
        var external = makeExternal(.ringing, conferenceReference: conferenceMessageId)
        external.participants = (0..<participantCount).map { makeUser(id: Int64(401 + $0), firstName: "Member \($0 + 1)") }
        return external
    }

    func removeParticipants(from view: PeerCallPresenter, calls: Calls, animated: Bool = false) {
        let external = conference(participantCount: 0)
        let state = makeState(external, peer: makeUser(firstName: "Alice"), accountPeer: makeUser(id: 2, firstName: "Me"))
        view.updateState(state, videoViewState: PeerCallVideoViewState(), arguments: makeArguments(calls: calls))
        view.updateLayout(size: view.frame.size, animated: animated)
    }

    func testLoomChromeMountsAndHandlesTopButtonsAndActions() throws {
        let calls = Calls()
        let (view, _) = makeScreen(muted, calls: calls)
        XCTAssertEqual(view.subviews.filter { $0 === view.loomSurface?.view }.count, 1, Self.behaviors[0])
        let chrome = try XCTUnwrap(view.loomSurface)
        let page = try XCTUnwrap(chrome.pageView)
        page.updateNow()

        let settings = try loomFrame("settings", in: page)
        XCTAssertEqual(settings.maxX, 720 - 5)
        XCTAssertEqual(settings.minY, 5)
        XCTAssertEqual(settings.size, CGSize(width: 30, height: 30))
        XCTAssertEqual(try loomFrame("invite", in: page).size, CGSize(width: 24, height: 24))
        XCTAssertNotNil(page.pageRect(id: "statusTooltip"))
        XCTAssertEqual(page.rowText("statusTooltipText"), L.call.toastWeakNetwork)
        let tooltipSize = callTextSize(L.call.toastWeakNetwork)
        XCTAssertEqual(try loomFrame("statusTooltipText", in: page).size, tooltipSize)
        XCTAssertNotNil(page.pageRect(id: "tooltip_0"))
        XCTAssertNotNil(page.pageRect(id: "tooltip_1"))

        for id in ["settings", "invite", "action_mute"] {
            XCTAssertNotEqual(page.row(id)?["disabled"] as? Bool, true, id)
            try page.click(id)
        }
        XCTAssertEqual(calls.settings, 1)
        XCTAssertEqual(calls.invite, 1)
        XCTAssertEqual(calls.actions, [.mute])

        let (ringing, _) = makeScreen(makeExternal(.ringing))
        let ringingView = try XCTUnwrap(ringing.loomSurface?.pageView)
        ringingView.updateNow()
        XCTAssertEqual(ringingView.row("settings")?["disabled"] as? Bool, true)
        XCTAssertEqual(ringingView.row("invite")?["disabled"] as? Bool, true)

        var noConference = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""))
        noConference.supportsConferenceCalls = false
        let (active, _) = makeScreen(noConference)
        let activeView = try XCTUnwrap(active.loomSurface?.pageView)
        activeView.updateNow()
        XCTAssertNil(activeView.pageRect(id: "invite"))
        XCTAssertNotNil(activeView.pageRect(id: "settings"))

        let (confView, _) = makeScreen(makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""), conferenceReference: conferenceMessageId))
        let confPage = try XCTUnwrap(confView.loomSurface?.pageView)
        confPage.updateNow()
        XCTAssertNil(confPage.pageRect(id: "invite"))
        XCTAssertNil(confPage.pageRect(id: "settings"))
    }

    func testParticipantsPillLayoutAndRemoval() throws {
        for count in [1, 2, 3, 5] {
            let external = conference(participantCount: count)
            let calls = Calls()
            let (loom, _) = makeScreen(external, calls: calls)
            let chrome = try XCTUnwrap(loom.loomSurface)
            let page = try XCTUnwrap(chrome.pageView)
            page.updateNow()

            let title = L.chat.groupCallMembers(count)
            let textWidth = callTextSize(title).width
            let expectedWidth = 3 + CGFloat(24 * min(count, 3)) + 5 + textWidth + 8
            let avatarTop = floorToScreenPixels(560.0 / 3.0) - 78
            let expectedY = avatarTop + 120 + 32 + 58 + 10
            let expectedPill = NSRect(x: round((720 - expectedWidth) / 2), y: expectedY, width: expectedWidth, height: 30)

            XCTAssertEqual(try loomFrame("participantsPill", in: page), expectedPill, Self.behaviors[1])
            XCTAssertEqual(page.rowText("participantsText"), title)
            XCTAssertNotNil(page.pageRect(id: "participantAvatar_\(external.participants[0].id.toInt64())"))
            XCTAssertNil(page.pageRect(id: "settings"))
            XCTAssertNil(page.pageRect(id: "invite"))
            XCTAssertEqual(try avatarFrame(in: page), NSRect(x: (720 - 120) / 2, y: avatarTop, width: 120, height: 120))
            XCTAssertTrue(loom.callTarget(at: CGPoint(x: expectedPill.midX, y: expectedPill.midY)) === loom)

            removeParticipants(from: loom, calls: calls)
            page.updateNow()
            XCTAssertNil(page.pageRect(id: "participantsPill"))
        }
    }

    func testSecretKeyFramesAndRevealDismissFlow() throws {
        for (revealed, largeVideo) in [(false, false), (false, true), (true, false)] {
            let calls = Calls()
            let (loom, _) = makeScreen(muted, revealed: revealed, largeVideo: largeVideo, calls: calls)
            let chrome = try XCTUnwrap(loom.loomSurface)
            let page = try XCTUnwrap(chrome.pageView)
            page.updateNow()
            #if canImport(AppKit)
            XCTAssertFalse(page.acceptsFirstResponder, Self.behaviors[2])
            XCTAssertTrue(page.acceptsFirstMouse(for: nil))
            #endif

            let key = try loomFrame("secretKey", in: page)
            if revealed {
                XCTAssertEqual(key, NSRect(x: 260, y: 225, width: 200, height: 50))
            } else if largeVideo {
                let invite = try loomFrame("invite", in: page)
                XCTAssertEqual(key, NSRect(x: invite.minX - 105, y: 10, width: 100, height: 25))
            } else {
                XCTAssertEqual(key, NSRect(x: 310, y: 10, width: 100, height: 25))
            }

            let keyCenter = CGPoint(x: key.midX, y: key.midY)
            XCTAssertTrue(loom.callTarget(at: keyCenter) === page)
            XCTAssertEqual(page.interactiveRegion(at: keyCenter)?.id, "secretKey")
            let outside = CGPoint(x: 12, y: 180)

            if revealed {
                let panel = try loomFrame("secretKeyPanel", in: page)
                XCTAssertEqual(panel.width, 300)
                XCTAssertEqual(panel.minX, 210)
                XCTAssertEqual(try loomFrame("secretKeyOverlay", in: page), loom.bounds)
                let info = L.peerCall.screenE2EInfo("Alice", "100%").replacingOccurrences(of: "**", with: "")
                XCTAssertEqual(page.rowText("secretKeyInfo"), info)
                XCTAssertTrue(loom.callTarget(at: outside) === page)
                XCTAssertEqual(page.interactiveRegion(at: outside)?.id, "secretKeyOverlay")
                let ok = try loomFrame("secretKeyOK", in: page)
                XCTAssertEqual(page.interactiveRegion(at: CGPoint(x: ok.midX, y: ok.midY))?.id, "secretKeyOK")
                let surface = try XCTUnwrap(page.interactiveRegion(at: CGPoint(x: panel.minX + 15, y: panel.minY + 15)))
                XCTAssertEqual(surface.id, "secretKeyPanelSurface")
                try page.click("secretKeyPanelSurface")
                XCTAssertTrue(chrome.keyShown)
            } else {
                XCTAssertNil(page.pageRect(id: "secretKeyOverlay"))
                XCTAssertNil(page.pageRect(id: "secretKeyPanel"))
                XCTAssertTrue(loom.callTarget(at: outside) === loom)
            }

            for id in revealed ? ["secretKey", "secretKeyOK", "secretKeyOverlay"] : ["secretKey"] {
                page.updateNow()
                let shown = chrome.keyShown
                if id == "secretKeyOverlay" { try page.click(at: outside) } else { try page.click(id) }
                XCTAssertEqual(chrome.keyShown, !shown, id)
                if revealed, shown { XCTAssertEqual(chrome.controller.platformView?.handleTaking("windowKey", [.string("return")]), true) }
            }
        }
    }

    func testLargeVideoKeepsTheEncryptionKeyClearOfTheInviteButton() throws {
        let calls = Calls()
        let (view, _) = makeScreen(muted, largeVideo: true, calls: calls)
        let chrome = try XCTUnwrap(view.loomSurface)
        let page = try XCTUnwrap(chrome.pageView)
        page.updateNow()

        let key = try loomFrame("secretKey", in: page)
        let invite = try loomFrame("invite", in: page)
        XCTAssertEqual(invite.minX - key.maxX, 5)
        let point = CGPoint(x: invite.midX, y: invite.midY)
        XCTAssertEqual(page.interactiveRegion(at: point)?.id, "invite")
        try page.click("invite")
        XCTAssertEqual(calls.invite, 1)
        XCTAssertFalse(chrome.keyShown)
    }

    func testMountedCompactCallKeepsAvatarAndSeparatesVideoTitleFromKey() throws {
        let size = NSSize(width: 360, height: 620)
        let (audio, audioWindow) = makeScreen(makeExternal(.ringing), size: size)
        XCTAssertTrue(audio.loomSurface?.view.window === audioWindow)
        let audioChrome = try XCTUnwrap(audio.loomSurface?.pageView)
        let avatarTop = floorToScreenPixels(size.height / 3) - 78
        audioChrome.updateNow()
        XCTAssertEqual(try avatarFrame(in: audioChrome), NSRect(x: 120, y: avatarTop, width: 120, height: 120))
        XCTAssertEqual(try loomFrame("callTitle", in: audioChrome).minY, avatarTop + 120 + 32)

        let (video, videoWindow) = makeScreen(muted, size: size, largeVideo: true)
        XCTAssertTrue(video.loomSurface?.view.window === videoWindow)
        let videoChrome = try XCTUnwrap(video.loomSurface?.pageView)
        videoChrome.updateNow()
        XCTAssertNil(videoChrome.pageRect(id: "callAvatarGroup"))
        XCTAssertGreaterThan(try loomFrame("callTitle", in: videoChrome).minY, try loomFrame("secretKey", in: videoChrome).maxY)
    }

    func testWindowResizeRelayoutsChromeAndAvatar() throws {
        let (view, _) = makeScreen(muted, size: NSMakeSize(720, 560))
        let chrome = try XCTUnwrap(view.loomSurface)
        let page = try XCTUnwrap(chrome.pageView)
        page.updateNow()

        XCTAssertEqual(chrome.frame, NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[3])
        XCTAssertEqual(try avatarFrame(in: page), NSRect(x: 300, y: floorToScreenPixels(560.0 / 3.0) - 78, width: 120, height: 120))
        XCTAssertEqual(try loomFrame("actions", in: page).minY, 560 - 110)

        view.frame = NSRect(x: 0, y: 0, width: 960, height: 680)
        page.updateNow()

        XCTAssertEqual(chrome.frame, NSRect(x: 0, y: 0, width: 960, height: 680), Self.behaviors[3])
        XCTAssertEqual(try avatarFrame(in: page), NSRect(x: 420, y: floorToScreenPixels(680.0 / 3.0) - 78, width: 120, height: 120))
        XCTAssertEqual(try loomFrame("actions", in: page).minY, 680 - 110)
        XCTAssertEqual(try loomFrame("settings", in: page).maxX, 960 - 5)
        XCTAssertEqual(try loomFrame("secretKey", in: page).minX, 430)

        let (conf, _) = makeScreen(conference(participantCount: 2), size: NSMakeSize(380, 600))
        let confChrome = try XCTUnwrap(conf.loomSurface)
        let confView = try XCTUnwrap(confChrome.pageView)
        confView.updateNow()
        XCTAssertEqual(confChrome.frame, NSRect(x: 0, y: 0, width: 380, height: 600))

        conf.frame = NSRect(x: 0, y: 0, width: 480, height: 720)
        conf.layout()
        confView.updateNow()
        XCTAssertEqual(confChrome.frame, NSRect(x: 0, y: 0, width: 480, height: 720))
        XCTAssertEqual(try avatarFrame(in: confView).minX, 180)
        XCTAssertEqual(try loomFrame("actions", in: confView).minY, 720 - 110)
    }

    func testSecretKeyTextFollowsReplacementAndRemoval() throws {
        let host = try XCTUnwrap(PeerCallSurface(environment: environment))
        host.frame = NSRect(x: 0, y: 0, width: 720, height: 560)
        let view = try XCTUnwrap(host.pageView)
        let arguments = makeArguments(calls: Calls())
        for key in ["😀🐶🚗🍎", "🍎🚗🐶😀", ""] {
            let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: key))
            let state = peerCallState(makeState(external), applying: external)
            host.update(state, arguments: arguments, duration: 0)
            view.updateNow()
            if key.isEmpty {
                XCTAssertNil(view.pageRect(id: "secretKeyArtwork"))
                XCTAssertNil(view.pageRect(id: "secretKey"))
            } else {
                let spaced = key.map(String.init).joined(separator: " ")
                XCTAssertEqual(view.rowText("secretKeyArtwork"), spaced)
                XCTAssertEqual(view.rowLabel("secretKey"), spaced)
            }
        }
    }
}
