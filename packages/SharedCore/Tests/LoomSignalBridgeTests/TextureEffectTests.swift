#if !os(macOS)
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
@testable import LoomSignalBridge
import XCTest

final class TextureEffectTests: XCTestCase {
    private static func picture(_ side: Int, _ value: (Int, Int, Int) -> Int) -> LoomPixelImage {
        let bytes = (0 ..< side).flatMap { row in (0 ..< side).flatMap { column in (0 ..< 4).map { UInt8(value(row, column, $0) & 255) } } }
        return LoomPixelImage(width: side, height: side, bytesPerRow: side * 4, pixels: bytes)!
    }

    private static let symbols = picture(64) { $0 * 37 + $1 * 91 + $0 * $1 * 13 + $2 * 50 }
    private static let noise = picture(32) { $0 * 73 + $1 * 151 + $0 * $1 * 7 + $2 * 60 }

    private func rain() throws -> MatrixRain { try XCTUnwrap(MatrixRain(symbols: Self.symbols, noise: Self.noise)) }

    private func compare(_ image: LoomPixelImage, with expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let digits = Array(expected.filter { !$0.isWhitespace })
        let bytes = stride(from: 0, to: digits.count, by: 2).map { Int(String(digits[$0 ... $0 + 1]), radix: 16)! }
        XCTAssertEqual(bytes.count, image.width * image.height * 2, file: file, line: line)
        for pixel in 0 ..< image.width * image.height {
            let drawn = image.pixels[pixel * 4 ..< pixel * 4 + 4].map(Int.init)
            XCTAssertTrue(drawn[0] == drawn[1] && drawn[1] == drawn[2], file: file, line: line)
            XCTAssertLessThanOrEqual(abs(drawn[0] - bytes[pixel * 2]), 1, "colour of pixel \(pixel % image.width), \(pixel / image.width)", file: file, line: line)
            XCTAssertLessThanOrEqual(abs(drawn[3] - bytes[pixel * 2 + 1]), 1, "alpha of pixel \(pixel % image.width), \(pixel / image.width)", file: file, line: line)
        }
    }

    func testTheRainIsTheOneMetalDraws() throws {
        let rain = try rain()
        compare(try XCTUnwrap(rain.image(width: 24, height: 16, time: 0)), with: Self.still)
        compare(try XCTUnwrap(rain.image(width: 24, height: 16, time: 3.75)), with: Self.later)
    }

    func testAFrameDoesNotDependOnTheOnesBefore() throws {
        let kept = try rain()
        for (width, height, time) in [(24, 16, Float(0)), (24, 16, 0.025), (24, 16, 0.05), (24, 16, 3.75), (24, 20, 3.75), (33, 20, 3.75), (24, 16, 3.75), (24, 16, 900), (24, 16, 0)] {
            XCTAssertEqual(kept.image(width: width, height: height, time: time)?.pixels, try rain().image(width: width, height: height, time: time)?.pixels)
        }
    }

    func testPaddedRowsAreRead() throws {
        let side = Self.symbols.width, padded = (0 ..< side).flatMap { Array(Self.symbols.pixels[$0 * side * 4 ..< ($0 + 1) * side * 4]) + [UInt8](repeating: 255, count: 12) }
        let symbols = try XCTUnwrap(LoomPixelImage(width: side, height: side, bytesPerRow: side * 4 + 12, pixels: padded))
        let rain = try XCTUnwrap(MatrixRain(symbols: symbols, noise: Self.noise))
        XCTAssertEqual(rain.image(width: 24, height: 16, time: 3.75)?.pixels, try self.rain().image(width: 24, height: 16, time: 3.75)?.pixels)
    }

    func testTheMiddleOfAnOddWidthStaysClear() throws {
        let image = try XCTUnwrap(rain().image(width: 25, height: 16, time: 3.75))
        for row in 0 ..< 16 { XCTAssertEqual(Array(image.pixels[(row * 25 + 12) * 4 ..< (row * 25 + 13) * 4]), [0, 0, 0, 0]) }
        XCTAssertTrue(image.pixels.contains { $0 > 100 })
    }

    func testPicturesAndSizesThatCannotBeDrawn() throws {
        let odd = try XCTUnwrap(LoomPixelImage(width: 6, height: 6, bytesPerRow: 24, pixels: [UInt8](repeating: 0, count: 144)))
        let wide = try XCTUnwrap(LoomPixelImage(width: 8, height: 4, bytesPerRow: 32, pixels: [UInt8](repeating: 0, count: 128)))
        for picture in [odd, wide] {
            XCTAssertNil(MatrixRain(symbols: picture, noise: Self.noise))
            XCTAssertNil(MatrixRain(symbols: Self.symbols, noise: picture))
        }
        let rain = try rain()
        for (width, height) in [(0, 4), (4, 0), (-1, 4), (4097, 4), (4, 4097)] { XCTAssertNil(rain.image(width: width, height: height, time: 0)) }
        for (width, height) in [(24, 1), (1, 1), (1, 2), (24, 2)] { XCTAssertEqual(rain.image(width: width, height: height, time: 3.75)?.pixels.count, width * height * 4) }
        for time in [Float.nan, .infinity, -.infinity, 1e30] { XCTAssertNil(rain.image(width: 4, height: 4, time: time)) }
    }

    func testTheHostRefusesAnUnknownEffect() {
        let frame: (Double, Double, Double, Double) -> TextureEffectFrame? = { _, _, _, _ in nil }
        XCTAssertNil(Hosts.current.textureEffect(vertex: "matrixVertex", fragment: "matrixFragment", images: ["missing.png", "missing.jpg"], opacity: 1, frame: frame))
        XCTAssertNil(Hosts.current.textureEffect(vertex: "other", fragment: "other", images: [], opacity: 1, frame: frame))
    }

    private final class Pictures: LoomPictureBackend {
        func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }
        func image(from data: Data, size: CGSize?, scale: CGFloat) -> LoomPixelImage? { data == Data("symbols".utf8) ? symbols : data == Data("noise".utf8) ? noise : nil }
    }

    func testTheHostLoadsThePicturesOfTheApp() throws {
        let folder = try XCTUnwrap(Bundle.main.resourceURL), names = ["rain-symbols.test", "rain-noise.test"]
        for (name, content) in zip(names, ["symbols", "noise"]) { try Data(content.utf8).write(to: folder.appendingPathComponent(name)) }
        let previous = LoomPictureBackends.current, pictures = Pictures()
        LoomPictureBackends.current = pictures
        defer {
            LoomPictureBackends.current = previous
            for name in names { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        }
        func effect(_ vertex: String, _ fragment: String, _ images: [String]) -> LoomHostedLayer? { Hosts.current.textureEffect(vertex: vertex, fragment: fragment, images: images, opacity: 0.6) { _, _, _, _ in nil } }
        let layer = try XCTUnwrap(effect("matrixVertex", "matrixFragment", names))
        XCTAssertEqual((layer.mountLayer as? SimpleLayer)?.opacity, 0.6)
        XCTAssertTrue(layer.playsMedia)
        XCTAssertNil(effect("matrixVertex", "other", names))
        XCTAssertNil(effect("other", "matrixFragment", names))
        XCTAssertNil(effect("matrixVertex", "matrixFragment", [names[0]]))
        XCTAssertNil(effect("matrixVertex", "matrixFragment", names + ["missing"]))
        try Data("damaged".utf8).write(to: folder.appendingPathComponent(names[1]))
        XCTAssertNil(effect("matrixVertex", "matrixFragment", names))
    }

    private final class Clock {
        var next: TextureEffectFrame? = (24, 16, 0)
        var asked: [(Double, Double, Double, Double)] = []
        func frame(_ width: Double, _ height: Double, _ scale: Double, _ elapsed: Double) -> TextureEffectFrame? {
            asked.append((width, height, scale, elapsed))
            return next
        }
    }

    func testTheEffectPaintsWhileItIsSeen() throws {
        let clock = Clock(), effect = PortableTextureEffect(try rain(), opacity: 0.6) { clock.frame($0, $1, $2, $3) }
        let layer = try XCTUnwrap(effect.nativeContent as? SimpleLayer)
        let window = LoomViewWindow(size: CGSize(width: 100, height: 100))
        let view = LoomView(document: try LoomCompiler.compile("VStack { Media(\"rain\").frame(width: 12, height: 8) }"), frame: window.root.bounds, layers: { _ in effect }, trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        XCTAssertTrue(wait { layer.picture != nil })
        compare(try XCTUnwrap(layer.picture), with: Self.still)
        XCTAssertEqual(layer.bounds.size, CGSize(width: 12, height: 8))
        XCTAssertEqual(layer.opacity, 0.6)
        let asked = try XCTUnwrap(clock.asked.last)
        XCTAssertTrue(asked.0 == 12 && asked.1 == 8 && asked.2 == Double(layer.contentsScale) && asked.3 >= 0 && asked.3 < 60)

        let painted = layer.picture, count = clock.asked.count
        XCTAssertTrue(wait { clock.asked.count > count + 2 })
        XCTAssertTrue(layer.picture === painted)

        clock.next = (24, 16, 3.75)
        XCTAssertTrue(wait { layer.picture !== painted })
        compare(try XCTUnwrap(layer.picture), with: Self.later)

        clock.next = nil
        let last = layer.picture
        let before = clock.asked.count
        XCTAssertTrue(wait { clock.asked.count > before + 2 })
        XCTAssertTrue(layer.picture === last)

        view.removeFromSuperview()
        let left = clock.asked.count
        XCTAssertFalse(wait(0.3) { clock.asked.count > left })
    }

    func testAnEffectOutOfSightRests() throws {
        let clock = Clock(), effect = PortableTextureEffect(try rain(), opacity: 1) { clock.frame($0, $1, $2, $3) }
        let layer = try XCTUnwrap(effect.nativeContent as? SimpleLayer)
        let window = LoomViewWindow(size: CGSize(width: 100, height: 100))
        let view = LoomView(document: try LoomCompiler.compile("VStack { Media(\"rain\").frame(width: 12, height: 8) }"), frame: window.root.bounds, layers: { _ in effect }, trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        XCTAssertTrue(wait { layer.picture != nil })
        let host = try XCTUnwrap(layer.hostView), place = host.frame
        func rests(_ name: String, _ hide: () -> Void, _ show: () -> Void) {
            hide()
            let count = clock.asked.count
            XCTAssertFalse(wait(0.2) { clock.asked.count > count }, name)
            show()
            XCTAssertTrue(wait { clock.asked.count > count }, name)
        }
        rests("window", { window.isVisible = false }, { window.isVisible = true })
        rests("view", { view.isHidden = true }, { view.isHidden = false })
        rests("layer", { host.isHidden = true }, { host.isHidden = false })
        rests("scrolled out", { host.frame.origin.x = 200 }, { host.frame = place })
    }

    func testOnlyANewSizeRepaintsAStillPicture() throws {
        var asked = 0
        let effect = PortableTextureEffect(try rain(), opacity: 1) { width, height, scale, _ in
            asked += 1
            return (UInt32(width * scale), UInt32(height * scale), 0)
        }
        let layer = try XCTUnwrap(effect.nativeContent as? SimpleLayer)
        let element = try XCTUnwrap(LoomView(document: LoomCompiler.compile("Rect().frame(width: 1, height: 1).id(\"box\")"), frame: CGRect(x: 0, y: 0, width: 9, height: 9), trust: .app).element(id: "box"))
        func update(_ size: CGSize, _ scale: CGFloat) { effect.update(element, size: size, scale: scale, space: .device, theme: .light) }
        update(CGSize(width: 12, height: 8), 2)
        XCTAssertFalse(wait(0.2) { asked > 0 })
        effect.setPlayable(true)
        XCTAssertTrue(wait { layer.picture != nil })
        let first = layer.picture
        compare(try XCTUnwrap(first), with: Self.still)
        update(CGSize(width: 12, height: 8), 2)
        let count = asked
        XCTAssertTrue(wait { asked > count + 3 })
        XCTAssertTrue(layer.picture === first)
        update(CGSize(width: 6, height: 4), 2)
        XCTAssertTrue(wait { layer.picture !== first })
        XCTAssertEqual(layer.picture?.width, 12)
        XCTAssertEqual(layer.picture?.height, 8)
        effect.setPlayable(false)
        update(CGSize(width: CGFloat.infinity, height: 8), 0)
        XCTAssertEqual(layer.bounds.size, CGSize(width: 6, height: 4))
        XCTAssertEqual(layer.contentsScale, 1)
        let left = asked
        XCTAssertFalse(wait(0.2) { asked > left })
    }

    func testASlowFrameIsNotFollowedByAnother() throws {
        let clock = Clock(), effect = PortableTextureEffect(try rain(), opacity: 1) { clock.frame($0, $1, $2, $3) }
        let layer = try XCTUnwrap(effect.nativeContent as? SimpleLayer)
        PortableTextureEffect.painting.suspend()
        effect.setPlayable(true)
        XCTAssertFalse(wait(0.3) { clock.asked.count > 1 })
        XCTAssertEqual(clock.asked.count, 1)
        XCTAssertNil(layer.picture)
        PortableTextureEffect.painting.resume()
        XCTAssertTrue(wait { layer.picture != nil && clock.asked.count > 1 })
    }

    func testAReleasedEffectStopsItsClock() throws {
        let clock = Clock(), running = LoomScreenFrames.shared.isRunning
        weak var released: PortableTextureEffect?
        do {
            let effect = PortableTextureEffect(try rain(), opacity: 1) { clock.frame($0, $1, $2, $3) }
            released = effect
            effect.setPlayable(true)
            XCTAssertTrue(LoomScreenFrames.shared.isRunning)
        }
        XCTAssertNil(released)
        XCTAssertEqual(LoomScreenFrames.shared.isRunning, running)
    }

    private func wait(_ seconds: Double = 3, until done: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        return done()
    }
}

private extension TextureEffectTests {
    static let still = """
        0606010000000300000000000f04000000000000000000000000010000000000010000000500010051ff000001000000
        000002000000020003000000ceff0100010001000200000001004a4e0100000001000100000000000000000000000000
        0000010002002a1601000100000001000600000002000000020001000100000001000200000000000100000001000000
        000006010100010005010a00000000000500010001000000020002000000010001000c03010001000000010001000100
        010000000300000007010700000003000400010002000100010001000200000000000907000001000200040001000300
        010000000e030100190a0500040003000701000002000000040002000100010005010000000001000000040000000100
        050001000a0301003e67050101000100090203000d030d020000000003000000050200000e0201000100060102000000
        000017150908010000000501000001001a0f0c0211110d04020005000701030000000100000004000200000001000000
        0000ddff02000100000005020100000000001d0a00000000090100000c04050100000000342003000100010000000000
        000001000200000001001d6e01000f0300000000010001000a0309012fff0100000000000000040100000d0501000100
        0000000001000000010003000100020100000100000000001b21050200000402010000000000070202000a0603040100
        00000100000000000100010000001b520100020000000100000001000000000000000100010004020400000001000000
        0100010000000100010003000601000001000300030001000000000000000200000000000100359a0401000000000100
        000001000000050001000000382102000100010000000300010000000200020001000300010000000200010001000300
        000001000100020002000000000000000400000000000000000001000100020001000401010001001407000000000200
        020001000100040001000000000000000801020000000100020000000100020001000601020002005c5b010000000701
        """
    static let later = """
        00001a070000000000000100010039520c01010001000400000002000000040000000000140200000000000006010100
        00002c1d0300010001000a01000001000000050002000400000000000300030001000100030112020000000001000400
        01000a140100000000001105000000003f2a00000400010000000100030001000100010007030200000001000c030100
        010001000300000000000907020000000000080202000a0603000000040101000200060004061c0702000000180b0100
        0000000003000100000001000200030001001712050200000200000008050f040500020000000101030000002fc10000
        040000000000000000000000050101000200000000000000190b020000000f1005010200000000000200020000000500
        030001000100010003000000030204000100010000000100000000000100000001000200020000000100020001000701
        010002000200020001000100010004000100010002000100020011030100030001000401000000000000010000000100
        04000000010001000000010000000000060003000200000000008f9c0100010021ff1b06020001000200010000000100
        180300001703010002000000020004000000000000000100010000000200010001000302000002002908010001000e06
        000001000200050000000000000008010200010003000500000000000100020001004cff030003000200030001003d28
        170700001205150307010400000006020100070001000200010001000100010000000000000001002e34040001000000
        522000002d1c000001000701000000000100030001002710000000000601000000000100020002000000050102000000
        549e000000000a0410ff0200010000000101010003010100050103000200010004000100040007000000040100000000
        0000040000005f7b00000e020000010000001a0b01000000030101000d05010001000000180402000100020101000000
        01000300010001000100040102000100020000000000000064ff06000100040101000100000000000100403304000000
        """
}
#endif
