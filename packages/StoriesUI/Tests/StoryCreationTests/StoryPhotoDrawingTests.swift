import Foundation
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import StoryCreation

final class StoryPhotoDrawingTests: XCTestCase {
    private func picture(_ size: CGSize, _ color: (CGFloat, CGFloat, CGFloat)) throws -> PlatformImage {
        let fill = Platform.current.pictures.color(PlatformColor(red: color.0, green: color.1, blue: color.2))
        return try XCTUnwrap(Platform.current.pictures.renderer(managesColor: true).image(fill, in: CGRect(origin: .zero, size: size)))
    }

    private func pixel(_ image: PlatformImage, _ x: Int, _ y: Int) throws -> [Int] {
        let bytes = try XCTUnwrap(image.pixels(width: image.width, height: image.height, colorSpace: .sRGB)).premultipliedRGBA
        let start = bytes.startIndex + (y * image.width + x) * 4
        return bytes[start ..< start + 3].map(Int.init)
    }

    private final class Edits: StoryCanvasEdits {
        let hasAnimation = true, mediaAreas: [MediaArea] = []
        var made: [LoomHostedArtwork] = []
        func forPosting() -> any StoryCanvasEdits { self }
        func archive() throws -> Data { Data() }
        func renderPhoto(_ image: LoomPixelImage) -> LoomPixelImage { image }
        func videoOverlay(size _: CGSize) -> ((Double) -> LoomPixelImage?)? { nil }
        func animatedPhotoFrames(_: LoomPixelImage) -> ((Double) -> LoomPixelImage?)? { nil }
        func renderAnimatedPhoto(_: LoomPixelImage) -> Signal<URL?, NoError> { .single(nil) }
        func animatedPhoto(_: LoomPixelImage) -> LoomHostedArtwork { made.append(LoomHostedArtwork()); return made[made.count - 1] }
    }

    func testAnAnimatedPhotoIsMadeAnewOnlyForAnotherPictureAndRestsWithItsStage() throws {
        let photo = try picture(CGSize(width: 32, height: 32), (0.2, 0.4, 0.8)), edits = Edits(), animation = StoryPhotoPreviewAnimation()
        animation.show(photo, canvas: edits)
        XCTAssertTrue(edits.made.isEmpty)
        for shown in [true, false, true] {
            for playable in [true, false, true] {
                (animation.isShown, animation.isPlayable) = (shown, playable)
                XCTAssertEqual(edits.made.map(\.isPlayable), [shown && playable])
                XCTAssertEqual(animation.layer.isHidden, !shown)
            }
        }
        animation.show(photo, canvas: edits)
        animation.isShown = false
        XCTAssertEqual(edits.made.count, 1)
        animation.isShown = true
        XCTAssertEqual(edits.made.count, 2)
        XCTAssertEqual(animation.layer.sublayers?.count, 1)
        animation.show(nil, canvas: nil)
        XCTAssertEqual(animation.layer.sublayers?.count ?? 0, 0)
    }

    func testAPhotoLosesItsColourWithoutSaturation() throws {
        let photo = try picture(CGSize(width: 90, height: 160), (0.8, 0.3, 0.2))
        let plain = try pixel(XCTUnwrap(StoryCreationRendering.photo(photo, adjustments: .init())), 45, 80)
        XCTAssertGreaterThan(plain[0] - plain[2], 100)
        var adjustments = StoryCreationDrafts.Adjustments()
        adjustments.colors = StoryCreationColorSettings()
        adjustments.colors?.values["saturation"] = -1
        let grey = try pixel(XCTUnwrap(StoryCreationRendering.photo(photo, adjustments: adjustments)), 45, 80)
        XCTAssertLessThanOrEqual(try XCTUnwrap(grey.max()) - XCTUnwrap(grey.min()), 2)
    }

    func testAWidePhotoIsShownWholeOnItsOwnColours() throws {
        let photo = try picture(CGSize(width: 320, height: 180), (0.1, 0.4, 0.9))
        XCTAssertNil(StoryCreationFraming.forImport(try picture(CGSize(width: 90, height: 160), (1, 1, 1))))
        var adjustments = StoryCreationDrafts.Adjustments()
        adjustments.framing = try XCTUnwrap(StoryCreationFraming.forImport(photo))
        let story = try XCTUnwrap(StoryCreationRendering.photo(photo, adjustments: adjustments))
        XCTAssertEqual(story.width, 320)
        XCTAssertEqual(Double(story.height), 320 * 16 / 9, accuracy: 1)
        let middle = try pixel(story, 160, story.height / 2)
        for y in [4, story.height - 5] {
            for (above, photo) in zip(try pixel(story, 160, y), middle) { XCTAssertEqual(above, photo, accuracy: 3) }
        }
    }

    func testTheHistogramCountsEveryPixelOnce() throws {
        let bins = try XCTUnwrap(StoryImageHistograms.bins(of: picture(CGSize(width: 64, height: 64), (1, 0, 0))))
        XCTAssertEqual(bins.map { $0.reduce(0, +) }, Array(repeating: 64 * 64, count: 4))
        XCTAssertEqual(bins[1][47], 64 * 64)
        XCTAssertEqual(bins[2][0], 64 * 64)
        XCTAssertEqual(bins[3][0], 64 * 64)
    }

    func testAnExportedVideoKeepsItsCover() throws {
        let cover = try picture(CGSize(width: 90, height: 160), (0.8, 0.3, 0.2))
        let area = StoryCreationLink(url: "https://telegram.org", title: "Telegram").area
        let file = StoryDraftFile.temporary("mp4")
        let media = try XCTUnwrap(StoryCreationRendering.exportedVideo(file, cover: cover, coverTime: 1.5, size: CGSize(width: 720, height: 1280), duration: 4, areas: [area]))
        XCTAssertEqual([media.preview.width, media.preview.height], [90, 160])
        XCTAssertEqual([media.dimensions.width, media.dimensions.height], [720, 1280])
        XCTAssertEqual(media.mediaAreas, [area])
        guard case let .video(video, duration, coverTime) = media.content else { return XCTFail("no video") }
        XCTAssertTrue(video === file)
        XCTAssertEqual(duration, 4)
        XCTAssertEqual(coverTime, 1.5)
    }

    func testACollageHasThePhotoOfEveryTileInItsPlace() throws {
        let photos = [try picture(CGSize(width: 40, height: 30), (0.2, 0.8, 0.4)), try picture(CGSize(width: 20, height: 50), (1, 0, 0))]
        let tiles = photos.map { StoryCollageTile(file: .temporary("jpg"), poster: $0) }
        let collage = StoryPhotoCollage(rows: [1, 1])
        XCTAssertNil(collage.artwork([tiles[0]]))
        let artwork = try XCTUnwrap(collage.artwork(tiles))
        XCTAssertEqual(artwork.images.mapValues { [$0.width, $0.height] }, ["0": [40, 30], "1": [20, 50]])
        guard case let .list(placed)? = artwork.state["tiles"] else { return XCTFail("no tiles") }
        let frames = placed.map { tile -> [Double?] in
            guard case let .record(fields) = tile else { return [] }
            return ["x", "y", "w", "h"].map { fields[$0]?.asDouble }
        }
        XCTAssertEqual(frames, [[0, 0, 1080, 960], [0, 960, 1080, 960]])
    }
}
