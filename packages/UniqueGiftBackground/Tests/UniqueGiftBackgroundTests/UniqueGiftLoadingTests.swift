import LoomCore
import LoomUI
import SwiftSignalKit
import XCTest
@testable import UniqueGiftBackground

final class UniqueGiftLoadingTests: XCTestCase {
    private let size = CGSize(width: 60, height: 40)
    private let item = UniqueGiftBackgroundStyle.item(giftCenterY: 20, cornerRadius: 0)
    private let plain = UniqueGiftBackgroundContent(colors: UniqueGiftColors(centerRGB: 0x3a80d0, edgeRGB: 0x204060, patternRGB: 0xf0e0d0), pattern: nil)
    private let images = UniqueGiftLoomImages { _ in .complete() }

    private func pictures(_ name: String, from images: UniqueGiftLoomImages? = nil, count: Int = 2, width: CGFloat = 60, shown: ((Int) -> Void)? = nil) throws -> [[UInt8]] {
        let arrived = expectation(description: name)
        var pictures: [LoomPixelImage] = []
        let request = (images ?? self.images).loadImage(name, size: CGSize(width: width, height: 40), scale: 1) { image, _ in
            guard let image else { return XCTFail(name) }
            pictures.append(image)
            shown?(pictures.count)
            if pictures.count == count { arrived.fulfill() }
        }
        wait(for: [arrived], timeout: 20)
        request?.cancel()
        return try pictures.map { try $0.rgba() }
    }

    private func drawn(_ style: UniqueGiftBackgroundStyle, glyph: UniqueGiftGlyph? = nil) throws -> [UInt8] {
        try XCTUnwrap(UniqueGiftBackgroundKey.sample(style, plain.colors).render(glyph: glyph)).rgba()
    }

    func testNamesDescribeTheirBackdrop() throws {
        let styles: [(UniqueGiftBackgroundStyle, String?)] = [
            (.item(giftCenterY: 12.25, cornerRadius: 8), ",i,12.25,8,0"),
            (.message(patternCenterY: 18, cornerRadius: 10.5), nil),
            (.header(patternCenterY: 14), ",h,14"),
            (.profile(avatarCenter: CGPoint(x: 30, y: 16.5), avatarSize: 20, defaultHeight: 32, gradientCenter: CGPoint(x: 28, y: 12)), nil),
            (.header(patternCenterY: 14, patternOnly: true), ",hp,14"),
            (.item(giftCenterY: 12.25, cornerRadius: 8, patternOnly: true), ",i,12.25,8,1"),
        ]
        for (style, written) in styles {
            for fades in [false, true] {
                let name = UniqueGiftLoomImages.name(plain, style: style, fades: fades)
                if let written { XCTAssertEqual(name, "uniqueGiftBackdrop:3a80d0,204060,f0e0d0,0," + (fades ? "f" : "") + written) }
                XCTAssertTrue(images.handles(name))
                XCTAssertEqual(try pictures(name, count: fades || style.parts.patternOnly ? 1 : 2).last, try drawn(style), name)
                XCTAssertEqual(images.backdrop(plain, style: style, fades: fades), name)
                UniqueGiftBackgroundCache.shared.removeAll()
            }
        }
    }

    func testBrokenNamesHaveNoPicture() {
        let broken = ["", "1,2,3,0,,", "x,2,3,0,,h,1", "1,2,3,y,,h,1", "1,2,3,0,,h", "1,2,3,0,,h,1,2", "1,2,3,0,,i,1,2", "1,2,3,0,,p,1,2,3,4,5", "1,2,3,0,,z,1", "1,2,3,0,,h,z", "1,2,3,0,,h,1,z"].map { "uniqueGiftBackdrop:" + $0 }
        for name in broken + ["uniqueGiftGlyph:", "uniqueGiftGlyph:x"] {
            var answers: [LoomPixelImage?] = []
            XCTAssertNil(images.loadImage(name, size: size, scale: 1) { image, _ in answers.append(image) }, name)
            XCTAssertEqual(answers, [nil], name)
        }
        XCTAssertFalse(images.handles("map:1"))
    }

    func testNamesStillLoadAfterTheirCacheIsFull() throws {
        let styles = (0 ..< 300).map { UniqueGiftBackgroundStyle.item(giftCenterY: CGFloat($0), cornerRadius: 0) }
        let names = styles.map { images.backdrop(plain, style: $0) }
        XCTAssertEqual(Set(names).count, 300)
        XCTAssertEqual(try pictures(names[7]).last, try drawn(styles[7]))
        XCTAssertEqual(images.backdrop(plain, style: styles[7]), names[7])
    }

    func testPlainBackdropComesBeforeTheOneWithThePattern() throws {
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: .white(8, 8))), ready = Promise<UniqueGiftGlyph>()
        let images = UniqueGiftLoomImages { _ in ready.get() }
        let name = images.backdrop(UniqueGiftBackgroundContent(colors: plain.colors, pattern: .fileId(501)), style: item)
        let shown = try pictures(name, from: images, count: 3) { if $0 == 2 { ready.set(.single(glyph)) } }
        XCTAssertEqual(shown[1], try drawn(item))
        XCTAssertEqual(shown[2], try drawn(item, glyph: glyph))
        XCTAssertNotEqual(shown[2], shown[1])
    }

    func testPatternIsAskedForAgainAfterALoadWithoutAPicture() throws {
        var asked = 0
        let images = UniqueGiftLoomImages { _ in asked += 1; return .complete() }
        let name = images.backdrop(UniqueGiftBackgroundContent(colors: plain.colors, pattern: .fileId(502)), style: item)
        for width in [CGFloat(61), 62] { _ = try pictures(name, from: images, width: width) }
        XCTAssertEqual(asked, 2)
    }

    func testGlyphNameIsAnsweredOnceWithOrWithoutAPicture() throws {
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: .white(8, 8)))
        for (signal, hasPicture) in [(Signal<UniqueGiftGlyph, NoError>.complete(), false), (.single(glyph), true)] {
            var answers: [Bool] = []
            let request = UniqueGiftLoomImages { _ in signal }.loadImage("uniqueGiftGlyph:503", size: size, scale: 1) { image, _ in answers.append(image != nil) }
            drainMainQueue()
            drainMainQueue()
            withExtendedLifetime(request) { XCTAssertEqual(answers, [hasPicture]) }
        }
    }

    func testWaitersShareOneLoad() throws {
        let glyphs = UniqueGiftPatternGlyphs.shared, picture = Promise<() -> LoomPixelImage?>()
        var starts = 0, stops = 0, received: [UniqueGiftGlyph] = []
        let shared = glyphs.glyph(fileId: 601) {
            Signal { subscriber in
                starts += 1
                let disposable = UniqueGiftPatternGlyphs.glyph(from: picture.get()).start(next: subscriber.putNext, completed: subscriber.putCompletion)
                return ActionDisposable { stops += 1; disposable.dispose() }
            }
        }
        let first = shared.start(), second = shared.start()
        XCTAssertEqual(starts, 1)
        for (waiter, stopped) in [(first, 0), (second, 1)] {
            waiter.dispose()
            drainMainQueue()
            XCTAssertEqual(stops, stopped)
        }

        let arrived = expectation(description: "glyph")
        arrived.expectedFulfillmentCount = 2
        for _ in 0 ..< 2 { _ = shared.start(next: { received.append($0) }, completed: { arrived.fulfill() }) }
        let image = try LoomPixelImage.white(4, 4)
        picture.set(.single({ nil }) |> then(.single({ image })))
        wait(for: [arrived], timeout: 20)
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(received.count, 2)
        XCTAssertTrue(received.first === received.last)
        XCTAssertTrue(glyphs.cachedGlyph(fileId: 601) === received.first)
        glyphs.removeAll()
        XCTAssertNil(glyphs.cachedGlyph(fileId: 601))
    }

    func testLoadWithoutAPictureFinishes() {
        let finished = expectation(description: "finished")
        finished.expectedFulfillmentCount = 2
        let empty = UniqueGiftPatternGlyphs.shared.glyph(fileId: 602) { UniqueGiftPatternGlyphs.glyph(from: .complete()) }
        for _ in 0 ..< 2 { _ = empty.start(next: { _ in XCTFail("glyph") }, completed: { finished.fulfill() }) }
        wait(for: [finished], timeout: 20)
        XCTAssertNil(UniqueGiftPatternGlyphs.shared.cachedGlyph(fileId: 602))
    }

    private func drainMainQueue() {
        let drained = expectation(description: "main queue")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 20)
    }
}
