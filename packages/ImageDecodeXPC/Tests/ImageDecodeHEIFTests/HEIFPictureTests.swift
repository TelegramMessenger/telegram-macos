import Foundation
import ImageDecodeHEIF
import XCTest

func heifSample(_ name: String) throws -> [UInt8] {
    [UInt8](try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Samples/" + name)))
}

final class HEIFPictureTests: XCTestCase {
    private struct Shown: Equatable {
        var type = "public.heic"
        var width = 96
        var height = 64
        var orientation = 1
        var hasAlpha = false
    }

    private func shown(_ bytes: [UInt8]) -> Shown? {
        HEIFPicture(bytes).map { Shown(type: $0.type, width: $0.width, height: $0.height, orientation: $0.orientation, hasAlpha: $0.hasAlpha) }
    }

    func testPhotosMadeByImageIOReportWhatImageIOReports() throws {
        let expected: [(String, Shown)] = [
            ("odd.heic", Shown(width: 101, height: 67)),
            ("p3-turned.heic", Shown(orientation: 6)),
            ("alpha.heic", Shown(hasAlpha: true)),
            ("alpha-large.heic", Shown(width: 1200, height: 900, hasAlpha: true)),
            ("mp12.heic", Shown(width: 4032, height: 3024, orientation: 6)),
            ("mp48.heic", Shown(width: 8064, height: 6048)),
            ("plain.avif", Shown(type: "public.avif")),
            ("alpha.avif", Shown(type: "public.avif", hasAlpha: true)),
        ]
        for (name, picture) in expected {
            XCTAssertEqual(shown(try heifSample(name)), picture, name)
        }
        var plain = try heifSample("odd.heic")
        for at in stride(from: 8, to: Int(plain[3]), by: 4) where at != 12 { plain.replaceSubrange(at ..< at + 4, with: Array("mif1".utf8)) }
        XCTAssertEqual(shown(plain), Shown(type: "public.heif", width: 101, height: 67))
    }

    func testACutFileIsRefused() throws {
        let bytes = try heifSample("alpha-large.heic")
        for length in 0 ..< bytes.count / 2 { XCTAssertNil(shown(Array(bytes.prefix(length)))) }
    }

    func testDamagedPhotosThatAreStillReadKeepTheirLimits() throws {
        let photos = try ["alpha-large.heic", "alpha.heic", "p3-turned.heic", "alpha.avif"].map(heifSample)
        var state: UInt64 = 0x9e37_79b9_7f4a_7c15, read = 0
        func random(_ below: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(below))
        }
        for round in 0 ..< 1000 {
            var bytes = photos[round % photos.count]
            for _ in 0 ... random(3) { bytes[random(bytes.count)] = UInt8(random(256)) }
            guard let picture = HEIFPicture(bytes) else { continue }
            read += 1
            XCTAssertTrue(picture.width > 0 && picture.height > 0 && picture.width * picture.height <= 100_000_000 && (1 ... 8).contains(picture.orientation))
        }
        XCTAssertGreaterThan(read, 500)
    }
}
