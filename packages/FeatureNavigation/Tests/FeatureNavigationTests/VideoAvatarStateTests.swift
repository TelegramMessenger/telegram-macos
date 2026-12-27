import XCTest
@testable import FeatureNavigation

final class VideoAvatarStateTests: XCTestCase {
    func testCompletedThumbnailIsOptIn() {
        let states: [VideoAvatarState] = [.start(thumb: "first"), .progress(0.5), .complete(thumb: "last", video: "movie", keyFrame: 1), .error]
        XCTAssertEqual(states.map { $0.thumbnailPath(includeCompleted: false) }, ["first", nil, nil, nil])
        XCTAssertEqual(states.map { $0.thumbnailPath(includeCompleted: true) }, ["first", nil, "last", nil])
    }
}
