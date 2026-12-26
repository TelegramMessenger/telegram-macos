import Foundation
import ImageDecodeXPC
import XCTest

final class ImageDecodeSharedHelpersTests: XCTestCase {
    func testNeedsThumbnailAndScaledSize() {
        XCTAssertTrue(ImageDecodeLimits.needsThumbnail(width: 100, height: 100, requested: 4096, thumbnail: true))
        XCTAssertFalse(ImageDecodeLimits.needsThumbnail(width: 100, height: 100, requested: 100, thumbnail: false))
        XCTAssertTrue(ImageDecodeLimits.needsThumbnail(width: 101, height: 100, requested: 100, thumbnail: false))
        XCTAssertTrue(ImageDecodeLimits.needsThumbnail(width: 4096, height: 4097, requested: 8192, thumbnail: false))

        let unchanged = ImageDecodeLimits.scaledSize(width: 200, height: 100, maximum: 400)
        XCTAssertEqual(unchanged.width, 200)
        XCTAssertEqual(unchanged.height, 100)
        let halved = ImageDecodeLimits.scaledSize(width: 200, height: 100, maximum: 100)
        XCTAssertEqual(halved.width, 100)
        XCTAssertEqual(halved.height, 50)
        let sliver = ImageDecodeLimits.scaledSize(width: 1000, height: 1, maximum: 10)
        XCTAssertEqual(sliver.width, 10)
        XCTAssertEqual(sliver.height, 1)
    }

    func testReplyDescribedPixelsAndChannelSwap() {
        let clampedLow = ImageDecodeReply(width: 10, height: 20, orientation: 0)
        let clampedHigh = ImageDecodeReply(width: 10, height: 20, orientation: 99)
        XCTAssertEqual(clampedLow.orientation, 1)
        XCTAssertEqual(clampedHigh.orientation, 8)

        let base = ImageDecodeReply.described(type: "public.png", width: 32, height: 16, count: 3, orientation: 6)
        XCTAssertEqual(base.type, "public.png")
        XCTAssertEqual(base.count, 3)
        XCTAssertEqual(base.orientation, 6)
        XCTAssertEqual((base.properties["PixelWidth"] as? NSNumber)?.intValue, 32)
        XCTAssertEqual((base.properties["PixelHeight"] as? NSNumber)?.intValue, 16)
        XCTAssertEqual((base.properties["Orientation"] as? NSNumber)?.intValue, 6)

        let raw = Data([1, 2, 3, 4, 5, 6, 7, 8])
        let attached = base.withPixels(raw, width: 2, height: 1, opaque: true, preserveSourceColorSpace: true)
        XCTAssertEqual(attached.pixelWidth, 2)
        XCTAssertEqual(attached.pixelHeight, 1)
        XCTAssertEqual(attached.rowBytes, 8)
        XCTAssertEqual(attached.pixels, raw)
        XCTAssertTrue(attached.opaque)
        XCTAssertEqual(attached.namedColorSpace, ImageDecodeNamedColorSpace.sRGB.rawValue)

        let customRow = base.withPixels(raw, width: 1, height: 1, rowBytes: 8)
        XCTAssertEqual(customRow.rowBytes, 8)
        XCTAssertFalse(customRow.opaque)
        XCTAssertNil(customRow.namedColorSpace)

        let swapped = ImageDecodeReply.swapRedAndBlue(Data([10, 20, 30, 255, 1, 2, 3, 4, 99]))
        XCTAssertEqual(swapped, Data([30, 20, 10, 255, 3, 2, 1, 4, 99]))
    }

    func testOptionsValidationColorSpaceCacheAndFilteredProperties() throws {
        XCTAssertEqual(ImageDecodeOptions.validRGBA([0, 0.5, 1, 0.25])?.green, 0.5)
        XCTAssertNil(ImageDecodeOptions.validRGBA(nil))
        XCTAssertNil(ImageDecodeOptions.validRGBA([0, 0, 0]))
        XCTAssertNil(ImageDecodeOptions.validRGBA([-0.1, 0, 0, 1]))
        XCTAssertNil(ImageDecodeOptions.validRGBA([0, 0, 1.1, 1]))
        XCTAssertNil(ImageDecodeOptions.validRGBA([.nan, 0, 0, 1]))
        XCTAssertNil(ImageDecodeOptions.validRGBA([.infinity, 0, 0, 1]))

        let slot = try XCTUnwrap(ImageDecodeSVGSlot(pixels: Data(count: 16), width: 2, height: 2, pattern: false))
        var options = ImageDecodeOptions(maxPixelSize: 512, format: .pluginPNG)
        XCTAssertTrue(options.hasValidPluginImage(hasProfile: false))
        XCTAssertFalse(options.hasValidPluginImage(hasProfile: true))
        XCTAssertEqual(options.inputBytes(sourceBytes: 100, profileBytes: 24), 124)
        options.svgSlots = [slot]
        XCTAssertEqual(options.inputBytes(sourceBytes: 100, profileBytes: 0), 116)
        XCTAssertFalse(options.hasValidPluginImage(hasProfile: false))

        let plain = ImageDecodeRequest(Data([1]), options: ImageDecodeOptions())
        XCTAssertEqual(plain.validatedColorSpace(), .some(nil))
        var badProfile = plain
        badProfile.profile = Data([1, 2, 3])
        XCTAssertTrue(badProfile.validatedColorSpace() == nil)
        var badOptions = plain
        badOptions.options.maxPixelSize = 0
        XCTAssertTrue(badOptions.validatedColorSpace() == nil)
        let p3 = ImageDecodeColorSpace.displayP3.profile
        var good = plain
        good.profile = p3
        XCTAssertEqual(good.validatedColorSpace()??.profile, p3)
        XCTAssertEqual(ImageDecodeColorSpace.cached(iccData: p3)?.profile, p3)

        let input: [String: Any] = ["ok": NSNumber(value: 7), "name": "png", "skip": Data([1]), "list": [NSNumber(value: 1), "a", ["k": "v"]]]
        let filtered = try XCTUnwrap(ImageDecodeLimits.filteredProperties(input))
        XCTAssertEqual((filtered["ok"] as? NSNumber)?.intValue, 7)
        XCTAssertNil(filtered["skip"])
        XCTAssertEqual((filtered["list"] as? [Any])?.count, 3)
        XCTAssertNil(ImageDecodeLimits.filteredProperties(["bad": [Data([1])]]))
        XCTAssertNil(ImageDecodeLimits.filteredProperties(["bad": NSNumber(value: Double.nan)]))
    }
}
