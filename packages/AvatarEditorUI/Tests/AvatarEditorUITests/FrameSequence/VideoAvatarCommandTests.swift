import Foundation
import XCTest
@testable import AvatarEditorUI

private enum Argument: VideoAvatarArgument, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral, ExpressibleByNilLiteral {
    case number(Double)
    case flag(Bool)
    case fields([String: Argument])
    case null

    init(floatLiteral value: Double) { self = .number(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }
    init(booleanLiteral value: Bool) { self = .flag(value) }
    init(nilLiteral: ()) { self = .null }

    var asDouble: Double? {
        guard case let .number(value) = self else { return nil }
        return value
    }

    var asInt: Int? { asDouble.map { Int($0) } }

    var isTruthy: Bool {
        guard case let .flag(value) = self else { return false }
        return value
    }

    func field(_ name: String) -> Argument? {
        guard case let .fields(fields) = self else { return nil }
        return fields[name]
    }
}

final class VideoAvatarCommandTests: XCTestCase {
    private let square: Argument = .fields(["x": 10, "y": 20, "side": 150])
    private let view: Argument = .fields(["width": 300, "height": 200])

    private func command(_ name: String, _ args: [Argument]) -> VideoAvatarCommand? { VideoAvatarCommand(name, args: args) }

    private func crop() throws -> VideoAvatarCrop { try XCTUnwrap(VideoAvatarCrop(square, size: view)) }

    func testCropKeepsTheSquareAndTheViewItWasDrawnIn() throws {
        let crop = try crop()
        XCTAssertEqual(crop.rect, CGRect(x: 10, y: 20, width: 150, height: 150))
        XCTAssertEqual(crop.size, CGSize(width: 300, height: 200))
        let invalid: [Argument] = [.null, .fields([:]), .fields(["x": 0, "y": 0, "side": 0]), .fields(["x": .number(.nan), "y": 0, "side": 1]), .fields(["x": 0, "y": .number(.infinity), "side": 1])]
        for square in invalid { XCTAssertNil(VideoAvatarCrop(square, size: view)) }
        for size: Argument in [.fields(["width": 0, "height": 1]), .fields(["width": 1, "height": -1]), .fields(["width": 1])] { XCTAssertNil(VideoAvatarCrop(square, size: size)) }
    }

    func testEveryCommandIsReadFromItsArguments() throws {
        let crop = try crop(), trim = VideoAvatarTrim(start: 0.25, end: 0.75)
        XCTAssertEqual(command("playback", [0.25, 0.75, 0.5, true]), .playback(trim, position: 0.5, playing: true))
        XCTAssertEqual(command("thumbnails", [square, view, 9, 44]), .thumbnails(crop, count: 9, tile: 44))
        XCTAssertEqual(command("preview", [3, 0.5, square, view, 0.25, 0.75, 30, true]), .preview(request: 3, frame: 0.5, crop, trim, small: 30, animated: true))
        XCTAssertEqual(command("preview", [4, nil, square, view, 0.25, 0.75, 30, false]), .preview(request: 4, frame: nil, crop, trim, small: 30, animated: false))
        XCTAssertEqual(command("export", [5, square, view, 0.25, 0.75, nil]), .export(request: 5, crop, trim, frame: nil))
        XCTAssertEqual(command("stop", []), .stop)
    }

    func testIncompleteCommandsAreIgnored() {
        XCTAssertNil(command("playback", [0, 1, 0]))
        XCTAssertNil(command("playback", [0, nil, 0, true]))
        XCTAssertNil(command("thumbnails", [square, view, 0, 44]))
        XCTAssertNil(command("thumbnails", [square, view, 9, 0]))
        XCTAssertNil(command("thumbnails", [nil, view, 9, 44]))
        XCTAssertNil(command("preview", [1, 0.5, square, view, 0, 1, 0, true]))
        XCTAssertNil(command("preview", [1, 0.5, square, view, 0, 1, 30]))
        XCTAssertNil(command("export", [nil, square, view, 0, 1, nil]))
        XCTAssertNil(command("rewind", []))
    }

    func testPlayheadStaysInsideTheTrim() {
        let trim = VideoAvatarTrim(start: 0.2, end: 0.6)
        XCTAssertEqual(trim.playhead(at: 4, duration: 10), 0.4)
        XCTAssertEqual(trim.playhead(at: 1, duration: 10), 0.2)
        XCTAssertEqual(trim.playhead(at: 9, duration: 10), 0.6)
        XCTAssertNil(trim.playhead(at: .nan, duration: 10))
    }

    func testAPreviewThatDoesNotAnimateIsDoneAtOnce() {
        XCTAssertEqual(VideoAvatarPreviewReply.received(images: true, animated: true), [.ready(animated: true)])
        XCTAssertEqual(VideoAvatarPreviewReply.received(images: true, animated: false), [.ready(animated: false), .done(success: true)])
        XCTAssertEqual(VideoAvatarPreviewReply.received(images: false, animated: true), [.done(success: false)])
        XCTAssertEqual(VideoAvatarPreviewReply.ready(animated: true).event.name, "previewReady")
        XCTAssertEqual(VideoAvatarPreviewReply.done(success: true).event.name, "previewDone")
        XCTAssertFalse(VideoAvatarPreviewReply.done(success: false).event.flag)
    }

    func testOnlyTheLatestRequestOfEachKindCounts() throws {
        var requests = VideoAvatarRequests()
        XCTAssertFalse(requests.isLatest(0, .preview))
        let first = requests.begin(.preview), second = requests.begin(.preview), playback = requests.begin(.playback)
        XCTAssertFalse(requests.isLatest(first, .preview))
        XCTAssertTrue(requests.isLatest(second, .preview))
        XCTAssertTrue(requests.isLatest(playback, .playback))
        requests.stop()
        XCTAssertFalse(requests.isLatest(second, .preview))
        XCTAssertFalse(requests.isLatest(playback, .playback))
    }

    func testThumbnailsAreMadeAgainForANewCropOrAfterAStop() throws {
        var requests = VideoAvatarRequests()
        let crop = try crop(), other = try XCTUnwrap(VideoAvatarCrop(square, size: .fields(["width": 301, "height": 200])))
        XCTAssertTrue(requests.needsThumbnails(for: crop))
        let request = requests.beginThumbnails(for: crop)
        XCTAssertTrue(requests.isLatest(request, .thumbnails))
        XCTAssertFalse(requests.needsThumbnails(for: crop))
        XCTAssertTrue(requests.needsThumbnails(for: other))
        XCTAssertEqual([requests.nextRevision(), requests.nextRevision()], [1, 2])
        requests.stop()
        XCTAssertFalse(requests.isLatest(request, .thumbnails))
        XCTAssertTrue(requests.needsThumbnails(for: crop))
        XCTAssertEqual(requests.nextRevision(), 3)
    }

    func testImagesAreFoundByNameAndOnlyThumbnailsFadeIn() throws {
        let images = VideoAvatarImages(thumbnails: ["a", "b"], cover: "large", coverSmall: "small")
        let expected: [(String, String?, Bool)] = [("cover:7", "large", false), ("coverSmall:7", "small", false), ("thumb:1:4", "b", true), ("thumb:2:4", nil, true), ("thumb:x", nil, true), ("thumb", nil, true), ("player", nil, false)]
        for (name, image, animated) in expected {
            let found = try XCTUnwrap(images.image(named: "videoAvatar:" + name), name)
            XCTAssertEqual(found.image, image, name)
            XCTAssertEqual(found.animated, animated, name)
        }
        XCTAssertNil(images.image(named: "videoAvatar:"))
        XCTAssertTrue(VideoAvatarImages<String>.handles("videoAvatar:cover"))
        XCTAssertFalse(VideoAvatarImages<String>.handles("avatar:cover"))
    }
}
