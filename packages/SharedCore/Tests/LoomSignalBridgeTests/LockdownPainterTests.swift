#if !os(macOS)
import Foundation
import LoomCore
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

    func testTheTrackHasRoundEndsAndWearsAwayBehindTheThumb() throws {
        let rest = try XCTUnwrap(LockdownPainter.track(values(.zero), caption: nil, uniforms: uniforms()))
        check(pixel(rest, 100, 44), [153, 102, 51, 255])
        check([(100, 23), (100, 64), (0, 24), (14, 24), (15, 24), (12, 25), (8, 27)].map { pixel(rest, $0.0, $0.1)[3] }, [0, 0, 0, 37, 123, 142, 85])
        let worn = try XCTUnwrap(LockdownPainter.track(values(SIMD4(100, 2, 0.5, 0)), caption: nil, uniforms: uniforms()))
        check((24 ..< 64).map { row in (0 ..< 200).first { pixel(worn, $0, row)[3] > 127 } ?? 0 },
              [97, 98, 100, 100, 102, 102, 104, 104, 104, 103, 103, 102, 101, 102, 102, 102, 101, 101, 101, 98, 98, 97, 100, 103, 104, 102, 101, 99, 100, 101, 102, 102, 101, 102, 102, 103, 103, 103, 100, 100])
        let still = try XCTUnwrap(LockdownPainter.track(values(SIMD4(100, 2, 0.5, 1)), caption: nil, uniforms: uniforms()))
        for row in [30, 44, 58] { check((98 ..< 102).map { pixel(still, $0, row)[3] }, [0, 14, 241, 255]) }
        let sharp = try XCTUnwrap(LockdownPainter.track(values(SIMD4(100, 2, 0.5, 1)), caption: nil, uniforms: uniforms(scale: 2)))
        XCTAssertEqual([sharp.width, sharp.height], [400, 176])
        check((198 ..< 202).map { pixel(sharp, $0, 88)[3] }, [0, 62, 193, 255])
    }

    func testTheTrackGrowsBackStripByStrip() throws {
        let grown: [Range<Int>: Float] = [60 ..< 90: 1.72, 90 ..< 120: 1.9]
        let track = try XCTUnwrap(LockdownPainter.track(values(SIMD4(50, 2, 0.25, 0), grown: grown), caption: nil, uniforms: uniforms()))
        for (row, shown) in [(44, [255, 149, 137, 139, 0]), (47, [255, 140, 55, 97, 0]), (48, [255, 83, 61, 84, 0])] { check([80, 102, 120, 140, 160].map { pixel(track, $0, row)[3] }, shown, within: 4) }
        let still = try XCTUnwrap(LockdownPainter.track(values(SIMD4(50, 2, 0.25, 1), grown: grown), caption: nil, uniforms: uniforms()))
        check([120, 160].map { pixel(still, $0, 44)[3] }, [255, 255])
    }

    func testTheCaptionShimmersAndGoesWithTheTrack() throws {
        let picture = try XCTUnwrap(LoomPixelImage(width: 100, height: 20, bytesPerRow: 400, pixels: (0 ..< 8000).map { $0 < 4000 && $0 / 4 % 100 != 11 ? 255 : 0 }))
        let caption = LockdownPainter.Caption(picture: picture, rect: CGRect(x: 50, y: 14, width: 100, height: 20)), place = SIMD4<Float>(50, 14, 100, 20)
        func blue(_ state: SIMD4<Float>, _ time: Float, _ points: [(Int, Int)]) throws -> [Int] {
            let track = try XCTUnwrap(LockdownPainter.track(values(state), caption: caption, uniforms: uniforms(time: time, caption: place)))
            return points.map { pixel(track, $0.0, $0.1)[0] }
        }
        let points = [(60, 35), (61, 35), (100, 35), (140, 35), (100, 45), (49, 35)]
        check(try blue(.zero, 0.4, points), [211, 153, 189, 189, 153, 153])
        check(try blue(.zero, 0.8, points), [189, 153, 254, 189, 153, 153])
        check(try blue(SIMD4(0, 0, 0, 1), 0.8, points), [255, 153, 255, 255, 153, 153])
        check(try blue(SIMD4(100, 2, 0.5, 1), 0.8, [(60, 35), (99, 35), (101, 35)]), [0, 22, 255])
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

    func testGrainsLieOverEachOtherAndFadeAtTheBorder() throws {
        func grains(_ list: [(Float, Float, Float, Float)], color: Float = 0.9) -> (image: LoomPixelImage, frame: CGRect)? {
            LockdownPainter.grains(list.flatMap { [$0.0, $0.1, 3, $0.2, $0.3, 0, 0, 0] }, uniforms: (SIMD4(color, color, color, 1), SIMD4(100, 80, 1, 0), .zero, SIMD4(10, 20, 60, 30)))
        }
        let pair = try XCTUnwrap(grains([(40, 20, 0.8, 0.5), (42, 20, 0.5, 1)])), left = Int(pair.frame.minX), top = Int(pair.frame.minY)
        XCTAssertTrue(pair.frame.contains(CGRect(x: 47, y: 37, width: 8, height: 6)) && pair.frame.width < 12 && pair.frame.height < 10)
        check((48 ..< 54).flatMap { pixel(pair.image, $0 - left, 40 - top)[2...] }, [127, 179, 142, 206, 138, 225, 130, 217, 77, 142, 58, 112])
        check((38 ..< 43).map { pixel(pair.image, 50 - left, $0 - top)[3] }, [195, 225, 225, 197, 33])
        for (x, y, shown) in [(0, 20, 84), (-4, 20, 31), (40, -10, 45), (40, 30, 159), (84, 20, 31)] as [(Float, Float, Int)] {
            let (image, frame) = try XCTUnwrap(grains([(x, y, 0.8, 0.5)]))
            XCTAssertTrue(frame.contains(CGPoint(x: CGFloat(x) + 10, y: 60 - CGFloat(y))))
            check([stride(from: 3, to: image.pixels.count, by: 4).map { Int(image.pixels[$0]) }.max() ?? 0], [shown])
        }
        check(try XCTUnwrap(grains([(40, 20, 1, 0.5)], color: 0.2)).image.pixels.max().map { [Int($0)] } ?? [], [252])
        for hidden in [[], [(-10, 20, 1, 1), (40, 20, 0, 1)]] as [[(Float, Float, Float, Float)]] { XCTAssertNil(grains(hidden)) }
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
