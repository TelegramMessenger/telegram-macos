import AppKit
import XCTest
@testable import PrivateCallScreen

final class PeerCallActionTests: XCTestCase {
    func testActionImagesAreCachedPerType() {
        for type in PeerCallActionType.all {
            let first = peerCallActionImages(type)
            let second = peerCallActionImages(type)
            XCTAssertTrue(first.normal === second.normal, "\(type)")
            XCTAssertEqual(first.active != nil, [.mute, .screencast, .video].contains(type))
            if let active = first.active {
                XCTAssertEqual(active.width, first.normal.width)
                XCTAssertEqual(active.height, first.normal.height)
                XCTAssertFalse(active === first.normal)
            }
            XCTAssertTrue(first.active === second.active, "\(type)")
        }
    }

    func testDifferentTypesUseDifferentImages() {
        let images = PeerCallActionType.all.map { peerCallActionImages($0).normal }
        for i in 0 ..< images.count {
            for j in i + 1 ..< images.count {
                XCTAssertFalse(images[i] === images[j], "\(PeerCallActionType.all[i]) vs \(PeerCallActionType.all[j])")
            }
        }
    }

    func testEveryCallImageLoadsFromThePackageBundleByName() throws {
        for resource in PeerCallImageResource.allCases {
            let image = try XCTUnwrap(peerCallImage(resource.rawValue))
            XCTAssertGreaterThan(image.size.width, 0, resource.rawValue)
            XCTAssertGreaterThan(image.size.height, 0, resource.rawValue)
            XCTAssertNotNil(image.cgImage(forProposedRect: nil, context: nil, hints: nil), resource.rawValue)
        }
    }

    func testActionImageIsCircleSized() {
        for type in PeerCallActionType.all {
            let normal = peerCallActionImages(type).normal
            XCTAssertEqual(CGFloat(normal.width) / CGFloat(normal.height), 1, "\(type)")
            XCTAssertGreaterThanOrEqual(normal.width, 50, "\(type)")
        }
    }

    func testIdsAreUnique() {
        XCTAssertEqual(Set(PeerCallActionType.all.map { $0.id }).count, PeerCallActionType.all.count)
    }
}
