#if !os(macOS)
import Foundation
import LoomApp
import LoomUI
@testable import LoomSignalBridge
import XCTest

final class LockdownPainterTests: XCTestCase {
    private func values(_ state: SIMD4<Float>, grown: [Range<Int>: Float] = [:]) -> [SIMD4<Float>] {
        var values = [SIMD4<Float>](repeating: SIMD4(0, -100, 0, 0), count: 242)
        values[0] = state
        for (strips, time) in grown { for strip in strips { values[122 + strip] = SIMD4(time, 1, 0, 0) } }
        return values
    }

    private func uniforms(time: Float = 0, caption: SIMD4<Float> = .zero, scale: Float = 1) -> SpriteUniforms { (SIMD4(0.2, 0.4, 0.6, 1), SIMD4(200, 88, scale, time), caption, SIMD4(0, 24, 200, 40)) }
    private func pixel(_ image: LoomPixelImage, _ x: Int, _ y: Int) -> [Int] { (0 ..< 4).map { Int(image.pixels[y * image.bytesPerRow + x * 4 + $0]) } }

    private func check(_ found: [Int], _ expected: [Int], within limit: Int = 1, line: UInt = #line) {
        XCTAssertTrue(found.count == expected.count && zip(found, expected).allSatisfy { abs($0 - $1) <= limit }, "\(found) instead of \(expected)", line: line)
    }

    func testTheNumbersOfADrawingReachRust() throws {
        let picture = try XCTUnwrap(LoomPixelImage(width: 100, height: 20, bytesPerRow: 400, pixels: (0 ..< 8000).map { $0 < 4000 && $0 / 4 % 100 != 11 ? 255 : 0 }))
        let caption = LockdownPainter.Caption(picture: picture, rect: CGRect(x: 50, y: 14, width: 100, height: 20))
        let shimmer = try XCTUnwrap(LockdownPainter.track(values(.zero), caption: caption, uniforms: uniforms(time: 0.8, caption: SIMD4(50, 14, 100, 20))))
        check([(60, 35), (61, 35), (100, 35), (140, 35), (100, 45), (49, 35)].map { pixel(shimmer, $0.0, $0.1)[0] }, [189, 153, 254, 189, 153, 153])
        let grown = try XCTUnwrap(LockdownPainter.track(values(SIMD4(50, 2, 0.25, 0), grown: [60 ..< 90: 1.72, 90 ..< 120: 1.9]), caption: nil, uniforms: uniforms()))
        check([80, 102, 120, 140, 160].map { pixel(grown, $0, 48)[3] }, [255, 83, 61, 84, 0], within: 4)
        let sharp = try XCTUnwrap(LockdownPainter.track(values(SIMD4(100, 2, 0.5, 1)), caption: nil, uniforms: uniforms(scale: 2)))
        XCTAssertEqual([sharp.width, sharp.height], [400, 176])
        check((198 ..< 202).map { pixel(sharp, $0, 88)[3] }, [0, 62, 193, 255])
        let dust: SpriteUniforms = (SIMD4(0.9, 0.9, 0.9, 1), SIMD4(100, 80, 1, 0), .zero, SIMD4(10, 20, 60, 30))
        let (image, frame) = try XCTUnwrap(LockdownPainter.grains([40, 20, 3, 0.8, 0.5, 0, 0, 0, 42, 20, 3, 0.5, 1, 0, 0, 0], uniforms: dust))
        XCTAssertTrue(frame.contains(CGRect(x: 47, y: 37, width: 8, height: 6)) && frame.width < 12 && frame.height < 10)
        check((48 ..< 54).flatMap { pixel(image, $0 - Int(frame.minX), 40 - Int(frame.minY))[2...] }, [127, 179, 142, 206, 138, 225, 130, 217, 77, 142, 58, 112])
        XCTAssertNil(LockdownPainter.grains([], uniforms: dust))
    }

    private final class Texts: LoomTextPictureBackend {
        var asked: [(texts: [LoomPlacedText], size: [Int])] = []
        func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }
        func image(of texts: [LoomPlacedText], width: Int, height: Int, scale: CGFloat) -> LoomPixelImage? {
            asked.append((texts, [width, height]))
            return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 255, count: width * height * 4))
        }
    }

    func testTheCaptionIsDrawnFromTheTopOfItsPlace() throws {
        let previous = LoomPictureBackends.current, texts = Texts()
        defer { LoomPictureBackends.current = previous }
        LoomPictureBackends.current = texts
        let label = LoomCoreTextBackend.Label("Slide", font: .systemFont(ofSize: 13)), rect = CGRect(x: 10, y: 5, width: 48, height: 30), painter = LockdownPainter()
        XCTAssertEqual(painter.mask(label, rect: rect, scale: 2)?.rect, rect)
        XCTAssertEqual(texts.asked.first?.size, [96, 60])
        XCTAssertEqual(try XCTUnwrap(texts.asked.first?.texts.first).origin.y, 0, accuracy: 0.01)
        for (rect, scale) in [(rect, 0), (rect, .infinity), (.zero, 2), (.infinite, 2)] as [(CGRect, CGFloat)] { XCTAssertNil(painter.mask(label, rect: rect, scale: scale)) }
    }

    func testTheHostShowsTheTrackAndKeepsItForTheClosingEffect() throws {
        let program = try XCTUnwrap(Hosts.current.spriteProgram("lockdown")), state = values(SIMD4(100, 2, 0.5, 0))
        XCTAssertNil(Hosts.current.spriteProgram("other"))
        let surfaces = [CGSize(width: 200, height: 88), CGSize(width: 100, height: 80)].map { size -> (SpriteSurface, SimpleLayer) in
            let surface = Hosts.current.spriteSurface(program, framebufferOnly: false, hasBackdrop: true) { _ in }, layer = surface.mountLayer as! SimpleLayer
            layer.frame = CGRect(origin: .zero, size: size)
            return (surface, layer)
        }
        let (track, shown) = surfaces[0], (ash, over) = surfaces[1], picture = try XCTUnwrap(shown.sublayers?.first), grains = try XCTUnwrap(over.sublayers?.first)
        let overlay = { (SIMD4<Float>(0.9, 0.9, 0.9, 1), SIMD4<Float>(100, 80, 1, 0), SIMD4<Float>.zero, SIMD4<Float>(10, 20, 60, 30)) }
        func draw(_ values: [SIMD4<Float>], _ grains: [Float], scale: Float = 1) -> (() -> LoomPixelImage?)? {
            program.draw(on: track, overlay: ash, mask: nil, values: values, instances: grains, uniforms: uniforms(scale: scale), overlayUniforms: overlay)
        }
        let snapshot = try XCTUnwrap(draw(state, [40, 20, 3, 0.8, 0.5, 0, 0, 0])?())
        XCTAssertTrue(picture.picture === snapshot)
        XCTAssertEqual(picture.frame, CGRect(x: 0, y: 0, width: 200, height: 88))
        XCTAssertEqual(try XCTUnwrap(grains.picture).pixelSize, grains.frame.size)
        XCTAssertNotNil(draw(state, []))
        XCTAssertNil(grains.picture)
        XCTAssertNil(draw(Array(state.prefix(241)), []))
        for scale in [0, -1, .nan, .infinity, 100] as [Float] { XCTAssertNil(draw(state, [], scale: scale)) }
        track.setOpacity(1)
        track.setOpacity(0)
        track.fadeOut(duration: 0.16, key: "dismiss", reduceMotion: true)
        XCTAssertEqual(picture.opacity, 0)
        track.fadeOut(duration: 0.16, key: "dismiss", reduceMotion: false)
        XCTAssertEqual(picture.opacity, 1, accuracy: 0.2)
        track.setOpacity(0)
        XCTAssertGreaterThan(picture.opacity, 0)
        track.cancelFade(key: "dismiss")
        XCTAssertEqual(picture.opacity, 0)
        track.setOpacity(0)
        track.fadeOut(duration: 0.16, key: "dismiss", reduceMotion: false)
        XCTAssertEqual(picture.opacity, 0)
        track.setHidden(true)
        track.setBackdropImage(snapshot, scale: 2)
        XCTAssertTrue(shown.picture === snapshot && !shown.isHidden && shown.opacity == 1 && picture.isHidden)
    }
}
#endif
