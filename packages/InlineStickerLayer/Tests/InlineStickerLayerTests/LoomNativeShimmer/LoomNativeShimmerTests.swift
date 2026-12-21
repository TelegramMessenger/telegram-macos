import XCTest
import Cocoa
import LoomCore
@testable import InlineStickerLayer

final class LoomNativeShimmerTests: XCTestCase {
    private func field(_ value: Value?, _ name: String) -> Value? {
        guard case let .record(fields)? = value else { return nil }
        return fields[name]
    }

    func testShimmerLayerHandsTheSweepAreaToTheDocument() throws {
        let layer = StickerShimmer()
        let size = CGSize(width: 60, height: 40)
        layer.update(backgroundColor: nil, data: nil, size: size, imageSize: size)
        layer.updateAbsoluteRect(CGRect(x: 20, y: 0, width: 60, height: 40), within: CGSize(width: 200, height: 100))
        let host = try XCTUnwrap(layer.host)
        let shimmer = host.value(of: "shimmer")
        XCTAssertEqual(field(shimmer, "area")?.asList?.first?.asDouble, 200)
        XCTAssertEqual(field(shimmer, "at")?.asList?.first?.asDouble, 20)
        XCTAssertEqual(field(shimmer, "background")?.text, "")
        XCTAssertEqual(field(shimmer, "silhouette")?.text, "")
        XCTAssertEqual(host.layer.bounds.size, size)
        XCTAssertTrue(layer.layer === host.layer)
    }

    func testAGiftPlaceholderAsksTheDocumentForTheGiftSweep() throws {
        let layer = StickerShimmer()
        let size = CGSize(width: 72, height: 64)
        let thumbnail = Data([0, 128, 203, 40, 128, 203, 40, 168, 203, 0, 168])
        layer.update(backgroundColor: nil, data: thumbnail, size: size, imageSize: CGSize(width: 512, height: 512), gift: true)
        let host = try XCTUnwrap(layer.host)
        XCTAssertEqual(field(host.value(of: "shimmer"), "gift"), .bool(true))
        XCTAssertNotEqual(field(host.value(of: "shimmer"), "silhouette")?.text, "")
        XCTAssertEqual(host.layer.bounds.size, size)
        layer.update(backgroundColor: nil, data: nil, size: size, imageSize: size)
        XCTAssertEqual(field(host.value(of: "shimmer"), "gift"), .bool(false))
    }

    func testFadeOutKeepsThePlaceholderUntilTheDocumentSaysItIsGone() throws {
        let parent = CALayer()
        var placeholder: StickerShimmer? = StickerShimmer()
        let size = CGSize(width: 60, height: 40)
        placeholder?.update(backgroundColor: nil, data: nil, size: size, imageSize: size)
        placeholder?.place(in: parent, at: CGPoint(x: 5, y: 7))
        let host = try XCTUnwrap(placeholder?.host)
        XCTAssertTrue(host.layer.superlayer === parent)
        XCTAssertEqual(host.layer.frame, CGRect(x: 5, y: 7, width: 60, height: 40))
        weak var released = placeholder
        placeholder?.fadeOut()
        placeholder = nil
        XCTAssertNotNil(released)
        XCTAssertEqual(host.value(of: "leaving"), .bool(true))
        XCTAssertTrue(host.layer.superlayer === parent)
        let deadline = Date().addingTimeInterval(2)
        while host.layer.superlayer != nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertNil(host.layer.superlayer)
        XCTAssertNil(released)
    }

    func testShimmerLayerNamesANewSilhouetteOnlyWhenTheThumbnailChanges() throws {
        let layer = StickerShimmer()
        let size = CGSize(width: 40, height: 40)
        let thumbnail = Data([0, 128, 203, 40, 128, 203, 40, 168, 203, 0, 168])
        layer.update(backgroundColor: .white, data: thumbnail, size: size, imageSize: size)
        let first = field(try XCTUnwrap(layer.host).value(of: "shimmer"), "silhouette")?.text
        layer.update(backgroundColor: .white, data: thumbnail, size: size, imageSize: size, cornerRadius: 10)
        XCTAssertEqual(field(layer.host?.value(of: "shimmer"), "silhouette")?.text, first)
        XCTAssertEqual(field(layer.host?.value(of: "shimmer"), "radius")?.asDouble, 10)
        layer.update(backgroundColor: .white, data: Data([1, 2, 3]), size: size, imageSize: size)
        XCTAssertNotEqual(field(layer.host?.value(of: "shimmer"), "silhouette")?.text, first)
        XCTAssertEqual(field(layer.host?.value(of: "shimmer"), "background")?.text, "#FFFFFFFF")
    }
}
