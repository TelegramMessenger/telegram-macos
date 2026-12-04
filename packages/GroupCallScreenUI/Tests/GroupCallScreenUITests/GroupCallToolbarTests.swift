import XCTest
import AppKit
import LocalAnimations
import LoomUI
import SwiftSignalKit
import TGUIKit
import TelegramCallsCore
import TelegramMedia
@testable import GroupCallScreenUI

final class GroupCallSpeakAnimationTests: XCTestCase {
    private typealias Schedule = PresentationGroupCallState.ScheduleState

    private func endFrameStart(_ policy: LottiePlayPolicy) -> Int32? {
        if case let .toEnd(from) = policy {
            return from
        }
        return nil
    }

    private func snapshot(
        schedule: Schedule? = nil,
        canManageCall: Bool = false,
        hasMuteState: Bool = true,
        raisesHand: Bool = false,
        isStream: Bool = false,
        isFullScreen: Bool = false,
        isMuted: Bool = true
    ) -> GroupCallSpeakSnapshot {
        GroupCallSpeakSnapshot(schedule: schedule, canManageCall: canManageCall, hasMuteState: hasMuteState, raisesHand: raisesHand, isStream: isStream, isFullScreen: isFullScreen, isMuted: isMuted)
    }

    func testInitialFrameFollowsTheCallState() {
        XCTAssertEqual(GroupCallSpeakAnimation.initial(snapshot(isMuted: true)), GroupCallSpeakStep(kind: .lastFrame, animation: .voice_chat_mute))
        XCTAssertEqual(GroupCallSpeakAnimation.initial(snapshot(hasMuteState: false, isMuted: false)), GroupCallSpeakStep(kind: .lastFrame, animation: .voice_chat_unmute))
        XCTAssertEqual(GroupCallSpeakAnimation.initial(snapshot(raisesHand: true)), GroupCallSpeakStep(kind: .lastFrame, animation: .voice_chat_hand_off))
        XCTAssertEqual(GroupCallSpeakAnimation.initial(snapshot(isStream: true, isFullScreen: false)), GroupCallSpeakStep(kind: .lastFrame, animation: .group_call_minmax))
        XCTAssertEqual(GroupCallSpeakAnimation.initial(snapshot(isStream: true, isFullScreen: true)), GroupCallSpeakStep(kind: .lastFrame, animation: .group_call_maxmin))
    }

    func testInitialFrameOfAScheduledCall() {
        let reminderOff = Schedule(date: 1, subscribed: false)
        let reminderOn = Schedule(date: 1, subscribed: true)
        XCTAssertEqual(GroupCallSpeakAnimation.initial(snapshot(schedule: reminderOff, canManageCall: true)), GroupCallSpeakStep(kind: .firstFrame, animation: .voice_chat_start_chat_to_mute))
        XCTAssertEqual(GroupCallSpeakAnimation.initial(snapshot(schedule: reminderOff)), GroupCallSpeakStep(kind: .lastFrame, animation: .voice_chat_set_reminder))
        XCTAssertEqual(GroupCallSpeakAnimation.initial(snapshot(schedule: reminderOn)), GroupCallSpeakStep(kind: .lastFrame, animation: .voice_chat_cancel_reminder))
        XCTAssertEqual(GroupCallSpeakAnimation.initial(snapshot(schedule: reminderOff, isStream: true)), GroupCallSpeakStep(kind: .lastFrame, animation: .voice_chat_set_reminder))
    }

    func testMuteAndUnmutePlayTheirAnimation() {
        let muted = snapshot(isMuted: true)
        let unmuted = snapshot(isMuted: false)
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: muted, to: unmuted), GroupCallSpeakStep(kind: .play, animation: .voice_chat_unmute))
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: unmuted, to: muted), GroupCallSpeakStep(kind: .play, animation: .voice_chat_mute))
        XCTAssertNil(GroupCallSpeakAnimation.transition(from: muted, to: muted))
        XCTAssertEqual(
            GroupCallSpeakAnimation.transition(from: snapshot(hasMuteState: true, isMuted: false), to: snapshot(hasMuteState: false, isMuted: false)),
            GroupCallSpeakStep(kind: .play, animation: .voice_chat_unmute)
        )
    }

    func testRaisingAndLoweringTheHand() {
        let muted = snapshot(raisesHand: false)
        let restricted = snapshot(raisesHand: true)
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: muted, to: restricted), GroupCallSpeakStep(kind: .play, animation: .voice_chat_hand_on_muted))
        XCTAssertEqual(
            GroupCallSpeakAnimation.transition(from: snapshot(hasMuteState: false, isMuted: false), to: snapshot(hasMuteState: false, raisesHand: true, isMuted: false)),
            GroupCallSpeakStep(kind: .play, animation: .voice_chat_hand_on_unmuted)
        )
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: restricted, to: muted), GroupCallSpeakStep(kind: .play, animation: .voice_chat_hand_off))
    }

    func testScheduledCallTransitions() {
        let reminderOff = Schedule(date: 1, subscribed: false)
        let reminderOn = Schedule(date: 1, subscribed: true)
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: snapshot(schedule: reminderOff), to: snapshot(schedule: reminderOn)), GroupCallSpeakStep(kind: .play, animation: .voice_chat_cancel_reminder))
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: snapshot(schedule: reminderOn), to: snapshot(schedule: reminderOff)), GroupCallSpeakStep(kind: .play, animation: .voice_chat_set_reminder))
        XCTAssertNil(GroupCallSpeakAnimation.transition(from: snapshot(schedule: reminderOff), to: snapshot(schedule: Schedule(date: 2, subscribed: false))))

        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: snapshot(schedule: reminderOff, canManageCall: true), to: snapshot(canManageCall: true)), GroupCallSpeakStep(kind: .play, animation: .voice_chat_start_chat_to_mute))
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: snapshot(schedule: reminderOn), to: snapshot()), GroupCallSpeakStep(kind: .play, animation: .voice_chat_cancel_reminder_to_mute))
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: snapshot(schedule: reminderOn), to: snapshot(raisesHand: true)), GroupCallSpeakStep(kind: .play, animation: .voice_chat_cancel_reminder_to_raise_hand))
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: snapshot(schedule: reminderOff), to: snapshot()), GroupCallSpeakStep(kind: .play, animation: .voice_chat_set_reminder_to_mute))
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: snapshot(schedule: reminderOff), to: snapshot(raisesHand: true)), GroupCallSpeakStep(kind: .play, animation: .voice_chat_set_reminder_to_raise_hand))
    }

    func testStreamTogglesFullScreenArtwork() {
        let window = snapshot(isStream: true, isFullScreen: false)
        let full = snapshot(isStream: true, isFullScreen: true)
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: window, to: full), GroupCallSpeakStep(kind: .play, animation: .group_call_maxmin))
        XCTAssertEqual(GroupCallSpeakAnimation.transition(from: full, to: window), GroupCallSpeakStep(kind: .play, animation: .group_call_minmax))
    }

    func testSnapshotReadsTheMuteStateOfTheCall() {
        let state = snapshot(hasMuteState: true, raisesHand: true, isStream: true, isFullScreen: true, isMuted: false)
        XCTAssertTrue(state.raisesHand)
        XCTAssertTrue(state.isStream)
        XCTAssertTrue(state.isFullScreen)
        XCTAssertFalse(state.isMuted)
    }

    func testChangePlaybackStartsFromTheFirstFrameAndFadesOutAWave() {
        let plain = GroupCallSpeakAnimation.changePlayback(.voice_chat_mute, current: nil, currentFrame: 30)
        XCTAssertEqual(endFrameStart(plain.policy), 1)
        XCTAssertFalse(plain.crossfades)

        let afterWave = GroupCallSpeakAnimation.changePlayback(.voice_chat_mute, current: .voice_chat_raise_hand_3, currentFrame: 30)
        XCTAssertEqual(endFrameStart(afterWave.policy), 1)
        XCTAssertTrue(afterWave.crossfades)

        let sameAnimation = GroupCallSpeakAnimation.changePlayback(.voice_chat_raise_hand_2, current: .voice_chat_raise_hand_2, currentFrame: 30)
        XCTAssertEqual(endFrameStart(sameAnimation.policy), 30)
        let unknownFrame = GroupCallSpeakAnimation.changePlayback(.voice_chat_raise_hand_2, current: .voice_chat_raise_hand_2, currentFrame: nil)
        XCTAssertEqual(endFrameStart(unknownFrame.policy), 1)
    }

    func testRaiseHandKeepsTheWaveThatIsPlaying() {
        let pick = GroupCallSpeakAnimation.raiseHand(current: .voice_chat_raise_hand_6, currentFrame: 12, nextIndex: { 0 }, nextPercent: { 50 })
        XCTAssertEqual(pick.animation, .voice_chat_raise_hand_6)
        XCTAssertEqual(pick.startFrame, 12)
        let restarted = GroupCallSpeakAnimation.raiseHand(current: .voice_chat_raise_hand_6, currentFrame: nil, nextIndex: { 0 }, nextPercent: { 50 })
        XCTAssertEqual(restarted.startFrame, 1)
    }

    func testRaiseHandRarelyPicksTheFifthAndSixthWave() {
        var indexes = [4, 5, 5, 2]
        var percents = [10, 20, 30]
        let common = GroupCallSpeakAnimation.raiseHand(current: nil, currentFrame: nil, nextIndex: { indexes.removeFirst() }, nextPercent: { percents.removeFirst() })
        XCTAssertEqual(common.animation, .voice_chat_raise_hand_3)
        XCTAssertEqual(common.startFrame, 1)
        XCTAssertTrue(indexes.isEmpty)
        XCTAssertTrue(percents.isEmpty)

        var rareIndexes = [5]
        let rare = GroupCallSpeakAnimation.raiseHand(current: nil, currentFrame: nil, nextIndex: { rareIndexes.removeFirst() }, nextPercent: { 1 })
        XCTAssertEqual(rare.animation, .voice_chat_raise_hand_6)

        for index in [0, 1, 2, 3, 6] {
            let pick = GroupCallSpeakAnimation.raiseHand(current: nil, currentFrame: nil, nextIndex: { index }, nextPercent: { 99 })
            XCTAssertEqual(pick.animation, GroupCallSpeakAnimation.raiseHands[index])
        }
    }

    func testActionIconsFollowTheirSource() {
        XCTAssertEqual(GroupCallActionIcon.video.animation(hasVideo: false, hasScreencast: true), .cameraoff)
        XCTAssertEqual(GroupCallActionIcon.video.animation(hasVideo: true, hasScreencast: false), .cameraon)
        XCTAssertEqual(GroupCallActionIcon.screen.animation(hasVideo: true, hasScreencast: false), .screenoff)
        XCTAssertEqual(GroupCallActionIcon.screen.animation(hasVideo: false, hasScreencast: true), .screenon)
        XCTAssertEqual(GroupCallActionIcon(rawValue: "video"), .video)
        XCTAssertEqual(GroupCallActionIcon(rawValue: "screen"), .screen)
        XCTAssertNil(GroupCallActionIcon(rawValue: "cameraon"))
    }

    func testActionIconsJumpToTheEndFrameFirstAndAnimateLaterChanges() {
        XCTAssertEqual(endFrameStart(GroupCallActionIcon.playback(current: nil, animated: false)), .max)
        XCTAssertEqual(endFrameStart(GroupCallActionIcon.playback(current: nil, animated: true)), .max)
        XCTAssertEqual(endFrameStart(GroupCallActionIcon.playback(current: .cameraoff, animated: true)), 1)
        XCTAssertEqual(endFrameStart(GroupCallActionIcon.playback(current: .cameraoff, animated: false)), .max)
    }
}

final class GroupCallToolbarLayerTests: XCTestCase {
    private func frames(_ count: Int) -> [CGImage] {
        (0 ..< count).compactMap { index in
            let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.setFillColor(CGColor(red: CGFloat(index) / CGFloat(count), green: 0, blue: 0, alpha: 1))
            context?.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            return context?.makeImage()
        }
    }

    func testTitleSpeakingLoopsItsFramesForever() throws {
        let layer = GroupCallTitleSpeakingLayer(images: frames(6))
        let animation = try XCTUnwrap(layer.layer.animation(forKey: GroupCallTitleSpeakingLayer.animationKey) as? CAKeyframeAnimation)
        XCTAssertEqual(animation.keyPath, "contents")
        XCTAssertEqual(animation.duration, 0.7, accuracy: 0.0001)
        XCTAssertEqual(animation.repeatCount, .infinity)
        XCTAssertFalse(animation.isRemovedOnCompletion)
        XCTAssertEqual(animation.values?.count, 6)
        XCTAssertNotNil(layer.layer.contents)
        XCTAssertEqual(layer.layer.contentsGravity, .resizeAspect)
        XCTAssertFalse(layer.playsMedia)
    }

    func testTitleSpeakingRestoresItsAnimationWhenHostedAgain() throws {
        let layer = GroupCallTitleSpeakingLayer(images: frames(6))
        layer.layer.removeAllAnimations()
        XCTAssertNil(layer.layer.animation(forKey: GroupCallTitleSpeakingLayer.animationKey))
        layer.restoreAnimation()
        XCTAssertNotNil(layer.layer.animation(forKey: GroupCallTitleSpeakingLayer.animationKey))
    }

    func testToolbarLayersAreNotPlaybackManagedByTheRenderer() {
        XCTAssertFalse(GroupCallSpeakIconLayer().playsMedia)
        XCTAssertFalse(GroupCallActionIconLayer(icon: .video).playsMedia)
    }

    func testHostedNamesStayStable() {
        XCTAssertEqual(GroupCallToolbarLayerName.speak, "gcSpeakIcon")
        XCTAssertEqual(GroupCallToolbarLayerName.titleSpeaking, "gcTitleSpeaking")
        XCTAssertEqual(GroupCallToolbarLayerName.actionPrefix, "gcCallAction:")
    }

    func testSurfaceHostsTheAnimationInsideItsInset() throws {
        let surface = GroupCallLottieSurface(inset: 10)
        surface.update(size: CGSize(width: 80, height: 80), scale: 2)
        let animation = LottieAnimation(compressed: Data(count: 16), key: .init(key: .bundle("voice_chat_mute"), size: GroupCallSpeakIconLayer.renderSize, backingScale: 2), cachePurpose: .none, playPolicy: .toEnd(from: .max), maximumFps: 60, colors: [.init(keyPath: "", color: NSColor(0xffffff))], runOnQueue: .mainQueue())
        surface.set(animation)
        let frame = try XCTUnwrap(surface.layer.sublayers?.first)
        XCTAssertEqual(frame.frame, CGRect(x: 10, y: 10, width: 60, height: 60))
        surface.set(animation)
        XCTAssertEqual(surface.layer.sublayers?.count, 1)
    }
}
