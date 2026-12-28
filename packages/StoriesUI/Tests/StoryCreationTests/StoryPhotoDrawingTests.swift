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

    func testTheMovingPreviewUsesASmallCopyAndTheSameCrop() throws {
        let photo = try picture(CGSize(width: 3024, height: 4032), (0.8, 0.3, 0.2))
        let small = try XCTUnwrap(StoryCreationRendering.smallCopy(of: photo, width: 720, fitsLandscape: false))
        XCTAssertEqual([small.width, small.height], [960, 1280])
        XCTAssertNil(StoryCreationRendering.smallCopy(of: small, width: 720, fitsLandscape: false))
        for zoom in [1.0, 1.3] {
            var adjustments = StoryCreationDrafts.Adjustments(zoom: zoom)
            adjustments.offset = CGPoint(x: 0.1, y: 0)
            let whole = try XCTUnwrap(StoryCreationRendering.photo(photo, adjustments: adjustments))
            let moving = try XCTUnwrap(StoryCreationRendering.photo(small, adjustments: adjustments))
            XCTAssertEqual(Double(moving.width) / Double(moving.height), Double(whole.width) / Double(whole.height), accuracy: 0.01)
        }
    }

    func testOnlyTheLastPreviewIsDrawnWholeAndNothingIsDrawnOnTheMainThread() throws {
        let image = try picture(CGSize(width: 9, height: 16), (1, 0, 0)), drawing = StoryPreviewDrawing(pause: 0.01)
        let lock = NSLock(), gate = DispatchSemaphore(value: 0)
        var drawn: [(step: Int, whole: Bool)] = [], shown: [(step: Int, whole: Bool)] = [], onMain = false
        let done = expectation(description: "the whole picture is shown")
        for step in 1 ... 20 {
            drawing.update(draw: { whole in
                if step == 1 { gate.wait() }
                lock.withLock { drawn.append((step, whole)); onMain = onMain || Thread.isMainThread }
                return .init(base: nil, image: image, isWhole: whole)
            }, show: { shown.append((step, $0.isWhole)); if $0.isWhole { done.fulfill() } })
        }
        gate.signal()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(drawn.map(\.step), [1, 20, 20])
        XCTAssertEqual(shown.map(\.step), [1, 20, 20])
        XCTAssertEqual(shown.map(\.whole), [false, false, true])
        XCTAssertFalse(onMain)
    }

    func testALateWholePictureDoesNotReplaceANewerStepOrAClosedEditor() throws {
        let image = try picture(CGSize(width: 9, height: 16), (1, 0, 0))
        for closes in [false, true] {
            let drawing = StoryPreviewDrawing(pause: 0), started = expectation(description: "the whole picture of the first step is drawn")
            let gate = DispatchSemaphore(value: 0), finished = expectation(description: "everything is drawn")
            var shown: [String] = []
            drawing.update(draw: { whole in
                if whole { started.fulfill(); gate.wait() }
                return .init(base: nil, image: image, isWhole: whole)
            }, show: { shown.append($0.isWhole ? "first whole" : "first") })
            wait(for: [started], timeout: 5)
            if closes {
                drawing.cancel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { finished.fulfill() }
            } else {
                drawing.update(draw: { .init(base: nil, image: image, isWhole: $0) }, show: {
                    shown.append($0.isWhole ? "second whole" : "second")
                    if $0.isWhole { finished.fulfill() } else { gate.signal() }
                })
            }
            if closes { gate.signal() }
            wait(for: [finished], timeout: 5)
            XCTAssertEqual(shown, closes ? ["first"] : ["first", "second", "second whole"])
        }
    }

    func testTheMovingPreviewLooksLikeTheWholePicture() throws {
        let size = CGSize(width: 2268, height: 4032), colors = (PlatformColor(red: 0.8, green: 0.5, blue: 0.3), PlatformColor(red: 0.2, green: 0.3, blue: 0.6))
        let gradient = storyPictures.radialGradient(colors, center: CGPoint(x: 1134, y: 2016), radii: (200, 2000))
        let photo = try XCTUnwrap(storyPictures.renderer(managesColor: true).image(gradient, in: CGRect(origin: .zero, size: size)))
        let small = try XCTUnwrap(StoryCreationRendering.smallCopy(of: photo, width: 720, fitsLandscape: false))
        var adjustments = StoryCreationDrafts.Adjustments()
        adjustments.colors = StoryCreationColorSettings()
        adjustments.colors?.values = ["vignette": 0.8, "grain": 1, "contrast": 0.3]
        adjustments.colors?.blur = .init(mode: .radial, intensity: 0.5)
        let whole = try XCTUnwrap(StoryCreationRendering.photo(photo, adjustments: adjustments))
        let moving = try XCTUnwrap(StoryCreationRendering.photo(small, adjustments: adjustments, grainStrength: Double(small.width) / Double(photo.width)))
        XCTAssertEqual([moving.width, moving.height, whole.width, whole.height], [720, 1280, 1080, 1920])
        func bytes(_ image: PlatformImage, _ width: Int, _ height: Int) throws -> [UInt8] {
            Array(try XCTUnwrap(image.pixels(width: width, height: height, colorSpace: .sRGB)).premultipliedRGBA)
        }
        let difference = zip(try bytes(whole, 54, 96), try bytes(moving, 54, 96)).map { abs(Int($0) - Int($1)) }
        XCTAssertLessThanOrEqual(try XCTUnwrap(difference.max()), 6)
        func roughness(_ image: PlatformImage) throws -> Double {
            let pixels = try bytes(image, image.width, image.height)
            let steps = stride(from: 0, to: pixels.count - 4, by: 4 * 97).map { abs(Int(pixels[$0 + 1]) - Int(pixels[$0 + 5])) }
            return Double(steps.reduce(0, +)) / Double(steps.count)
        }
        let ratio = try roughness(moving) / roughness(whole)
        print("grain of the moving preview / whole picture:", ratio)
        XCTAssertGreaterThan(ratio, 0.6)
        XCTAssertLessThan(ratio, 1.6)
    }

    func testTheSmallCopyFollowsTheShownSize() {
        XCTAssertEqual([200, 382.5, 764.2, 2000].map(StorySmallPhoto.width(shownWidth:)), [720, 720, 765, 1080])
    }

    func testLettingGoShowsTheWholePictureWithoutAPause() throws {
        let image = try picture(CGSize(width: 9, height: 16), (1, 0, 0)), drawing = StoryPreviewDrawing(pause: 600)
        let done = expectation(description: "the whole picture is shown")
        drawing.update(draw: { .init(base: nil, image: image, isWhole: $0) }, show: { if $0.isWhole { done.fulfill() } })
        drawing.finish()
        wait(for: [done], timeout: 5)
    }

    func testACancelledPreviewIsNotShown() throws {
        let image = try picture(CGSize(width: 9, height: 16), (1, 0, 0)), drawing = StoryPreviewDrawing(pause: 0)
        var shown: [String] = []
        drawing.update(draw: { _ in .init(base: nil, image: image) }, show: { _ in shown.append("old") })
        drawing.cancel()
        let done = expectation(description: "the next picture is shown")
        drawing.update(draw: { _ in .init(base: nil, image: image) }, show: { _ in shown.append("new"); done.fulfill() })
        wait(for: [done], timeout: 5)
        XCTAssertEqual(shown, ["new"])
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
