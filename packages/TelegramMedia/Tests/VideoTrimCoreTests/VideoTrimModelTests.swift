import XCTest
@testable import VideoTrimCore

final class VideoTrimModelTests: XCTestCase {
    private func model(position: Double = 0) -> VideoTrimModel {
        var model = VideoTrimModel()
        model.width = 400
        model.update(duration: 10, trimStart: 0, trimEnd: 10, position: position)
        return model
    }

    func testTheRustAnswersAreReadIntoTheModel() throws {
        var model = self.model(position: 5)
        XCTAssertEqual(model.x(for: 5), 200, accuracy: 0.0001)
        XCTAssertEqual(model.value(for: 200), 5, accuracy: 0.0001)
        XCTAssertEqual(model.thumbnailRequest(displaySize: CGSize(width: 1920, height: 1080), scale: 2)?.pixels, CGSize(width: 144, height: 80))
        XCTAssertEqual(model.playhead().frame, CGRect(x: 199, y: 0, width: 2, height: 48))
        XCTAssertEqual(model.layout.rightHandle, CGRect(x: 382, y: 4, width: 24, height: 40))
        XCTAssertEqual(model.layout.color, VideoTrimModel.defaultColor)
        XCTAssertTrue(VideoTrimModel.framePath(width: 400, height: 40).hasPrefix("M9 0 H391"))
        XCTAssertEqual(VideoTrimModel.mappedRun(at: 1, until: 10, offset: 3, trim: 1...5), VideoTrimModel.MappedRun(start: 1, end: 5, delay: 2))
        XCTAssertEqual(model.press(x: 6), [.beginTrimming])
        XCTAssertEqual(model.drag, .left(value: 0))
        XCTAssertEqual(model.move(dx: 37.6), [.trim(start: 1, end: 10, isRight: false)])
        XCTAssertEqual(model.release(x: 44), [.endTrimming])
        XCTAssertNil(model.drag)
    }
}
