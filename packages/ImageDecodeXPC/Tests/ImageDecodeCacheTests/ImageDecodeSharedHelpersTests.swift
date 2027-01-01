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

    func testEveryFlagAndBothColorsSurviveARequest() throws {
        let flags: [WritableKeyPath<ImageDecodeOptions, Bool>] = [\.thumbnail, \.transform, \.incremental, \.probeOnly, \.opaque, \.gifSession, \.webPSession, \.preserveSourceColorSpace, \.preserveSourceBitDepth]
        for flag in flags {
            var options = ImageDecodeOptions(thumbnail: false, transform: false)
            options[keyPath: flag] = true
            (options.backgroundRGBA, options.foregroundRGBA) = ([0, 0.25, 0.5, 1], [1, 0.5, 0.25, 0])
            let read = try XCTUnwrap(ImageDecodeRequest(ImageDecodeRequest(Data([1]), options: options, restrictsFormats: false).message))
            XCTAssertEqual(read.options, options)
            XCTAssertFalse(read.restrictsFormats)
        }
    }

    func testThePropertyFilterKeepsEveryLimitInBothModes() {
        func fields(_ count: Int, _ value: Any) -> [String: Any] { Dictionary(uniqueKeysWithValues: (0 ..< count).map { ("\($0)", value) }) }
        func nested(_ depth: Int) -> Any { (0 ..< depth).reduce(1 as Any) { value, _ in ["n": value] } }
        func text(_ count: Int) -> String { String(repeating: "x", count: count) }
        let full = [String](repeating: text(1024), count: 255)
        let cases: [(fits: [String: Any], exceeds: [String: Any])] = [
            (["a": nested(5)], ["a": nested(6)]), (["a": fields(128, 1)], ["a": fields(129, 1)]), (["a": [Int](repeating: 1, count: 256)], ["a": [Int](repeating: 1, count: 257)]),
            ([text(256): 1], [text(257): 1]), (["a": text(1024)], ["a": text(1025)]), (fields(16, [Int](repeating: 1, count: 255)), fields(17, [Int](repeating: 1, count: 255))),
            (["a": full, "b": text(1022)], ["a": full, "b": text(1023)]), (["a": 1.5], ["a": Double.nan]),
        ]
        for (index, (fits, exceeds)) in cases.enumerated() {
            for skips in [false, true] { XCTAssertEqual(ImageDecodeLimits.filteredProperties(fits, skippingInvalidProperties: skips)?.count, fits.count, "\(index)") }
            XCTAssertNil(ImageDecodeLimits.filteredProperties(exceeds), "\(index)")
            XCTAssertEqual(ImageDecodeLimits.filteredProperties(exceeds, skippingInvalidProperties: true)?.count, exceeds.count - 1, "\(index)")
        }
        XCTAssertNil(ImageDecodeLimits.filteredProperties(fields(129, 1), skippingInvalidProperties: true))
        let mostlyBad = fields(100, full + [Double.nan]).merging((0 ..< 20).map { ("good\($0)", 1) }) { bad, _ in bad }
        XCTAssertEqual(ImageDecodeLimits.filteredProperties(mostlyBad, skippingInvalidProperties: true)?.count, 20)
    }
}
