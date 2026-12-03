import AppKit
import XCTest
import DocumentXPC
import DocumentServer

struct MediaId: Equatable { let namespace: Int32; let id: Int64 }
struct PeerId {}
protocol Media: AnyObject {}
protocol EngineCustomMedia: Media {}
final class MemoryBuffer {
    let data: Data
    init(data: Data) { self.data = data }
    func makeData() -> Data { data }
}
final class PostboxEncoder {
    var values: [String: Any] = [:]
    func encodeString(_ value: String, forKey key: String) { values[key] = value }
    func encodeBytes(_ value: MemoryBuffer, forKey key: String) { values[key] = value }
    func encodeInt32(_ value: Int32, forKey key: String) { values[key] = value }
    func encodeInt64(_ value: Int64, forKey key: String) { values[key] = value }
}
final class PostboxDecoder {
    let values: [String: Any]
    init(_ encoder: PostboxEncoder) { values = encoder.values }
    func decodeStringForKey(_ key: String, orElse value: String) -> String { values[key] as? String ?? value }
    func decodeBytesForKey(_ key: String) -> MemoryBuffer? { values[key] as? MemoryBuffer }
    func decodeInt32ForKey(_ key: String, orElse value: Int32) -> Int32 { values[key] as? Int32 ?? value }
    func decodeInt64ForKey(_ key: String, orElse value: Int64) -> Int64 { values[key] as? Int64 ?? value }
}
var decoderFactory: ((PostboxDecoder) -> Media)?
func declareEncodable(_ type: Any.Type, f: @escaping (PostboxDecoder) -> Media) { decoderFactory = f }

__MATH_TYPES__

__MEDIA__

final class FormulaMediaTests: XCTestCase {
    @available(macOS 12.0, *)
    func testMediaRetainsThemeAndFontSizeAfterCoding() throws {
        let prepared = try XCTUnwrap(DocumentParser.importPreparedMarkdown(data: Data("A \\(x_2\\) formula".utf8)))
        let raster = try XCTUnwrap(prepared.formulas.first?.raster)
        let media = InstantPageFormulaMedia(id: .init(namespace: 1, id: 42), latex: "x_2", raster: raster)
        InstantPageFormulaMedia.register()
        let encoder = PostboxEncoder()
        media.encode(encoder)
        let restored = try XCTUnwrap(decoderFactory?(PostboxDecoder(encoder)) as? InstantPageFormulaMedia)
        XCTAssertEqual(restored.id, media.id)
        for mode in [InstantPageMathMode.inline, .block] {
            let light = try XCTUnwrap(restored.attachment(fontSize: 16, textColor: .black, mode: mode))
            let dark = try XCTUnwrap(restored.attachment(fontSize: 24, textColor: .white, mode: mode))
            XCTAssertEqual(dark.rendered.size.width / light.rendered.size.width, 1.5, accuracy: 0.0001)
            XCTAssertEqual(dark.fontSize, 24 * 1.12)
            XCTAssertEqual(light.textColor, .black)
            XCTAssertEqual(dark.textColor, .white)
            XCTAssertGreaterThan(dark.rendered.descent, light.rendered.descent)
        }
    }
    func testInvalidStoredRasterNeverInvokesSourceParser() {
        let encoder = PostboxEncoder()
        encoder.encodeString("\\invalid{", forKey: "latex")
        encoder.encodeBytes(MemoryBuffer(data: Data("untrusted".utf8)), forKey: "raster")
        let media = InstantPageFormulaMedia(decoder: PostboxDecoder(encoder))
        XCTAssertNil(media.attachment(fontSize: 16, textColor: .black, mode: .inline))
        XCTAssertEqual(media.latex, "\\invalid{")
    }
}
