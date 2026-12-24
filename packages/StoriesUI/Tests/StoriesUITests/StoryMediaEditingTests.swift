import Foundation
import LoomAppKit
import PlatformServices
import XCTest
@testable import StoriesUI

final class StoryMediaEditingTests: XCTestCase {
    private func makeTestImage(top: PlatformColor, bottom: PlatformColor, size: CGSize) throws -> PlatformImage {
        let gradient = Platform.current.pictures.linearGradient((top, bottom), from: CGPoint(x: 0, y: size.height), to: CGPoint(x: size.width, y: 0))
        return try XCTUnwrap(Platform.current.pictures.renderer(managesColor: true).image(gradient, in: CGRect(origin: .zero, size: size)))
    }

    func testMediaRangeIntersection() {
        let a = PlatformMediaRange(start: 2, duration: 8)
        let b = PlatformMediaRange(start: 5, end: 12)
        let overlap = a.intersection(b)
        XCTAssertEqual(overlap.start, 5, accuracy: 1e-9)
        XCTAssertEqual(overlap.duration, 5, accuracy: 1e-9)
        XCTAssertEqual(overlap.end, 10, accuracy: 1e-9)

        let disjoint = PlatformMediaRange(start: 20, duration: 4)
        XCTAssertEqual(a.intersection(disjoint).duration, 0, accuracy: 1e-9)
    }

    func testPhotoAndBlurredPreviewRenderingWithPlatformImage() throws {
        StoriesTestTheme.install()
        let size = CGSize(width: 270, height: 480)
        let source = try makeTestImage(
            top: PlatformColor(red: 0.9, green: 0.95, blue: 1, alpha: 1),
            bottom: PlatformColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1),
            size: size
        )
        var adjustments = StoryCreationDrafts.Adjustments()
        adjustments.enhance = 0.2
        adjustments.link = StoryCreationLink(url: "https://telegram.org", title: "Telegram")
        let rendered = try XCTUnwrap(StoryCreationRendering.photo(source, adjustments: adjustments))
        XCTAssertEqual(rendered.width, 270)
        XCTAssertEqual(rendered.height, 480)

        let blurred = try XCTUnwrap(StoryCreationRendering.blurredPreview(source))
        XCTAssertGreaterThan(blurred.width, 0)
        XCTAssertGreaterThan(blurred.height, 0)
    }

    func testStillVideoWriteInspectFrameAndThumbnails() throws {
        let editing = try XCTUnwrap(Platform.current.mediaEditing)
        let size = CGSize(width: 128, height: 128)
        let image = try makeTestImage(
            top: PlatformColor(red: 0.2, green: 0.6, blue: 0.95, alpha: 1),
            bottom: PlatformColor(red: 0.1, green: 0.2, blue: 0.4, alpha: 1),
            size: size
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("story-media-test-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }

        let wrote = expectation(description: "writeStillVideo")
        var writeOk = false
        let token = editing.writeStillVideo(image: image, size: size, duration: 1.0, fps: 15, to: url) { ok in
            writeOk = ok
            wrote.fulfill()
        }
        wait(for: [wrote], timeout: 10)
        token.cancel()
        XCTAssertTrue(writeOk)

        let info = try XCTUnwrap(editing.inspect(url: url))
        XCTAssertTrue(info.hasVideo)
        XCTAssertFalse(info.hasAudio)
        XCTAssertGreaterThan(info.duration, 0.5)
        XCTAssertEqual(info.orientedSize.width, 128, accuracy: 1)
        XCTAssertEqual(info.orientedSize.height, 128, accuracy: 1)

        let frame = try XCTUnwrap(editing.frame(of: .url(url), at: 0.1, maximumSize: size, tolerance: 0.1))
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertGreaterThan(frame.height, 0)

        let thumbsReady = expectation(description: "generateThumbnails")
        thumbsReady.expectedFulfillmentCount = 2
        var thumbCount = 0
        let lock = NSLock()
        let thumbCancel = editing.generateThumbnails(of: .url(url), size: CGSize(width: 64, height: 64), times: [0.0, 0.5]) { _, _, img in
            lock.lock()
            if img != nil { thumbCount += 1 }
            lock.unlock()
            thumbsReady.fulfill()
        }
        wait(for: [thumbsReady], timeout: 10)
        thumbCancel.cancel()
        XCTAssertEqual(thumbCount, 2)

        let player = try XCTUnwrap(Platform.current.makeMediaPlayer())
        player.load(.url(url))
        player.isMuted = true
        XCTAssertTrue(player.isMuted)
        player.volume = 0.5
        XCTAssertEqual(player.volume, 0.5, accuracy: 1e-4)
        player.pause()
        XCTAssertFalse(player.isPlaying)
        player.clear()
    }
}
