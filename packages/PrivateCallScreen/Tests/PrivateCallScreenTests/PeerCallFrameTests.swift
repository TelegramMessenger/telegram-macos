import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import CallVideoLayer
@testable import PrivateCallScreen

final class PeerCallFrameTests: PeerCallTestCase {
    let size = (width: 64, height: 32)
    private var window: CallTestWindow?

    var planes: (y: [UInt8], u: [UInt8], v: [UInt8]) {
        let y = (0 ..< size.height).flatMap { row in
            (0 ..< size.width).map { column -> UInt8 in (row < 16 ? 40 : 160) + (column < 32 ? 0 : 60) }
        }
        let chroma = [UInt8](repeating: 128, count: 32 * 16)
        return (y, chroma, chroma)
    }

    func frame(turns: Int = 0) -> CallVideoPictures.Frame {
        let planes = planes
        return .init(pixels: .planes(.init(width: size.width, height: size.height, y: Data(planes.y), strideY: size.width, u: Data(planes.u), strideU: 32, v: Data(planes.v), strideV: 32)), turns: turns)
    }

    func wait(_ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        return true
    }

    func surface(_ size: CGSize) throws -> (PeerCallSurface, LoomView) {
        let surface = try XCTUnwrap(PeerCallSurface(environment: environment))
        window = hostCall(surface.view, size: size)
        surface.frame = CGRect(origin: .zero, size: size)
        return (surface, try XCTUnwrap(surface.loomView))
    }

    let arguments = Arguments(openSettings: {}, addMembers: { _ in })

    func testAStreamMakesPicturesOnlyWhileItIsWatchedAndShowsTheNewestAfterAPause() {
        let pipe = ValuePipe<CallVideoPictures.Frame>()
        let video = CallVideoPictures(frames: pipe.signal())
        var widths: [Int] = []
        pipe.putNext(frame())
        XCTAssertTrue(wait { video.videoMetrics != nil })
        XCTAssertEqual(video.videoMetrics?.resolution, CGSize(width: 64, height: 32))
        let stop = video.watch(size: CGSize(width: 16, height: 8)) { widths.append($0.width) }
        XCTAssertTrue(wait { widths == [16] })
        video.isPaused = true
        pipe.putNext(frame())
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertEqual(widths, [16])
        video.isPaused = false
        XCTAssertTrue(wait { widths == [16, 16] })
        var large: [Int] = []
        let stopLarge = video.watch(size: CGSize(width: 640, height: 640)) { large.append($0.width) }
        XCTAssertEqual(large, [16])
        XCTAssertTrue(wait { large == [16, 64] })
        stop()
        stopLarge()
        XCTAssertFalse(video.isWatched)
    }

    func testTheCameraPreviewFollowsTheCallStateAndStopsItsStream() throws {
        let pipe = ValuePipe<CallVideoPictures.Frame>()
        let camera = CallVideoPictures(frames: pipe.signal())
        pipe.putNext(frame())
        XCTAssertTrue(wait { camera.videoMetrics != nil })
        let (surface, view) = try surface(CGSize(width: 380, height: 600))
        var call = makeExternal(.active(startTime: startedSecondsAgo(10), reception: 4, emoji: ""), videoState: .active(true))
        func render() {
            surface.update(peerCallState(PeerCallState(), applying: call), arguments: arguments, videos: [.init(view: camera, isIncoming: false)])
            view.updateNow()
        }
        render()
        XCTAssertNotNil(view.element(withId: "video_v1"))
        #if canImport(AppKit)
        XCTAssertTrue(camera.isWatched)
        #endif
        XCTAssertEqual(view.element(withId: "videoHandle")?.style.accessibilityLabel, L.voiceOver.commonExpand)
        XCTAssertEqual(surface.controller.platformView?.dragThreshold, 0)
        call.isOutgoingVideoPaused = true
        render()
        XCTAssertNil(view.element(withId: "video_v1"))
        XCTAssertNil(view.element(withId: "videoHandle"))
        XCTAssertTrue(wait { !camera.isWatched })
    }

    func testReplacementAndTerminationReleaseCaptionStreams() throws {
        var releases = 0
        let stream = Signal<[PeerCallCaption], NoError> { subscriber in
            subscriber.putNext([PeerCallCaption(id: 7, speaker: 0, name: "", text: "Ready")])
            return ActionDisposable { releases += 1 }
        }
        weak var released: PeerCallPresenter?
        try autoreleasepool {
            let host = PeerCallPresenter(frame: CGRect(x: 0, y: 0, width: 720, height: 560))
            released = host
            let args = Arguments(openSettings: {}, addMembers: { _ in })
            args.loomEnvironment = { [environment] in environment }
            func render(_ phase: ExternalPeerCallState.State) {
                let call = makeExternal(phase)
                host.updateState(peerCallState(PeerCallState(), applying: call), videoViewState: .init(), arguments: args)
                host.layout()
                host.loomSurface?.loomView?.updateNow()
            }
            host.subscribeCaptions(stream)
            render(.active(startTime: startedSecondsAgo(5), reception: 3, emoji: ""))
            let view = try XCTUnwrap(host.loomSurface?.loomView)
            XCTAssertEqual(view.element(withId: "callCaptionText_7")?.style.text, "Ready")
            host.subscribeCaptions(stream)
            XCTAssertEqual(releases, 1)
            host.frame.size = CGSize(width: 380, height: 600)
            render(.terminated(.error(.disconnected)))
            XCTAssertEqual(releases, 2)
            XCTAssertNil(view.element(withId: "callCaptions"))
            XCTAssertNotNil(view.element(withId: "action_redial"))
            render(.ringing)
            XCTAssertNotNil(view.element(withId: "action_accept"))
            XCTAssertNil(view.element(withId: "action_redial"))
            host.subscribeCaptions(stream)
        }
        XCTAssertNil(released)
        XCTAssertEqual(releases, 3)
    }
}
