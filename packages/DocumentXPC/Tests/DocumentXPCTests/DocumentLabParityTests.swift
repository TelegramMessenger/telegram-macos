import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

func signature(_ text: NSAttributedString?) -> [String]? {
    guard let text else { return nil }
    var result = [text.string]
    text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
        let traits = (attributes[.font] as? NSFont)?.fontDescriptor.symbolicTraits.rawValue ?? 0
        let link = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String ?? ""
        let inline: UInt
        if #available(macOS 12.0, *) {
            inline = (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? InlinePresentationIntent)?.rawValue ?? (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? NSNumber)?.uintValue ?? 0
        } else {
            inline = (attributes[NSAttributedString.Key("NSInlinePresentationIntent")] as? NSNumber)?.uintValue ?? 0
        }
        result.append("\(range.location):\(range.length):\(traits):\(link):\(inline)")
    }
    return result
}

@available(macOS 12.0, *)
final class DocumentLabParityTests: XCTestCase {
    func testSignedLabSignatureComparesNativeAndWireInlineStyles() throws {
        let bytes = Data("# Heading\n\n**bold** *italic* [link](https://example.org)\n\n> quote\n\n".utf8)
        let baseline = try NSAttributedString(markdown: bytes, options: .init())
        let isolated = try XCTUnwrap(DocumentParser.importMarkdown(data: bytes, sanitized: true)?.makeAttributedString(baseURL: nil))
        XCTAssertEqual(signature(baseline), signature(isolated))
        let corrupted = NSMutableAttributedString(attributedString: isolated)
        corrupted.removeAttribute(NSAttributedString.Key("NSInlinePresentationIntent"), range: NSRange(location: 0, length: corrupted.length))
        XCTAssertNotEqual(signature(baseline), signature(corrupted))
    }

    func testSignedLabSVGFixtureMatchesOriginalOpaqueMaskPixels() throws {
        let bytes = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"64\" height=\"64\"><rect width=\"64\" height=\"64\" fill=\"red\"/><circle cx=\"32\" cy=\"32\" r=\"20\" fill=\"blue\"/></svg>".utf8)
        let value = try XCTUnwrap(DocumentParser.wallpaperSVG(.init(data: bytes, size: CGSize(width: 64, height: 64), pattern: nil, render: true)))
        let image = try XCTUnwrap(value.image?.makeImage())
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 64)
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let actual = Data(bytes: context.data!, count: image.width * image.height * 4)
        let expected = Data(Array(repeating: [UInt8](arrayLiteral: 0, 0, 0, 255), count: 64 * 64).joined())
        XCTAssertEqual(actual, expected)
    }
}
