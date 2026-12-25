import Foundation
import InputView
import PlatformServices
import XCTest
@testable import StoryCreation

final class StoryCreationRulesTests: XCTestCase {
    func testAVideoIsCutToAMinuteAndNeverEmpty() {
        XCTAssertEqual(StoryCreationRendering.videoRange(duration: 90, start: 5, end: 80), 5 ... 65)
        XCTAssertEqual(StoryCreationRendering.videoRange(duration: 10, start: nil, end: nil), 0 ... 10)
        XCTAssertEqual(StoryCreationRendering.videoRange(duration: .infinity, start: 3, end: 4), 0 ... 0)
        let late = StoryCreationRendering.videoRange(duration: 10, start: 20, end: 30)
        XCTAssertEqual(late.lowerBound, 9.99, accuracy: 1e-9)
        XCTAssertEqual(late.upperBound, 10, accuracy: 1e-9)
    }

    func testTheCropStaysInsideThePhoto() {
        let size = CGSize(width: 1600, height: 900)
        let start = StoryCreationRendering.reframedCrop(in: size, zoom: 1, offset: .zero, translation: CGPoint(x: 50, y: 50), scale: 9, anchor: .zero)
        XCTAssertEqual(start.zoom, 4)
        let crop = StoryCreationRendering.cropRect(in: size, zoom: start.zoom, offset: start.offset)
        XCTAssertEqual(crop.origin, .zero)
        XCTAssertEqual(crop.width / crop.height, 9.0 / 16.0, accuracy: 1e-9)
        let whole = StoryCreationRendering.cropRect(in: size, zoom: 1, offset: .zero, fitsLandscape: true)
        XCTAssertEqual(whole.width, 1600)
        XCTAssertLessThan(whole.minY, 0)
    }

    func testTheZoomOfARecordingStartsWhereItsPartStarts() {
        var zoom = StoryCaptureZoom(factor: 1, at: 10)
        XCTAssertFalse(zoom.needsRendering)
        zoom.record(2, at: 11)
        zoom.record(9, at: 13)
        zoom.record(3, at: 12)
        XCTAssertEqual([9, 10.5, 11, 12.9, 20].map(zoom.factor), [1, 1, 2, 2, 4])
        let part = zoom.starting(at: 12)
        XCTAssertEqual([0, 0.9, 1].map(part.factor), [2, 2, 4])
        XCTAssertTrue(part.needsRendering)
    }

    func testTheTwoCamerasSwapAtTheirTimes() {
        let video = StoryDualCameraVideo(mainZoom: .init(), insetZoom: .init(), swaps: [0, 4])
        XCTAssertTrue(video.transition(at: 1).swapped)
        XCTAssertEqual(video.transition(at: 1).elapsed, StoryDualCameraMotion.duration)
        XCTAssertFalse(video.transition(at: 4.25).swapped)
        XCTAssertEqual(video.transition(at: 4.25).elapsed, 0.25)
        XCTAssertEqual(StoryDualCameraMotion.progress(-1), 0)
        XCTAssertEqual(StoryDualCameraMotion.progress(9), 1)
    }

    func testADraftComesBackAsItWasLeft() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appendingPathComponent("photo.jpg")
        try Data([1, 2, 3]).write(to: photo)
        var adjustments = StoryCreationDrafts.Adjustments()
        adjustments.zoom = 2
        adjustments.offset = CGPoint(x: 0.1, y: -0.2)
        adjustments.captionState = Updated_ChatTextInputState(string: "Hello", attributes: [.bold(0 ..< 5)])
        adjustments.link = StoryCreationLink(url: "https://telegram.org", title: "Telegram")
        var colors = StoryCreationColorSettings()
        colors.values["contrast"] = 0.5
        colors.setTint(.init(color: 0xff0000, intensity: 0.75), for: .highlights)
        colors.blur = .init(mode: .linear, intensity: 0.3)
        adjustments.colors = colors
        let drafts = StoryCreationDrafts(accountPath: folder.path)
        try drafts.save([(StoryDraftFile(photo), adjustments, nil, nil, nil, nil)])

        let draft = try XCTUnwrap(StoryCreationDrafts(accountPath: folder.path).list().first)
        XCTAssertEqual(try Data(contentsOf: drafts.file(draft).url), Data([1, 2, 3]))
        XCTAssertEqual(draft.adjustments.zoom, 2)
        XCTAssertEqual(draft.adjustments.offset, CGPoint(x: 0.1, y: -0.2))
        XCTAssertEqual(draft.adjustments.captionState, adjustments.captionState)
        XCTAssertEqual(draft.adjustments.link?.title, "Telegram")
        XCTAssertEqual(draft.adjustments.colors?.values, ["contrast": 0.5])
        XCTAssertEqual(draft.adjustments.colors?.tint(.highlights).color, 0xff0000)
        XCTAssertEqual(draft.adjustments.colors?.blur?.mode, .linear)
        drafts.remove(draft)
        XCTAssertTrue(drafts.list().isEmpty)
    }

    func testDraftKeepsCaptionFormattingAndLinks() throws {
        var adjustments = StoryCreationDrafts.Adjustments()
        adjustments.captionState = Updated_ChatTextInputState(string: "Read this",
            attributes: [.bold(0 ..< 4), .url(5 ..< 9, "https://telegram.org")])
        let data = try JSONEncoder().encode(adjustments)
        let restored = try JSONDecoder().decode(StoryCreationDrafts.Adjustments.self, from: data)
        XCTAssertEqual(restored.captionState.string, "Read this")
        XCTAssertEqual(restored.captionState.attributes, [.bold(0 ..< 4), .url(5 ..< 9, "https://telegram.org")])
        var plain = adjustments
        plain.captionAttributes = nil
        let old = try JSONDecoder().decode(StoryCreationDrafts.Adjustments.self, from: JSONEncoder().encode(plain))
        XCTAssertEqual(old.captionState, Updated_ChatTextInputState(string: "Read this"))
    }
}
