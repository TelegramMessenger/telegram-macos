import LoomCore
import LoomUI
import SwiftSignalKit
import XCTest
@testable import UniqueGiftBackground

final class UniqueGiftLoadingTests: XCTestCase {
    private let size = CGSize(width: 60, height: 40)
    private let content = UniqueGiftBackgroundContent(colors: UniqueGiftColors(centerRGB: 0x3a80d0, edgeRGB: 0x204060, patternRGB: 0xf0e0d0), pattern: nil)

    private func images(_ glyph: Signal<UniqueGiftGlyph, NoError> = .complete()) -> UniqueGiftLoomImages {
        UniqueGiftLoomImages { _ in glyph }
    }

    private func pictures(_ images: UniqueGiftLoomImages, _ name: String, count: Int, size: CGSize? = nil) throws -> [LoomPixelImage] {
        let arrived = expectation(description: name)
        var pictures: [LoomPixelImage] = []
        let request = images.loadImage(name, size: size ?? self.size, scale: 1) { image, _ in
            guard let image else { return XCTFail(name) }
            pictures.append(image)
            if pictures.count == count { arrived.fulfill() }
        }
        wait(for: [arrived], timeout: 20)
        request?.cancel()
        return pictures
    }

    private func drawn(_ content: UniqueGiftBackgroundContent, _ style: UniqueGiftBackgroundStyle, glyph: UniqueGiftGlyph? = nil) throws -> [UInt8] {
        let key = UniqueGiftBackgroundKey(style: style, size: size, colors: content.colors, glyphId: nil, scale: 1, renderSpace: UniqueGiftBackgroundKey.renderSpace(nil))
        return try XCTUnwrap(key.render(glyph: glyph)).rgba()
    }

    func testNamesDescribeTheirBackdrop() throws {
        let styles: [UniqueGiftBackgroundStyle] = [
            .item(giftCenterY: 12.25, cornerRadius: 8), .message(patternCenterY: 18, cornerRadius: 10.5), .header(patternCenterY: 14),
            .profile(avatarCenter: CGPoint(x: 30, y: 16.5), avatarSize: 20, defaultHeight: 32, gradientCenter: CGPoint(x: 28, y: 12)),
            .header(patternCenterY: 14, patternOnly: true), .item(giftCenterY: 12.25, cornerRadius: 8, patternOnly: true),
        ]
        for style in styles {
            for fades in [false, true] {
                let name = UniqueGiftLoomImages.name(content, style: style, fades: fades)
                XCTAssertTrue(images().handles(name))
                XCTAssertEqual(try pictures(images(), name, count: fades || style.parts.patternOnly ? 1 : 2).last?.rgba(), try drawn(content, style), name)
                XCTAssertEqual(images().backdrop(content, style: style, fades: fades), name)
                UniqueGiftBackgroundCache.shared.removeAll()
            }
        }
        XCTAssertEqual(UniqueGiftLoomImages.name(content, style: styles[0]), "uniqueGiftBackdrop:3a80d0,204060,f0e0d0,0,,i,12.25,8,0")
        XCTAssertEqual(UniqueGiftLoomImages.name(content, style: styles[2], fades: true), "uniqueGiftBackdrop:3a80d0,204060,f0e0d0,0,f,h,14")
        XCTAssertEqual(UniqueGiftLoomImages.name(content, style: styles[4]), "uniqueGiftBackdrop:3a80d0,204060,f0e0d0,0,,hp,14")
        XCTAssertEqual(UniqueGiftLoomImages.name(content, style: styles[5]), "uniqueGiftBackdrop:3a80d0,204060,f0e0d0,0,,i,12.25,8,1")
    }

    func testBrokenNamesHaveNoPicture() {
        let broken = ["", "1,2,3,0,,", "x,2,3,0,,h,1", "1,2,3,y,,h,1", "1,2,3,0,,h", "1,2,3,0,,h,1,2", "1,2,3,0,,i,1,2", "1,2,3,0,,p,1,2,3,4,5", "1,2,3,0,,z,1", "1,2,3,0,,h,z"].map { "uniqueGiftBackdrop:" + $0 }
        for name in broken + ["uniqueGiftGlyph:", "uniqueGiftGlyph:x"] {
            var answers: [LoomPixelImage?] = []
            XCTAssertNil(images().loadImage(name, size: size, scale: 1) { image, _ in answers.append(image) }, name)
            XCTAssertEqual(answers.count, 1, name)
            XCTAssertNil(answers.first ?? nil, name)
        }
        XCTAssertFalse(images().handles("map:1"))
    }

    func testNamesStillLoadAfterTheirCacheIsFull() throws {
        let images = images()
        let names = (0 ..< 300).map { images.backdrop(content, giftCenterY: CGFloat($0), cornerRadius: 0) }
        XCTAssertEqual(Set(names).count, 300)
        XCTAssertEqual(try pictures(images, names[7], count: 2).last?.rgba(), try drawn(content, .item(giftCenterY: 7, cornerRadius: 0)))
        XCTAssertEqual(images.backdrop(content, giftCenterY: 7, cornerRadius: 0), names[7])
    }

    func testPlainBackdropComesBeforeTheOneWithThePattern() throws {
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: .square(8)))
        let ready = Promise<UniqueGiftGlyph>()
        let style = UniqueGiftBackgroundStyle.item(giftCenterY: 20, cornerRadius: 0)
        let content = UniqueGiftBackgroundContent(colors: content.colors, pattern: .fileId(501))
        let images = images(ready.get())
        let name = images.backdrop(content, style: style)
        let plain = expectation(description: "plain"), full = expectation(description: "full")
        var shown: [LoomPixelImage?] = []
        let request = images.loadImage(name, size: size, scale: 1) { image, _ in
            shown.append(image)
            if shown.count == 2 { plain.fulfill() }
            if shown.count == 3 { full.fulfill() }
        }
        wait(for: [plain], timeout: 20)
        XCTAssertEqual(try shown[1]?.rgba(), try drawn(content, style))
        ready.set(.single(glyph))
        wait(for: [full], timeout: 20)
        XCTAssertEqual(try shown[2]?.rgba(), try drawn(content, style, glyph: glyph))
        XCTAssertNotEqual(try shown[2]?.rgba(), try shown[1]?.rgba())
        request?.cancel()
    }

    func testPatternIsAskedForAgainAfterALoadWithoutAPicture() throws {
        var asked = 0
        let images = UniqueGiftLoomImages { _ in asked += 1; return .complete() }
        let name = images.backdrop(UniqueGiftBackgroundContent(colors: content.colors, pattern: .fileId(502)), giftCenterY: 20, cornerRadius: 0)
        for width in [CGFloat(61), 62] { _ = try pictures(images, name, count: 2, size: CGSize(width: width, height: 40)) }
        XCTAssertEqual(asked, 2)
    }

    func testGlyphNameIsAnsweredOnceWithOrWithoutAPicture() throws {
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: .square(8)))
        for (signal, hasPicture) in [(Signal<UniqueGiftGlyph, NoError>.complete(), false), (.single(glyph), true)] {
            var answers: [Bool] = []
            let request = images(signal).loadImage("uniqueGiftGlyph:503", size: size, scale: 1) { image, _ in answers.append(image != nil) }
            drainMainQueue()
            drainMainQueue()
            XCTAssertEqual(answers, [hasPicture])
            request?.cancel()
        }
    }

    func testWaitersShareOneLoad() throws {
        let glyphs = UniqueGiftPatternGlyphs.shared, picture = Promise<() -> LoomPixelImage?>()
        var starts = 0, stops = 0
        let load: () -> Signal<UniqueGiftGlyph, NoError> = {
            Signal { subscriber in
                starts += 1
                let disposable = UniqueGiftPatternGlyphs.glyph(from: picture.get()).start(next: subscriber.putNext, completed: subscriber.putCompletion)
                return ActionDisposable { stops += 1; disposable.dispose() }
            }
        }
        let first = glyphs.glyph(fileId: 601, load: load).start(), second = glyphs.glyph(fileId: 601, load: load).start()
        XCTAssertEqual(starts, 1)
        first.dispose()
        drainMainQueue()
        XCTAssertEqual(stops, 0)
        second.dispose()
        drainMainQueue()
        XCTAssertEqual(stops, 1)

        let arrived = expectation(description: "glyph")
        arrived.expectedFulfillmentCount = 2
        var received: [UniqueGiftGlyph] = []
        let waiting = (0 ..< 2).map { _ in glyphs.glyph(fileId: 601, load: load).start(next: { received.append($0) }, completed: { arrived.fulfill() }) }
        let image = try LoomPixelImage.square(4)
        picture.set(.single({ nil }) |> then(.single({ image })))
        wait(for: [arrived], timeout: 20)
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(received.count, 2)
        XCTAssertTrue(received.first === received.last)
        XCTAssertTrue(glyphs.cachedGlyph(fileId: 601) === received.first)
        waiting.forEach { $0.dispose() }
        glyphs.removeAll()
        XCTAssertNil(glyphs.cachedGlyph(fileId: 601))
    }

    func testLoadWithoutAPictureFinishes() {
        let finished = expectation(description: "finished")
        finished.expectedFulfillmentCount = 2
        let glyphs = UniqueGiftPatternGlyphs.shared
        let waiting = (0 ..< 2).map { _ in glyphs.glyph(fileId: 602, load: { UniqueGiftPatternGlyphs.glyph(from: .complete()) }).start(next: { _ in XCTFail("glyph") }, completed: { finished.fulfill() }) }
        wait(for: [finished], timeout: 20)
        XCTAssertNil(glyphs.cachedGlyph(fileId: 602))
        waiting.forEach { $0.dispose() }
    }

    private func drainMainQueue() {
        let drained = expectation(description: "main queue")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 20)
    }
}
