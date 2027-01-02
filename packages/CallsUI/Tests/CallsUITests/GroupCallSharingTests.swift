import TelegramCallsCore
import PlatformServices
import XCTest
@testable import CallsUI

final class GroupCallSharingTests: XCTestCase {
    private final class Input: PlatformCaptureInput {
        let uniqueID: String
        let localizedName = ""
        var isConnected = true
        var isSuspended = false
        var capturesVideo = true
        var capturesMuxedMedia = false

        init(_ id: String, _ change: (Input) -> Void = { _ in }) {
            uniqueID = id
            change(self)
        }

        static func phone(_ id: String) -> Input { Input(id) { ($0.capturesVideo, $0.capturesMuxedMedia) = (false, true) } }
    }

    private func camera(saved: String?, chosen: String?, among inputs: [Input]) -> String? {
        GroupCallCamera.withoutPicker(saved: saved, chosen: chosen, among: inputs)?.uniqueID
    }

    func testTheCameraOfTheLastPickIsTakenBeforeTheOneOfTheSettings() {
        let inputs: [Input] = [Input("built-in"), Input("chosen"), Input("saved")]
        XCTAssertEqual(camera(saved: "saved", chosen: "chosen", among: inputs), "saved")
        XCTAssertEqual(camera(saved: "unplugged", chosen: "chosen", among: inputs), "chosen")
        XCTAssertEqual(camera(saved: nil, chosen: "chosen", among: inputs), "chosen")
    }

    func testACameraThatGivesNoPictureIsPassedOver() {
        for breaks in [{ $0.isConnected = false }, { $0.isSuspended = true }, { $0.capturesVideo = false }] as [(Input) -> Void] {
            let inputs: [Input] = [Input("saved", breaks), Input("chosen", breaks), Input("other")]
            XCTAssertEqual(camera(saved: "saved", chosen: "chosen", among: inputs), "other")
            XCTAssertEqual(camera(saved: "saved", chosen: "other", among: inputs), "other")
            XCTAssertNil(camera(saved: "saved", chosen: "chosen", among: Array(inputs.prefix(2))))
        }
    }

    func testAPhoneWhoseScreenWasSharedBeforeIsNotTheCamera() {
        XCTAssertEqual(camera(saved: "phone", chosen: "built-in", among: [.phone("phone"), Input("built-in")]), "built-in")
        XCTAssertNil(camera(saved: "phone", chosen: nil, among: [.phone("phone")]))
    }

    func testWithoutASavedCameraTheFirstOneIsTaken() {
        XCTAssertEqual(camera(saved: nil, chosen: nil, among: [Input("first"), Input("second")]), "first")
        XCTAssertNil(camera(saved: "saved", chosen: "chosen", among: []))
    }

    func testThePictureNeverWaitsForTheMicrophone() {
        XCTAssertEqual(GroupCallSharingStep.steps(wantsToSpeak: true, isMuted: true), [.share, .unmute])
    }

    func testTheMicrophoneIsOffBeforeThePictureStarts() {
        XCTAssertEqual(GroupCallSharingStep.steps(wantsToSpeak: false, isMuted: false), [.mute, .share])
    }

    func testAMicrophoneThatIsAsWishedStaysAsItIs() {
        XCTAssertEqual(GroupCallSharingStep.steps(wantsToSpeak: true, isMuted: false), [.share])
        XCTAssertEqual(GroupCallSharingStep.steps(wantsToSpeak: false, isMuted: true), [.share])
    }

    func testOnlySpeakingNeedsTheMicrophone() {
        XCTAssertTrue(PresentationGroupCallMuteAction.muted(isPushToTalkActive: false).isEffectivelyMuted)
        XCTAssertFalse(PresentationGroupCallMuteAction.muted(isPushToTalkActive: true).isEffectivelyMuted)
        XCTAssertFalse(PresentationGroupCallMuteAction.unmuted.isEffectivelyMuted)
    }

    func testAllowingTheMicrophoneUnmutesAtOnce() {
        XCTAssertTrue(PresentationGroupCallMuteAction.unmuted.startsSpeaking(whenAnswered: true))
        XCTAssertFalse(PresentationGroupCallMuteAction.unmuted.startsSpeaking(whenAnswered: false))
    }

    func testAKeyThatWasHeldBeforeTheQuestionDoesNotSpeakAfterIt() {
        for isGranted in [false, true] { XCTAssertFalse(PresentationGroupCallMuteAction.muted(isPushToTalkActive: true).startsSpeaking(whenAnswered: isGranted)) }
    }
}
