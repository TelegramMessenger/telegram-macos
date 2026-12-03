import AppKit
import XCTest
import LoomCore
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnRichTests: XCTestCase {
    private func image() throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(bitmap.makeImage())
    }

    private func fields(_ value: Value) throws -> [String: Value] {
        guard case let .record(record) = value else {
            XCTFail("not a record")
            return [:]
        }
        return record.dictionary
    }

    func testRichFamiliesParseAndAreOnByDefault() {
        XCTAssertTrue(ChatLoomBubbleFamilies.all.isSuperset(of: .rich))
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "markup,poll"), [.markup, .poll])
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "rich"), .rich)
        XCTAssertTrue(ChatLoomBubbleFamilies.rich.list.contains("webpage"))
        XCTAssertTrue(ChatLoomBubbleFamilies.rich.isDisjoint(with: [.gradient, .links, .entities, .groups, .headers, .reactions, .status]))
    }

    func testUniformRectEncodesOneContinuousRadius() throws {
        let element = ChatLoomDrawnElement.rect("mk0_0", CGRect(x: 10, y: 20, width: 98, height: 34), color: .red, radius: .cornerRadius)
        let value = try fields(element.value(imageName: nil, key: 7))
        XCTAssertEqual(value["k"], .string("r"))
        XCTAssertEqual(value["u"], .bool(false))
        XCTAssertEqual(value["cv"], .bool(true))
        XCTAssertEqual(value["r"], .double(5))
        XCTAssertEqual(value["x"], .double(10))
        XCTAssertEqual(value["w"], .double(98))
        XCTAssertNil(value["t"])
        XCTAssertNil(value["tl"])
        XCTAssertEqual(value["bw"], .double(0))
    }

    func testOuterMarkupCornerEncodesUnevenRadii() throws {
        var element = ChatLoomDrawnElement.rect("mk1_0", CGRect(x: 0, y: 0, width: 50, height: 34), color: .gray, radius: 5)
        element.corners = .init(5, 5, 12, 5)
        element.material = NSColor.black.withAlphaComponent(0.25)
        let value = try fields(element.value(imageName: nil, key: 1))
        XCTAssertEqual(value["u"], .bool(true))
        XCTAssertEqual(value["cv"], .bool(false))
        XCTAssertEqual(value["r"], .double(0))
        XCTAssertEqual(value["bl"], .double(12))
        XCTAssertEqual(value["br"], .double(5))
        XCTAssertNotEqual(value["t"], .null)
    }

    func testValuesConsumeImageNamesInOrderAndKeyMediaSources() throws {
        let picture = try image()
        let elements: [ChatLoomDrawnElement] = [
            .image("a", picture, CGRect(x: 0, y: 0, width: 4, height: 4)),
            .source("avatar", "chatrichavatar:x", CGRect(x: 0, y: 0, width: 40, height: 40)),
            .media("video", kind: "wp", argument: "v1", CGRect(x: 0, y: 0, width: 100, height: 60)),
            .image("b", picture, CGRect(x: 0, y: 0, width: 4, height: 4))
        ]
        XCTAssertEqual(elements.flatMap(\.images).count, 2)
        let names = ["n0", "n1", "img-a", "img-b"]
        guard case let .list(values) = ChatLoomDrawnElement.values(elements, names: names[2...], key: 42) else {
            return XCTFail("not a list")
        }
        XCTAssertEqual(try values.map { try fields($0)["n"] }, [.string("img-a"), .string("chatrichavatar:x"), .string("chatrich:42:wp:v1"), .string("img-b")])
    }

    func testInvalidElementsAreRejected() {
        var element = ChatLoomDrawnElement.rect("x", CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1), color: .red)
        XCTAssertFalse(element.valid)
        element.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertTrue(element.valid)
        XCTAssertFalse(ChatLoomDrawnElement(kind: .media, id: "m", frame: .zero).valid)
        XCTAssertFalse(ChatLoomDrawnElement(kind: .image, id: "i", frame: .zero).valid)
    }

    func testGeneratedImagesReuseNamesAndStayBounded() throws {
        let picture = try image()
        let name = ChatLoomDrawnGeneratedImages.name(picture)
        XCTAssertTrue(ChatLoomDrawnGeneratedImages.handles(name))
        XCTAssertEqual(ChatLoomDrawnGeneratedImages.name(picture), name)
        XCTAssertTrue(ChatLoomDrawnGeneratedImages.image(name) === picture)
        for _ in 0 ... ChatLoomDrawnGeneratedImages.limit {
            _ = ChatLoomDrawnGeneratedImages.name(try image())
        }
        XCTAssertNil(ChatLoomDrawnGeneratedImages.image(name))
        let element = ChatLoomDrawnGeneratedImages.element("g", picture, CGRect(x: 0, y: 0, width: 4, height: 4))
        XCTAssertTrue(element.images.isEmpty)
        XCTAssertNotNil(element.name)
    }
}
