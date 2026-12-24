import AppKit
import CallEngine
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import CallVideoLayer
@testable import PrivateCallScreen

final class PeerCallFrameTests: PeerCallTestCase {
    private let size = (width: 64, height: 32)
    private let window: NSWindow = {
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }()

    private var planes: (y: [UInt8], u: [UInt8], v: [UInt8]) {
        let y = (0 ..< size.height).flatMap { row in
            (0 ..< size.width).map { column -> UInt8 in (row < 16 ? 40 : 160) + (column < 32 ? 0 : 60) }
        }
        let chroma = [UInt8](repeating: 128, count: 32 * 16)
        return (y, chroma, chroma)
    }

    private func frame(turns: Int = 0) -> CallVideoPictures.Frame {
        let planes = planes
        return .init(pixels: .planes(.init(width: size.width, height: size.height, y: Data(planes.y), strideY: size.width, u: Data(planes.u), strideU: 32, v: Data(planes.v), strideV: 32)), turns: turns)
    }

    private func wait(_ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        return true
    }

    private func quadrants(_ image: PlatformImage) -> [Int] {
        guard let bytes = image.pixels.map({ [UInt8]($0.premultipliedRGBA) }) else { return [] }
        return [(1, 1), (3, 1), (1, 3), (3, 3)].map { x, y in Int(bytes[(image.height * y / 4 * image.width + image.width * x / 4) * 4]) }
    }

    private func drawn(_ view: LoomView) -> [Int] {
        view.renderedImage(of: view.bounds, scale: 1).map { quadrants(PlatformImage($0)) } ?? []
    }

    private func surface(_ size: CGSize) throws -> (PeerCallSurface, LoomView) {
        let surface = try XCTUnwrap(PeerCallSurface(environment: environment))
        window.setContentSize(size)
        window.contentView = surface.view
        surface.frame = CGRect(origin: .zero, size: size)
        return (surface, try XCTUnwrap(surface.loomView))
    }

    private let arguments = Arguments(openSettings: {}, addMembers: { _ in })

    func testTheDocumentTurnsAndMirrorsFramesLikeTheFrameRenderer() throws {
        let planes = planes
        let layout = CallVideoFrame.PixelLayout.biPlanar(y: .init(width: size.width, height: size.height), uv: .init(width: 32, height: 16))
        for turns in 0 ..< 4 {
            for mirror in [[], .horizontal, .vertical, [.horizontal, .vertical]] as [CallVideoFrame.MirrorDirection] {
                let expected = try XCTUnwrap(CallVideoFrame(pixelLayout: layout, rotationAngle: .pi / 2 * Float(turns), mirrorDirection: mirror))
                let reference = try XCTUnwrap(expected.render(.init(y: planes.y, strideY: size.width, u: planes.u, strideU: 32, v: planes.v, strideV: 32)))
                let pipe = ValuePipe<CallVideoPictures.Frame>()
                let video = CallVideoPictures(frames: pipe.signal())
                pipe.putNext(frame(turns: turns))
                XCTAssertTrue(wait { video.videoMetrics != nil })
                video.videoMetrics = expected.metrics
                let (surface, view) = try surface(turns.isMultiple(of: 2) ? CGSize(width: 640, height: 320) : CGSize(width: 320, height: 640))
                var state = peerCallState(PeerCallState(), applying: makeExternal(.active(startTime: startedSecondsAgo(10), reception: 4, emoji: ""), remoteVideoState: .active))
                state.mouseInside = false
                surface.update(state, arguments: arguments, videos: [.init(view: video, isIncoming: true)])
                view.updateNow()
                let shown = quadrants(reference)
                XCTAssertEqual(Set(shown).count, 4)
                XCTAssertEqual(view.bounds.size, turns.isMultiple(of: 2) ? CGSize(width: 640, height: 320) : CGSize(width: 320, height: 640))
                XCTAssertTrue(wait { drawn(view).elementsEqual(shown) { abs($0 - $1) <= 3 } }, "turns \(turns) mirror \(mirror.rawValue): \(drawn(view)) is not \(shown)")
                pipe.putNext(.init(pixels: frame().pixels, turns: turns, isMirroredHorizontally: mirror.contains(.horizontal), isMirroredVertically: mirror.contains(.vertical)))
                let (_, slot) = PictureCallVideo.make(video)
                let group = MetalVideoMakeView(slot)
                group.frame = view.bounds
                group.updateNow()
                XCTAssertTrue(wait { drawn(group).elementsEqual(shown) { abs($0 - $1) <= 3 } }, "group call: turns \(turns) mirror \(mirror.rawValue): \(drawn(group)) is not \(shown)")
            }
        }
    }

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
        XCTAssertTrue(camera.isWatched)
        XCTAssertEqual(view.element(withId: "videoHandle")?.style.accessibilityLabel, L.voiceOver.commonExpand)
        call.isOutgoingVideoPaused = true
        render()
        XCTAssertNil(view.element(withId: "video_v1"))
        XCTAssertNil(view.element(withId: "videoHandle"))
        XCTAssertTrue(wait { !camera.isWatched })
    }

    func testThePictureSpringsWithItsTileWhenTheVideosSwap() throws {
        let videos = try [true, false].map { incoming in
            let video = CallVideoPictures(frames: .never())
            video.videoMetrics = try XCTUnwrap(CallVideoFrame(pixelLayout: .bgra(.init(width: 1280, height: 720)))).metrics
            return PeerCallVideoFrames.Video(view: video, isIncoming: incoming)
        }
        let (surface, view) = try surface(CGSize(width: 720, height: 560))
        let call = makeExternal(.active(startTime: startedSecondsAgo(10), reception: 4, emoji: ""), videoState: .active(true), remoteVideoState: .active)
        surface.update(peerCallState(PeerCallState(), applying: call), arguments: arguments, videos: videos)
        view.updateNow()
        let slot = try XCTUnwrap(view.element(withId: "video_v2"))
        let picture = try XCTUnwrap(slot.children.last?.renderObject as? CALayer)
        XCTAssertEqual(picture.bounds.size, CGSize(width: 190, height: 106))
        view.runtime.set("videosSwapped", .bool(true))
        view.runtime.set("videoMove", .double(0.2))
        view.updateNow()
        XCTAssertEqual(picture.bounds.size, CGSize(width: 720, height: 560))
        XCTAssertTrue((picture.animationKeys() ?? []).contains { (picture.animation(forKey: $0) as? CASpringAnimation)?.keyPath?.hasPrefix("bounds") == true }, "\(picture.animationKeys() ?? [])")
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
