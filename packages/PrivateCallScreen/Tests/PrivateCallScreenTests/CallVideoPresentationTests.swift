import Foundation
import LoomCore
import LoomUI
import Metal
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import CallVideoLayer

private final class FakeLayer: LoomHostLayer {
    var frame = CGRect.zero
    var bounds = CGRect.zero
    var isHidden = false
    func removeFromSuperlayer() {}
}

private final class FakeSurface: CallVideoSurface {
    let content: LoomHostLayer = FakeLayer()
    var size = CGSize.zero
    var output: VideoSourceOutput?
    var fills = false
    var isVideoHidden = false
    var isBackdropHidden = false
    var takesPictures = true
    var picture: PlatformImage?
    var sizes: CallVideoRenderSizes?
    var renders = 0

    func resize(to size: CGSize, curve: LoomCurve?) { self.size = size }
    func setPicture(_ picture: PlatformImage?) -> Bool {
        guard picture == nil || takesPictures else { return false }
        self.picture = picture
        return true
    }
    func setRenderSizes(_ sizes: CallVideoRenderSizes?) { self.sizes = sizes }
    func render() { renders += 1 }
}

private final class FakeSource: VideoSource {
    var currentOutput: VideoSourceOutput?
    var listener: (() -> Void)?
    private static let texture = MTLCreateSystemDefaultDevice()!.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 4, height: 4, mipmapped: false))!

    func addOnUpdated(_ f: @escaping () -> Void) -> Disposable {
        listener = f
        return ActionDisposable { [weak self] in self?.listener = nil }
    }

    func publish(width: Int, height: Int, rotation: Float = 0, layout: VideoSourceOutput.TextureLayout? = nil) {
        currentOutput = CallVideoFrame(pixelLayout: .bgra(.init(width: width, height: height)), rotationAngle: rotation).map {
            VideoSourceOutput(frame: $0, textureLayout: layout ?? .bgra(.init(bgra: Self.texture)), dataBuffer: .init())
        }
        listener?()
    }
}

final class CallVideoPresentationTests: XCTestCase {
    private func stage() -> (MetalCallVideo, FakeSurface, FakeSource) {
        let surface = FakeSurface(), source = FakeSource()
        let video = MetalCallVideo(surface: surface)
        video.video = source
        return (video, surface, source)
    }

    func testAHiddenVideoKeepsItsFirstFrameAndRendersItOnceShown() {
        let (video, surface, source) = stage()
        source.publish(width: 64, height: 36)
        XCTAssertNil(source.listener)
        XCTAssertEqual(surface.renders, 0)
        XCTAssertTrue(surface.output === source.currentOutput)
        video.resize(to: CGSize(width: 64, height: 36), curve: nil)
        video.setShown(true)
        XCTAssertNotNil(source.listener)
        XCTAssertGreaterThan(surface.renders, 0)
    }

    func testAPausedVideoRendersOnlyItsFirstFrame() {
        let (video, surface, source) = stage()
        video.isPaused = true
        source.publish(width: 64, height: 36)
        video.setShown(true)
        let renders = surface.renders
        XCTAssertGreaterThan(renders, 0)
        video.resize(to: CGSize(width: 32, height: 18), curve: nil)
        XCTAssertEqual(surface.renders, renders)
    }

    func testRenderSizesFollowTheRotatedFrame() {
        let (video, surface, source) = stage()
        video.resize(to: CGSize(width: 400, height: 400), curve: nil)
        source.publish(width: 64, height: 36, rotation: .pi / 2)
        XCTAssertEqual(video.videoMetrics?.displayResolution, CGSize(width: 36, height: 64))
        XCTAssertEqual(surface.sizes, CallVideoRenderSizes(video: .init(width: 36, height: 64), backdrop: .init(width: 36, height: 64)))
    }

    func testTheBackdropShowsOnlyBesideAFittedFrame() {
        let (video, surface, source) = stage()
        video.resize(to: CGSize(width: 640, height: 360), curve: nil)
        source.publish(width: 1280, height: 720)
        XCTAssertTrue(surface.isBackdropHidden)
        video.resize(to: CGSize(width: 640, height: 640), curve: nil)
        XCTAssertFalse(surface.isBackdropHidden)
        video.setFills(true)
        XCTAssertTrue(surface.isBackdropHidden)
        video.setFills(false)
        XCTAssertFalse(surface.isBackdropHidden)
    }

    func testRemovingTheSourceClearsTheSurface() {
        let (video, surface, source) = stage()
        source.publish(width: 64, height: 36)
        XCTAssertNotNil(surface.sizes)
        video.video = nil
        XCTAssertNil(surface.sizes)
        XCTAssertNil(surface.output)
    }

    func testASoftwarePictureTakesThePlaceOfTheVideoAndTexturesTakeItBack() throws {
        let (video, surface, source) = stage()
        video.resize(to: CGSize(width: 64, height: 64), curve: nil)
        video.setShown(true)
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data(count: 16))))
        source.publish(width: 64, height: 36, layout: .software(image))
        XCTAssertTrue(surface.isVideoHidden)
        XCTAssertTrue(surface.isBackdropHidden)
        XCTAssertNotNil(surface.picture)
        XCTAssertEqual(surface.renders, 0)
        source.publish(width: 64, height: 36)
        XCTAssertFalse(surface.isVideoHidden)
        XCTAssertFalse(surface.isBackdropHidden)
        XCTAssertNil(surface.picture)
        XCTAssertGreaterThan(surface.renders, 0)
    }

    func testAPictureThatCannotBeShownKeepsTheFrameBefore() throws {
        let (video, surface, source) = stage()
        video.setShown(true)
        source.publish(width: 64, height: 36)
        let shown = surface.output
        surface.takesPictures = false
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data(count: 16))))
        source.publish(width: 32, height: 18, layout: .software(image))
        XCTAssertTrue(surface.output === shown)
        XCTAssertFalse(surface.isVideoHidden)
        XCTAssertEqual(video.videoMetrics?.resolution, CGSize(width: 64, height: 36))
    }
}
