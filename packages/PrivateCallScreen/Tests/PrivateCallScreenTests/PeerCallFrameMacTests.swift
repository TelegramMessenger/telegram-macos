import AppKit
import CallEngine
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import CallVideoLayer
@testable import PrivateCallScreen

extension PeerCallFrameTests {
    private func quadrants(_ image: PlatformImage) -> [Int] {
        guard let bytes = image.pixels.map({ [UInt8]($0.premultipliedRGBA) }) else { return [] }
        return [(1, 1), (3, 1), (1, 3), (3, 3)].map { x, y in Int(bytes[(image.height * y / 4 * image.width + image.width * x / 4) * 4]) }
    }

    private func drawn(_ view: LoomView) -> [Int] {
        view.renderedImage(of: view.bounds, scale: 1).map { quadrants(PlatformImage($0)) } ?? []
    }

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

    func testAOnePointDragMovesThePreview() throws {
        let camera = CallVideoPictures(frames: .never())
        camera.videoMetrics = try XCTUnwrap(CallVideoFrame(pixelLayout: .bgra(.init(width: 1280, height: 720)))).metrics
        let (surface, view) = try surface(CGSize(width: 380, height: 600))
        let call = makeExternal(.active(startTime: startedSecondsAgo(10), reception: 4, emoji: ""), videoState: .active(true))
        surface.update(peerCallState(PeerCallState(), applying: call), arguments: arguments, videos: [.init(view: camera, isIncoming: false)])
        view.updateNow()
        let handle = view.rect(of: try XCTUnwrap(view.element(withId: "videoHandle")))
        func event(_ type: NSEvent.EventType, dx: CGFloat) throws -> NSEvent {
            let point = view.convert(CGPoint(x: handle.midX + dx, y: handle.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, dx: 0))
        view.mouseDragged(with: try event(.leftMouseDragged, dx: 1))
        guard case let .record(drag)? = view.runtime.value(of: "drag") else { return XCTFail("a 1 pt drag did not start") }
        XCTAssertEqual(drag["dx"]?.asDouble, 1)
        view.mouseUp(with: try event(.leftMouseUp, dx: 1))
        XCTAssertEqual(view.runtime.value(of: "drag"), .null)
        XCTAssertEqual(view.runtime.value(of: "videosSwapped"), .bool(false))
    }
}
