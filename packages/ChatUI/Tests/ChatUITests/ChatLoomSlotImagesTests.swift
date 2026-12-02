import CoreGraphics
import XCTest
import LoomCore
@testable import ChatUI

final class ChatLoomSlotImagesTests: XCTestCase {
    private func makeImage(width: Int = 4, height: Int = 4) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo)!
        return context.makeImage()!
    }

    func testImageMapUniquePrefixesLookupAndKeep() {
        let first = ChatLoomImageMap(prefix: "slotTest", unique: true)
        let second = ChatLoomImageMap(prefix: "slotTest", unique: true)
        let iconA = makeImage(width: 4, height: 4)
        let iconB = makeImage(width: 6, height: 6)

        XCTAssertEqual(first.name("icon", nil), "")
        let keyA = first.name("icon", iconA)
        let keyB = first.name("badge", iconB)
        let keyOther = second.name("icon", iconA)

        XCTAssertTrue(first.handles(keyA))
        XCTAssertTrue(first.handles(keyB))
        XCTAssertFalse(first.handles(keyOther))
        XCTAssertTrue(second.handles(keyOther))
        XCTAssertNotEqual(keyA, keyOther)

        var loaded: CGImage?
        var animated = true
        let request = first.loadImage(keyA, size: CGSize(width: 4, height: 4), scale: 1) { image, isAnimated in
            loaded = image
            animated = isAnimated
        }
        XCTAssertNil(request)
        XCTAssertTrue(loaded === iconA)
        XCTAssertFalse(animated)

        first.keep([keyB])
        var pruned: CGImage? = iconA
        _ = first.loadImage(keyA, size: .zero, scale: 1) { image, _ in pruned = image }
        XCTAssertNil(pruned)

        var retained: CGImage?
        _ = first.loadImage(keyB, size: .zero, scale: 1) { image, _ in retained = image }
        XCTAssertTrue(retained === iconB)
    }

    func testImageMapFixedPrefixAndReplaceSlotEvictsOnlySameSlot() {
        let map = ChatLoomImageMap(prefix: "chatRecPanel")
        let icon1 = makeImage(width: 4, height: 4)
        let icon2 = makeImage(width: 5, height: 5)
        let chevron = makeImage(width: 3, height: 3)

        XCTAssertEqual(map.replaceSlot("icon", nil), .string(""))
        guard let key1 = map.replaceSlot("icon", icon1).asString,
              let chevronKey = map.replaceSlot("chevron", chevron).asString else {
            return XCTFail("expected string keys")
        }
        XCTAssertTrue(key1.hasPrefix("chatRecPanel:icon:"))
        XCTAssertTrue(map.handles(key1))
        XCTAssertFalse(map.handles("other:icon:1"))

        guard let key2 = map.replaceSlot("icon", icon2).asString else {
            return XCTFail("expected string key")
        }
        XCTAssertNotEqual(key1, key2)
        XCTAssertNil(map.images[key1])
        XCTAssertTrue(map.images[key2] === icon2)
        XCTAssertTrue(map.images[chevronKey] === chevron)
    }

    func testSingleImageUniqueFixedAndExactMatching() {
        let uniqueA = ChatLoomSingleImage(prefix: "chatRecRound", unique: true)
        let uniqueB = ChatLoomSingleImage(prefix: "chatRecRound", unique: true)
        let icon = makeImage(width: 8, height: 8)
        uniqueA.image = icon

        XCTAssertNotEqual(uniqueA.prefix, uniqueB.prefix)
        let keyA = uniqueA.identityKey(for: icon)
        XCTAssertEqual(uniqueA.identityKey(for: nil), "")
        XCTAssertTrue(uniqueA.handles(keyA))
        XCTAssertFalse(uniqueB.handles(keyA))

        var loaded: CGImage?
        let req = uniqueA.loadImage(keyA, size: .zero, scale: 1) { image, animated in
            loaded = image
            XCTAssertFalse(animated)
        }
        XCTAssertNil(req)
        XCTAssertTrue(loaded === icon)

        let fixed = ChatLoomSingleImage(prefix: "chatTrim:")
        XCTAssertTrue(fixed.handles("chatTrim:123"))
        XCTAssertFalse(fixed.handles("chatTrim"))

        let exact = ChatLoomSingleImage(exact: "chatPaidStars:star")
        XCTAssertTrue(exact.handles("chatPaidStars:star"))
        XCTAssertFalse(exact.handles("chatPaidStars:star:2"))
    }

    func testRecordingRoundRecordFormatsPrefixIdentityKeyAndNilImage() {
        let icon = makeImage(width: 8, height: 8)
        let withIcon = ChatInputRecordingRoundLoomHost.record(
            prefix: "chatRecRound.9:",
            image: icon,
            size: NSSize(width: 30, height: 30),
            glassSize: nil,
            glass: true
        )
        if case let .record(fields) = withIcon {
            let expected = "chatRecRound.9:\(UInt(bitPattern: ObjectIdentifier(icon).hashValue))"
            XCTAssertEqual(fields["icon"], .string(expected))
            XCTAssertEqual(fields["glass"], .bool(true))
        } else {
            XCTFail("expected record")
        }

        let withoutIcon = ChatInputRecordingRoundLoomHost.record(
            prefix: "chatRecRound.9:",
            image: nil,
            size: NSSize(width: 30, height: 30),
            glassSize: nil,
            glass: false
        )
        if case let .record(fields) = withoutIcon {
            XCTAssertEqual(fields["icon"], .string(""))
            XCTAssertEqual(fields["glass"], .bool(false))
        } else {
            XCTFail("expected record")
        }
    }
}
