import AppKit
import Colors
import InputDataUI
import LoomCore
import LoomUI
import XCTest
@testable import CallVideoLayer
@testable import PrivateCallScreen

extension PeerCallChromeLazyTests {
    func testActionsSpringFromTheCenterAndShrinkOnRemoval() throws {
        let frame = NSRect(x: 0, y: 0, width: 720, height: 560)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let host = try XCTUnwrap(PeerCallSurface(environment: environment))
        host.frame = frame
        window.contentView = host.view
        host.setAnimationsActive(true)
        let loomView = try XCTUnwrap(host.loomView)
        let arguments = makeArguments(calls: Calls())
        let ringing = makeExternal(.ringing)
        func state(_ external: ExternalPeerCallState) -> PeerCallState {
            return peerCallState(makeState(external, peer: makeUser(firstName: "Alice")), applying: external)
        }
        host.update(state(ringing), arguments: arguments, duration: 0)
        loomView.updateNow()
        let accept = try XCTUnwrap(loomView.element(withId: "action_accept")?.renderObject as? CALayer)
        let mute = try XCTUnwrap(loomView.element(withId: "action_mute")?.renderObject as? CALayer)
        let muteStart = mute.position
        XCTAssertNil(accept.animation(forKey: "appear"))

        let active = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""), videoState: .inactive(true))
        host.update(state(active), arguments: arguments, duration: 0.2)
        loomView.updateNow()
        XCTAssertNil(loomView.element(withId: "action_accept"))
        XCTAssertEqual((accept.animation(forKey: "retireScale") as? CABasicAnimation)?.toValue as? Double, 0.01)
        XCTAssertEqual(loomView.element(withId: "action_mute")?.renderObject as? CALayer, mute)
        XCTAssertNotEqual(mute.position.x, muteStart.x)
        XCTAssertTrue((mute.animationKeys() ?? []).contains { (mute.animation(forKey: $0) as? CASpringAnimation)?.keyPath == "position" })

        let video = try XCTUnwrap(loomView.element(withId: "action_video")?.renderObject as? CALayer)
        XCTAssertEqual((video.animation(forKey: "appear") as? CASpringAnimation)?.fromValue as? Double, 0.01)
        let move = try XCTUnwrap(video.animation(forKey: "appearOffset") as? CASpringAnimation)
        XCTAssertEqual(move.keyPath, "position")
        XCTAssertTrue(move.isAdditive)
        let videoSlot = try loomFrame("action_video", in: loomView).minX
        XCTAssertEqual((move.fromValue as? NSValue)?.pointValue, CGPoint(x: 335 - videoSlot, y: 0))

        XCTAssertNil(loomView.element(withId: "actionMask_mute"))
        var muted = active
        muted.isMuted = true
        host.update(state(muted), arguments: arguments, duration: 0.2)
        loomView.updateNow()
        XCTAssertEqual(try loomFrame("image_mute", in: loomView).size, CGSize(width: 50, height: 50))
        XCTAssertNotNil(loomView.element(withId: "actionMask_mute"))
    }

    func testPointerRoutingForInactiveLoadingAndFadedControls() throws {
        let frame = NSRect(x: 0, y: 0, width: 720, height: 560)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let container = PeerCallPresenter(frame: frame)
        let host = try XCTUnwrap(PeerCallSurface(environment: environment))
        container.mountSurface(host)
        window.contentView = host.view
        let loomView = try XCTUnwrap(host.loomView)
        let calls = Calls()
        let arguments = makeArguments(calls: calls)
        let active = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: "😀🐶🚗🍎"), videoState: .inactive(true))

        func update(_ external: ExternalPeerCallState, faded: Bool = false, render: Bool = true) {
            let state = peerCallState(makeState(external), applying: external)
            host.update(state, arguments: arguments, faded: faded)
            if render { loomView.updateNow() }
        }

        func event(_ type: NSEvent.EventType, on id: String) throws -> NSEvent {
            let element = try XCTUnwrap(loomView.element(withId: id), id)
            let bounds = loomView.rect(of: element)
            let point = loomView.convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }

        func receiver(_ down: NSEvent) -> AnyObject? {
            let location = container.loomSurface?.view.convert(down.locationInWindow, from: nil) ?? down.locationInWindow
            return container.callTarget(at: location)
        }

        update(makeExternal(.ringing, videoState: .inactive(true)))
        for id in ["settings", "invite"] {
            let element = try XCTUnwrap(loomView.element(withId: id), id)
            XCTAssertEqual(element.style.opacity, 1, id)
            XCTAssertTrue(receiver(try event(.leftMouseDown, on: id)) === container, id)
        }

        update(makeExternal(.connecting, videoState: .inactive(true)))
        XCTAssertEqual(loomView.element(withId: "action_video")?.style.opacity, 1)
        XCTAssertTrue(receiver(try event(.leftMouseDown, on: "action_video")) === container)

        update(active)
        for id in ["action_video", "settings", "invite", "secretKey"] {
            let down = try event(.leftMouseDown, on: id)
            let up = try event(.leftMouseUp, on: id)
            let target = try XCTUnwrap(receiver(down), id)
            XCTAssertTrue(target === loomView, id)
            target.mouseDown(with: down)
            target.mouseUp(with: up)
        }
        XCTAssertEqual(calls.camera, [true])
        XCTAssertEqual(calls.settings, 1)
        XCTAssertEqual(calls.invite, 1)
        XCTAssertTrue(host.keyShown)

        loomView.handleTaking("windowKey", [.string("escape")])
        for id in ["action_video", "settings", "invite", "secretKey"] {
            update(active)
            let down = try event(.leftMouseDown, on: id)
            let up = try event(.leftMouseUp, on: id)
            loomView.mouseDown(with: down)
            update(active, faded: true, render: false)
            loomView.mouseUp(with: up)
            loomView.updateNow()
            XCTAssertTrue(receiver(try event(.leftMouseDown, on: id)) === container, id)
        }
        XCTAssertEqual(calls.camera, [true])
        XCTAssertEqual(calls.settings, 1)
        XCTAssertEqual(calls.invite, 1)
        XCTAssertFalse(host.keyShown)
    }

    func testLoomParticipantPillFadesWithoutScaling() throws {
        for insertion in [false, true] {
            let calls = Calls()
            let (view, _) = makeScreen(conference(participantCount: 3), calls: calls, animated: insertion)
            let chrome = try XCTUnwrap(view.loomSurface)
            let loomView = try XCTUnwrap(chrome.loomView)
            loomView.updateNow()
            let pill = try XCTUnwrap(loomView.element(withId: "participantsPill"))
            let layer = try XCTUnwrap(pill.renderObject as? CALayer)
            XCTAssertNil(layer.animation(forKey: "appear"))
            XCTAssertNil(layer.animation(forKey: "appearOpacity"))
            removeParticipants(from: view, calls: calls, animated: true)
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
}
