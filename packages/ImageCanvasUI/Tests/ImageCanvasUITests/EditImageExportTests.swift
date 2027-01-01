import LoomApp; import PhotoEditing
@testable import ImageCanvasUI
import XCTest

final class EditImageExportTests: XCTestCase {
    #if os(macOS)
    private func image(space: CFString) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: space)), isFloat = CGColorSpaceUsesExtendedRange(space)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | (isFloat ? CGBitmapInfo.byteOrder16Little.rawValue | CGBitmapInfo.floatComponents.rawValue : 0)
        let context = try XCTUnwrap(CGContext(data: nil, width: 24, height: 12, bitsPerComponent: isFloat ? 16 : 8, bytesPerRow: 0, space: space, bitmapInfo: info))
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 24, height: 12))
        return try XCTUnwrap(context.makeImage())
    }

    func testExportKeepsJPEGForStandardImagesAndTIFFForFloatImages() throws {
        for (space, fileExtension, isFloat) in [(CGColorSpace.displayP3, "jpeg", false), (CGColorSpace.extendedSRGB, "tiff", true)] {
            let url = try XCTUnwrap(editImageExportToTemp(image(space: space)))
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertEqual(url.pathExtension, fileExtension)
            let exported = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url))?.cgImage)
            XCTAssertEqual([exported.width, exported.height], [24, 12])
            XCTAssertEqual(exported.bitmapInfo.contains(.floatComponents), isFloat)
        }
    }
    #endif

    func testExportWritesAJPEGOfThePhotosSize() throws {
        let url = try XCTUnwrap(editImageExportToTemp(canvasBitmap(24, 12)))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.pathExtension, "jpeg")
        let saved = [UInt8](try Data(contentsOf: url))
        XCTAssertEqual(Array(saved.prefix(2)), [0xff, 0xd8])
        let frame = try XCTUnwrap(saved.indices.dropLast(9).first { saved[$0] == 0xff && [0xc0, 0xc2].contains(saved[$0 + 1]) })
        XCTAssertEqual(Array(saved[frame + 5 ..< frame + 9]), [0, 12, 0, 24])
    }

    func testAnExportedPartHasThePixelsOfTheSharedCut() throws {
        let width = 5, height = 3
        let source = (0 ..< UInt8(width * height)).flatMap { (index: UInt8) -> [UInt8] in [index * 16, 255 - index * 16, index * 8, 255] }
        let photo = try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(source)))?.cgImage)
        for turn in [nil, .right, .down, .left] as [PhotoCut.Turn?] {
            for isMirrored in [false, true] {
                for crop in [nil, CGRect(x: 1, y: 0, width: 2, height: 3)] {
                    let name = "\(String(describing: turn)) \(isMirrored) \(String(describing: crop))"
                    let cut = try XCTUnwrap(PhotoCut(width: width, height: height, turn: turn, isMirrored: isMirrored, crop: crop), name)
                    let edit = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), orientation: turn, isHorizontalFlipped: isMirrored)
                    let drawn = PlatformImage(try XCTUnwrap(edit.composed(photo, crop: crop), name))
                    XCTAssertEqual([drawn.width, drawn.height], [cut.columns, cut.rows], name)
                    let pixels = [UInt8](try XCTUnwrap(drawn.pixels, name).premultipliedRGBA), left = Int(crop?.minX ?? 0), top = Int(crop?.minY ?? 0)
                    var expected: [UInt8] = []
                    for row in top ..< top + cut.rows {
                        for shown in left ..< left + cut.columns {
                            let column = isMirrored ? Int(cut.fullSize.width) - 1 - shown : shown
                            let (x, y) = switch turn { case nil: (column, row); case .right?: (width - 1 - row, column); case .down?: (width - 1 - column, height - 1 - row); case .left?: (row, height - 1 - column) }
                            expected += source[(y * width + x) * 4 ..< (y * width + x + 1) * 4]
                        }
                    }
                    XCTAssertEqual(pixels.count, expected.count, name)
                    for (value, wanted) in zip(pixels, expected) { XCTAssertEqual(Int(value), Int(wanted), accuracy: 1, name) }
                }
            }
        }
    }

    private func pixels(_ contents: [EditImageCanvasEntity.Content], on photo: LoomPixelImage) -> Data? {
        let entities = contents.enumerated().map { EditImageCanvasEntity(id: Int64($0), content: $1, position: CGPoint(x: 90, y: 60 + 100 * $0), referenceSize: photo.size) }
        return EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), entities: entities).composed(photo).flatMap { PlatformImage($0).pixels?.premultipliedRGBA }
    }

    private func text(_ string: String) -> EditImageCanvasEntity.Content {
        .text(.init(string: string, style: .filled, font: .sanFrancisco, alignment: .center, color: .white, fontSize: 0.1, width: 0.5))
    }

    func testAPhotoWithATextIsTheSameOnTwoQueuesAtOnce() throws {
        try skipWithoutCanvasPainter()
        let photo = try canvasBitmap(180, 320, opaque: true, [([0.2, 0.5, 0.8], CGRect(x: 0, y: 0, width: 180, height: 320))])
        let lock = NSLock(), done = expectation(description: "both queues are done"), draw = { (step: Int) in self.pixels([self.text("Text \(step)")], on: photo) }
        var drawn: [(step: Int, picture: Data?)] = []
        done.expectedFulfillmentCount = 2
        for name in ["moving", "resting"] {
            DispatchQueue(label: name).async {
                for step in 0 ..< 20 { let picture = draw(step); lock.withLock { drawn.append((step, picture)) } }
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 60)
        let expected = (0 ..< 20).map(draw), plain = pixels([], on: photo)
        XCTAssertFalse(expected.contains(nil) || expected.contains(plain))
        XCTAssertEqual(drawn.count, 40)
        for (step, picture) in drawn { XCTAssertEqual(picture, expected[step], "\(step)") }
    }

    func testATextAShapeAndAStickerAreInAPhotoExportedInTheBackground() throws {
        try skipWithoutCanvasPainter()
        let photo = try canvasBitmap(180, 320, opaque: true), green = try canvasBitmap(20, 20, [([0, 1, 0], CGRect(x: 0, y: 0, width: 20, height: 20))]), side = CGSize(width: 60, height: 60)
        let shape = EditImageCanvasEntity.Content.shape(.init(type: .star, drawType: .fill, color: .white, lineWidth: 0.1, size: side))
        let sticker = EditImageCanvasEntity.Content.sticker(.init(image: green, baseSize: side)), shown = [[], [text("Text")], [shape], [sticker], [text("Text"), shape, sticker]]
        let done = expectation(description: "drawn in the background")
        var background: [Data?] = []
        DispatchQueue.global().async { background = shown.map { self.pixels($0, on: photo) }; done.fulfill() }
        wait(for: [done], timeout: 60)
        let expected = shown.map { pixels($0, on: photo) }
        XCTAssertEqual(Set(expected.compactMap { $0 }).count, 5)
        XCTAssertEqual(background, expected)
    }

    #if !os(macOS)
    private final class Media: PlatformVideoMedia {
        var open: (URL, Int, Int) -> PlatformVideoFrameFile? = { _, _, _ in nil }

        func previewImage(path: String, pathExtension: String, maximumSize: CGSize, seconds: Double, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformImage? { nil }
        func makeFrameReader(path: String, pathExtension: String, targetFps: Int, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformVideoFrameReader? { nil }
        func makeFrameWriter(url: URL, size: CGSize, fps: Int, bitRate: Int?, keyFrameInterval: Int?) -> PlatformVideoFrameWriter? {
            SteppedVideoFrameWriter(url: url, size: size, fps: fps) { width, height, _ in open(url, width, height) }
        }
        func image(fromSampleBuffer sampleBuffer: AnyObject) -> PlatformImage? { nil }
    }

    func testAFilmHasItsFramesInOrderAndAnUnfinishedOneLeavesNoFile() throws {
        let previous = Platform.current, media = Media()
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(videoMedia: media))
        var file: URL?, written: [(red: UInt8, seconds: Double)] = [], end: Double?
        media.open = { url, width, height in
            XCTAssertEqual([width, height], [4, 2])
            XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data([1])))
            (file, written, end) = (url, [], nil)
            return PlatformVideoFrameFile(prepare: { image, time in
                guard let red = image.pixels?.premultipliedRGBA.first else { return nil }
                return {
                    written.append((red, time.seconds))
                    return .written
                }
            }, finish: {
                end = $0.seconds
                $1(true)
            }, cancel: {})
        }
        func film(_ count: Int, stopsAt: Int = .max, breaksAt: Int = .max) throws -> URL? {
            let pictures = try (0 ..< count).map { index in
                try XCTUnwrap(PlatformImage(width: 4, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data((0 ..< 8).flatMap { _ in [UInt8(index), 0, 0, 255] })))?.cgImage)
            }
            return editImageCanvasWriteVideo(size: CGSize(width: 4, height: 2), frameCount: count, isCancelled: { written.count >= stopsAt },
                                             prepare: { Array($0) }, render: { $0 == breaksAt ? nil : pictures[$0] })
        }
        let saved = try XCTUnwrap(film(20))
        defer { try? FileManager.default.removeItem(at: saved) }
        XCTAssertEqual(saved, file)
        XCTAssertEqual(written.map { Int($0.red) }, Array(0 ..< 20))
        XCTAssertEqual(written.map(\.seconds), (0 ..< 20).map { Double($0) / 30 })
        XCTAssertEqual(try XCTUnwrap(end), 20 / 30.0, accuracy: 1e-9)
        for (stopsAt, breaksAt) in [(1, Int.max), (Int.max, 10)] {
            XCTAssertNil(try film(20, stopsAt: stopsAt, breaksAt: breaksAt))
            XCTAssertLessThan(written.count, 20)
            XCTAssertNil(end)
            XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(file).path))
        }
    }
    #endif

    func testExportToAMissingDirectoryFails() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertNil(try editImageExportToTemp(canvasBitmap(24, 12), directory: directory))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
}
