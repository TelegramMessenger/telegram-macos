import Foundation
import XCTest
@testable import PlatformServices

final class PlatformPictureDefaultsTests: XCTestCase {
    private let platform: PlatformServicing = BarePlatform()

    private func picture(_ width: Int, _ height: Int, format: PlatformPixelFormat = .rgba8, padding: Int = 0, offset: Int = 0,
                         space: PlatformColorSpace = .sRGB, rgba: (Int) -> [UInt8] = { [UInt8($0 % 251), UInt8($0 % 83), 117, 255] }) throws -> PlatformPixelBuffer {
        var data = Data(count: offset)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let value = rgba(y * width + x)
                switch format {
                case .rgba8: data.append(contentsOf: value)
                case .bgra8: data.append(contentsOf: [value[2], value[1], value[0], value[3]])
                case .rgba16, .rgba16Float: data.append(contentsOf: value.flatMap { [7, $0] })
                }
            }
            data.append(Data(count: padding))
        }
        let layout = PlatformPixelLayout(width: width, height: height, bytesPerRow: width * format.bytesPerPixel + padding, offset: offset, format: format, colorSpace: space)
        return try XCTUnwrap(PlatformPixelBuffer(data: data, layout: layout))
    }

    private func files(_ source: AnyObject, on platform: PlatformServicing) -> [Data?] {
        [platform.pngData(source), platform.tiffData(source), platform.jpegData(source, quality: 0.8),
         platform.jpegData(source, quality: 0.8, preservingColorProfile: false), platform.jpegData(source, quality: 0.8, preservingColorProfile: true),
         platform.jpegData(source, quality: 0.8, maximumPixelSize: 16), platform.imageData(source, typeIdentifier: "public.png"),
         platform.imageData(source, typeIdentifier: "public.jpeg"), platform.imageData(source, typeIdentifier: "public.tiff")]
    }

    private func size(ofJPEG file: Data?, frameMarker: UInt8 = 192) throws -> [Int] {
        let bytes = try XCTUnwrap(file)
        let frame = try XCTUnwrap(bytes.range(of: Data([255, frameMarker, 0, 17, 8])))
        let sides = [UInt8](bytes[frame.upperBound ..< frame.upperBound + 4])
        return [Int(sides[2]) << 8 | Int(sides[3]), Int(sides[0]) << 8 | Int(sides[1])]
    }

    func testAPlatformWithoutPictureMembersConvertsADecodedPicture() throws {
        for (width, height) in [(1, 1), (1, 70), (70, 1), (301, 113)] {
            let source = try picture(width, height, rgba: { $0 % 2 == 0 ? [60, 40, 20, 128] : [0, 0, 0, 0] })
            XCTAssertEqual(platform.image(source), source.image)
            let png = try XCTUnwrap(platform.pngData(source))
            XCTAssertEqual(png.prefix(4), Data([137, 80, 78, 71]))
            XCTAssertEqual([UInt8](png[16 ..< 24]), [0, 0, UInt8(width >> 8), UInt8(width & 255), 0, 0, UInt8(height >> 8), UInt8(height & 255)])
            XCTAssertEqual(try size(ofJPEG: platform.jpegData(source, quality: 0.8), frameMarker: 194), [width, height])
            XCTAssertEqual(try XCTUnwrap(platform.tiffData(source)).suffix(source.data.count), source.data)
            XCTAssertEqual(platform.imageData(source, typeIdentifier: "public.png"), png)
            XCTAssertEqual(platform.imageData(source, typeIdentifier: "public.tiff"), platform.tiffData(source))
            XCTAssertEqual(platform.imageData(source, typeIdentifier: "public.jpeg"), platform.jpegData(source, quality: 0.9, preservingColorProfile: true))
            XCTAssertNil(platform.imageData(source, typeIdentifier: "public.heic"))
        }
    }

    func testEveryByteFormatGivesTheSameFiles() throws {
        let color: (Int) -> [UInt8] = { [UInt8($0 % 97), UInt8($0 % 89), UInt8($0 % 83), UInt8(128 + $0 % 128)] }
        let expected = files(try picture(33, 17, rgba: color), on: platform)
        XCTAssertFalse(expected.contains(nil))
        XCTAssertEqual(files(try picture(33, 17, format: .bgra8, padding: 12, offset: 8, rgba: color), on: platform), expected)
        XCTAssertEqual(files(try picture(33, 17, format: .rgba16, rgba: color), on: platform), expected)
        let float = try picture(33, 17, format: .rgba16Float, rgba: color)
        XCTAssertNotNil(platform.image(float))
        XCTAssertEqual(files(float, on: platform), [Data?](repeating: nil, count: 9))
        XCTAssertNil(platform.averageColor(of: float, in: .sRGB))
    }

    func testMaximumPixelSizeLimitsTheLongerSideAndNeverEnlarges() throws {
        for (width, height, limit, expected) in [(301, 113, 90, [90, 34]), (113, 301, 90, [34, 90]), (301, 113, 301, [301, 113]), (301, 113, 5000, [301, 113]), (70, 1, 7, [7, 1])] {
            XCTAssertEqual(try size(ofJPEG: platform.jpegData(try picture(width, height), quality: 0.6, maximumPixelSize: limit)), expected)
        }
        let source = try picture(3, 2)
        XCTAssertNil(platform.jpegData(source, quality: 0.6, maximumPixelSize: 0))
        XCTAssertNil(platform.jpegData(try picture(4097, 4096, rgba: { _ in [255, 255, 255, 255] }), quality: 0.6, maximumPixelSize: 90))
    }

    func testQualityChangesTheSizeAndMustBeAFraction() throws {
        let source = try picture(64, 64, rgba: { [UInt8($0 * 37 % 256), UInt8($0 * 11 % 256), UInt8($0 * 101 % 256), 255] })
        XCTAssertLessThan(try XCTUnwrap(platform.jpegData(source, quality: 0.1)).count, try XCTUnwrap(platform.jpegData(source, quality: 1)).count)
        for quality: Float in [-0.1, 1.1, .nan] {
            XCTAssertNil(platform.jpegData(source, quality: quality))
            XCTAssertNil(platform.jpegData(source, quality: quality, preservingColorProfile: true))
            XCTAssertNil(platform.jpegData(source, quality: Double(quality), maximumPixelSize: 10))
        }
    }

    func testAverageColorIsTakenInTheAskedColorSpace() throws {
        let source = try picture(2, 1, rgba: { $0 == 0 ? [200, 100, 50, 255] : [0, 0, 0, 0] })
        XCTAssertEqual(platform.averageColor(of: source, in: .sRGB), PlatformColor(red: 100.0 / 255, green: 50.0 / 255, blue: 25.0 / 255))
        let wide = try XCTUnwrap(source.image.pixels?.converted(to: .displayP3)).premultipliedRGBA
        let expected = (0 ..< 3).map { CGFloat((Int(wide[$0]) + Int(wide[$0 + 4]) + 1) / 2) / 255 } + [1]
        XCTAssertEqual(platform.averageColor(of: source, in: .displayP3), PlatformColor(space: .displayP3, components: expected))
        XCTAssertNotEqual(expected, [100.0 / 255, 50.0 / 255, 25.0 / 255, 1])
        XCTAssertNil(platform.averageColor(of: source, in: .named("unknown")))
    }

    func testOtherObjectsAndEncodedBytesGiveNothing() throws {
        let file = try XCTUnwrap(platform.pngData(try picture(3, 2)))
        for source in [NSObject(), "picture" as NSString, file as NSData] as [AnyObject] {
            XCTAssertNil(platform.image(source))
            XCTAssertEqual(files(source, on: platform), [Data?](repeating: nil, count: 9))
            XCTAssertNil(platform.averageColor(of: source, in: .sRGB))
        }
    }

    func testAPictureTypeCanHandOverItsPixels() throws {
        let buffer = try picture(33, 17)
        let source = OwnPicture(buffer.image)
        XCTAssertEqual(platform.image(source), buffer.image)
        XCTAssertEqual(files(source, on: platform), files(buffer, on: platform))
        XCTAssertEqual(platform.averageColor(of: source, in: .sRGB), platform.averageColor(of: buffer, in: .sRGB))
        XCTAssertNotNil(platform.pictures.picture(ofNative: source))
    }

    func testAPlatformKeepsItsOwnVersion() throws {
        let own: PlatformServicing = OwnEncoderPlatform(), source = try picture(3, 2)
        XCTAssertEqual(own.imageData(source, typeIdentifier: "public.png"), Data([1]))
        XCTAssertEqual(own.jpegData(source, quality: 0.5), Data([2]))
        XCTAssertEqual(own.jpegData(source, quality: 0.5, preservingColorProfile: false), Data([2]))
        XCTAssertEqual(own.jpegData(source, quality: 0.5, preservingColorProfile: true), platform.jpegData(source, quality: 0.5, preservingColorProfile: true))
        XCTAssertEqual(own.tiffData(source), platform.tiffData(source))
    }
}

private final class OwnPicture: PlatformImageSource {
    let platformImage: PlatformImage

    init(_ platformImage: PlatformImage) { self.platformImage = platformImage }
}

protocol ForwardingPlatform: PlatformServicing {
    var base: PlatformServicing { get }
}

extension ForwardingPlatform {
    var workspace: PlatformWorkspace { base.workspace }
    var accessibility: PlatformAccessibility { base.accessibility }
    var pasteboard: PlatformPasteboard { base.pasteboard }
    var screens: PlatformScreens { base.screens }
    var cursor: PlatformCursor { base.cursor }
    var haptics: PlatformHaptics { base.haptics }
    var sounds: PlatformSounds { base.sounds }
    var notifications: PlatformNotifications { base.notifications }
    var mapSnapshots: PlatformMapSnapshots { base.mapSnapshots }
    var filePanels: PlatformFilePanels { base.filePanels }
    var sharing: PlatformSharing { base.sharing }
    var mediaControls: PlatformMediaControls { base.mediaControls }
    var capturePermissions: PlatformCapturePermissions { base.capturePermissions }
    var location: PlatformLocation { base.location }
    var userVerification: PlatformUserVerification { base.userVerification }
    var application: PlatformApplication { base.application }
    var input: PlatformInput { base.input }
    var glass: PlatformGlassFactory { base.glass }
    var fonts: PlatformFonts { base.fonts }
    var formulaFonts: PlatformFormulaFonts { base.formulaFonts }
    var compositor: PlatformCompositor { base.compositor }
    func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
}

private final class BarePlatform: ForwardingPlatform {
    let base = Platform.headless()
}

private final class OwnEncoderPlatform: ForwardingPlatform {
    let base = Platform.headless()

    func pngData(_ nativeImage: AnyObject) -> Data? { Data([1]) }
    func jpegData(_ nativeImage: AnyObject, quality: Float) -> Data? { Data([2]) }
}
