import Colors
#if os(macOS)
import ImageDecodeServer
#endif
import XCTest
import ImageDecodeXPC
import InputDataUI
import LoomApp
import TelegramContext
import TelegramCore
import TelegramTheme
@testable import ImageCanvasUI

final class ImageCanvasLoomScreensTests: XCTestCase {
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }

    private func surface(_ image: LoomPixelImage, _ data: EditedImageData) throws -> ImageCanvasHost {
        let host = try XCTUnwrap(ImageCanvasHost(environment, account: nil, image: image, data: data))
        host.surface.platformView.setFrameSize(CGSize(width: 400, height: 400)); host.surface.platformView.updateNow()
        return host
    }

    func testCropCanvasRestoresSavedSelectionOnFirstLayout() throws {
        let data = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), selectedRect: CGRect(x: 40, y: 50, width: 120, height: 90))
        let host = try surface(canvasBitmap(600, 400), data)
        XCTAssertEqual(["w", "h", "rx", "ry", "rw", "rh"].map { host.surface.slotValue($0)?.asInt }, [392, 262, 40, 50, 120, 90])
    }

    func testCropCanvasScalesTheSavedPixelCropToItsSize() throws {
        var data = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), selectedRect: CGRect(x: 40, y: 50, width: 120, height: 90))
        data.selectedPixelRect = CGRect(x: 300, y: 200, width: 300, height: 200)
        let host = try surface(canvasBitmap(600, 400), data)
        for (name, expected) in [("rx", 196.0), ("ry", 131), ("rw", 196), ("rh", 131)] {
            XCTAssertEqual(try XCTUnwrap(host.surface.slotValue(name)?.asFiniteDouble), expected, accuracy: 0.001, name)
        }
    }

    func testChangingTheSelectionClearsTheSavedPixelCrop() {
        var data = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"))
        data.selectedPixelRect = CGRect(x: 300, y: 200, width: 300, height: 200)
        data.selectedRect = CGRect(x: 40, y: 50, width: 120, height: 90)
        XCTAssertNil(data.selectedPixelRect)
    }

    func testCanvasRasterizesRotationAndCropWithTransparentPixels() throws {
        let photo = try canvasBitmap(40, 20, [([1, 0, 0], CGRect(x: 20, y: 0, width: 20, height: 20))])
        let edit = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), orientation: .right)
        let image = try XCTUnwrap(edit.composed(photo, crop: CGRect(x: 4, y: 5, width: 12, height: 30)))
        XCTAssertEqual([image.width, image.height], [12, 30])
        let bitmap = CanvasBitmap(cgImage: image)
        XCTAssertEqual(bitmap.colorAt(x: 0, y: 0)?.alphaComponent, 1)
        XCTAssertEqual(bitmap.colorAt(x: 0, y: 29)?.alphaComponent, 0)
    }

    private func cameraPhoto(_ width: Int, _ height: Int, space: LoomColorSpace = canvasSRGB) throws -> LoomPixelImage {
        let half = CGFloat(min(width, height)) / 2, (x, y) = (CGFloat(width) / 2, CGFloat(height) / 2)
        return try canvasBitmap(width, height, space: space, [([1, 1, 0], CGRect(x: 0, y: 0, width: width, height: height)),
            ([0.8, 0.2, 0.1], CGRect(x: x - half, y: y - half, width: half, height: half)), ([0.1, 0.7, 0.2], CGRect(x: x, y: y - half, width: half, height: half)),
            ([0.1, 0.2, 0.8], CGRect(x: x - half, y: y, width: half, height: half)), ([0.9, 0.9, 0.9], CGRect(x: x, y: y, width: half, height: half))])
    }

    private func cameraPixels(_ image: LoomPixelImage, columns: Int, rows: Int) throws -> [String] {
        let bitmap = CanvasBitmap(cgImage: image)
        return try (0 ..< rows).map { row in
            try (0 ..< columns).map { column in
                let color = try XCTUnwrap(bitmap.colorAt(x: (2 * column + 1) * image.width / (2 * columns), y: (2 * row + 1) * image.height / (2 * rows)))
                let bright = [color.redComponent, color.greenComponent, color.blueComponent].map { $0 * color.alphaComponent > 0.45 }
                return [[false, false, false]: ".", [true, false, false]: "R", [false, true, false]: "G", [false, false, true]: "B", [true, true, true]: "W"][bright] ?? "?"
            }.joined()
        }
    }

    private func cameraInset(_ photo: LoomPixelImage, frame: CGRect = CGRect(x: 0, y: 0, width: 60, height: 60)) -> EditImageCanvasEntity? {
        .cameraInset(photo, frame: frame, referenceSize: CGSize(width: 135, height: 240))
    }

    func testCameraInsetKeepsTheMiddleOfPortraitAndLandscapePhotosInACircle() throws {
        try skipWithoutCanvasPainter()
        let golden = ["...RRGG...", ".RRRRGGGG.", ".RRRRGGGG.", "RRRRRGGGGG", "RRRRRGGGGG", "BBBBBWWWWW", "BBBBBWWWWW", ".BBBBWWWW.", ".BBBBWWWW.", "...BBWW..."]
        for (width, height, side) in [(90, 160, 90), (160, 90, 90), (90, 90, 90), (1200, 1620, 1080), (1620, 1200, 1080)] {
            for space in canvasPhotoSpaces {
                let name = "\(width)x\(height) \(space)"
                let image = try XCTUnwrap(cameraInset(cameraPhoto(width, height, space: space))?.sticker?.image)
                XCTAssertEqual([image.width, image.height], [side, side], name)
                #if os(macOS)
                XCTAssertEqual(image.bitsPerComponent, 8, name)
                XCTAssertEqual(image.colorSpace?.name, CGColorSpace.sRGB, name)
                #endif
                XCTAssertEqual(try cameraPixels(image, columns: 10, rows: 10), golden, name)
                let bitmap = CanvasBitmap(cgImage: image)
                let source = try canvasSRGBComponents([0.8, 0.2, 0.1], in: space)
                let color = try XCTUnwrap(bitmap.colorAt(x: side / 4, y: side / 4))
                for (value, expected) in zip([color.redComponent, color.greenComponent, color.blueComponent], source) {
                    XCTAssertEqual(value, min(1, max(0, expected)), accuracy: 2 / 255, name)
                }
                let radius = Double(side) / 2
                for y in stride(from: 0, to: side, by: max(1, side / 90)) {
                    let edge = radius - (radius * radius - pow(Double(y) + 0.5 - radius, 2)).squareRoot()
                    for (x, alpha) in [(Int(edge) - 2, 0), (Int(edge) + 2, 1), (side - Int(edge) + 1, 0), (side - Int(edge) - 3, 1)] where (0 ..< side).contains(x) && abs(Double(y) - radius) < radius * 0.7 {
                        XCTAssertEqual(bitmap.colorAt(x: x, y: y)?.alphaComponent, CGFloat(alpha), "\(name) \(x), \(y)")
                    }
                }
            }
        }
    }

    func testCameraInsetAcceptsTinyPhotosAndRejectsEmptyFrames() throws {
        try skipWithoutCanvasPainter()
        for (width, height, side) in [(1, 1, 1), (1, 7, 1), (5, 2, 2)] {
            XCTAssertEqual(try cameraInset(cameraPhoto(width, height))?.sticker?.image.width, side)
        }
        let entity = try XCTUnwrap(cameraInset(cameraPhoto(8, 6), frame: CGRect(x: 20, y: 30, width: 40, height: 50)))
        XCTAssertEqual(entity.position, CGPoint(x: 40, y: 55))
        XCTAssertEqual(entity.sticker?.baseSize, CGSize(width: 40, height: 50))
        XCTAssertEqual(entity.sticker?.isCameraInset, true)
        XCTAssertNil(try cameraInset(cameraPhoto(8, 6), frame: CGRect(x: 0, y: 0, width: 0, height: 50)))
        XCTAssertNil(try cameraInset(cameraPhoto(8, 6), frame: CGRect(x: 0, y: 0, width: 40, height: 0)))
    }

    #if os(macOS)
    func testAStoredOldDraftComesBackTheSameFromTheCanvas() throws {
        let old = try XCTUnwrap(Data(base64Encoded: "YnBsaXN0MDDSAQIDX1lwYWludGluZ3NYZW50aXRpZXOkBDA9WNUFBgcICQoiIywvVWxpbmVzVXdpZHRoVWNvbG9yWmNhbnZhc1NpemVWYWN0aW9uqQsNDxEUFhkcH6IMDCNAJAAAAAAAAKIODCNAJgAAAAAAAKIQDiNAKAAAAAAAAKISEyNARAAAAAAAACNAPgAAAAAAAKIVEyNARIAAAAAAAKIXGCNAUYAAAAAAACPAFAAAAAAAAKIaGyNAUaAAAAAAACPAFQAAAAAAAKIdHiNAYEAAAAAAACNALgAAAAAAAKIgISNAZ8AAAAAAACNASQAAAAAAACNAIAAAAAAAANQkJSYnKCkqK1VhbHBoYVNyZWRUYmx1ZVVncmVlbiM/7MzMzMzMzSM/8AAAAAAAACM/uZmZmZmZmiM/yZmZmZmZmqItLiNAiQAAAAAAACNAgsAAAAAAAFRkcmF31QUGBwgJMSI6OzyjMjQ3ojMzI0BZAAAAAAAAojU2I0BpAAAAAAAAI0BkAAAAAAAAojg5I0BywAAAAAAAI0BmgAAAAAAA1CYnJSQqKykooi0uWWRyYXdBcnJvd9UFBgcICT4TVVZXqT9BQ0ZISk1QU6IhQCNATgAAAAAAAKJCQCNASYAAAAAAAKJERSNASgAAAAAAACNAToAAAAAAAKJHRyNAVAAAAAAAAKJJRyNAVEAAAAAAAKJLTCNAW4AAAAAAACNARoAAAAAAAKJOTyNAW6AAAAAAACNARmAAAAAAAKJRUiNAZUAAAAAAACNAUEAAAAAAAKJUMyNAbMAAAAAAANQnJiQlKyooKaItLlVjbGVhctUFBgcICVkiXF1eoVqiW1sjQBQAAAAAAADUJCcmJSgrKimiLS5UZmlsbKZgf5KhssXXYWJjZGVmZ2hrbG1ufildcmVmZXJlbmNlU2l6ZVJpZFhtaXJyb3JlZFhwb3NpdGlvbldjb250ZW50WHJvdGF0aW9uVXNjYWxlomlqI0CZAAAAAAAAI0CSwAAAAAAAEAEIoi0u0W9wVXNoYXBl0XFyUl8w1XMHdHV2d3lrfH1Uc2l6ZVhkcmF3VHlwZVR0eXBlWWxpbmVXaWR0aKJ4OCNAeQAAAAAAANQmJyUkenspKSM/zR0dHR0dHSM/0VFRUVFRURAAIz/TMzMzMzMzIwAAAAAAAAAA12FiY2RlZmeAgWyDhX4pomlqEAIIooQ4I0B/QAAAAAAA0YaHVHRleHTRcYjXiYoHBouMjY58j5Bra5FWc3RyaW5nVGZvbnRZYWxpZ25tZW50VXN0eWxlWGZvbnRTaXplVURyYWZ01CQnJSYpKSkpI0CWgAAAAAAAIz+0euFHrhR712FiY2RlZmeTlGyWmX4pomlqEAMIopeYI0CPQAAAAAAAI0CF4AAAAAAA0ZqbV3N0aWNrZXLRcZzSnZ6foFVpbWFnZVhiYXNlU2l6ZU8RARqJUE5HDQoaCgAAAA1JSERSAAAAQAAAAEAIBgAAAKppcd4AAAABc1JHQgCuzhzpAAAAOGVYSWZNTQAqAAAACAABh2kABAAAAAEAAAAaAAAAAAACoAIABAAAAAEAAABAoAMABAAAAAEAAABAAAAAAGWZYIoAAACQSURBVHgB7dUBDcAgEARBqAxs4N8BnkqCjZ064LLTn2evf4S/L/z293QDKCC+AALxAIYCFBBfAIF4AH6CCCAQXwCBeACuAAIIxBdAIB6AK4AAAvEFEIgH4AoggEB8AQTiAbgCCCAQXwCBeACuAAIIxBdAIB6AK4AAAvEFEIgH4AoggEB8AQTiAbgCCCAQX+AC2Y4CmLVm360AAAAASUVORK5CYIKiODXXYWJjZGVmZ6KjbKWnfimiaWoQBAiiOKYjQIwgAAAAAADRqKlUbGlua9FxqtOrrIytrq9VdGl0bGVTdXJsV0V4YW1wbGVfEBNodHRwczovL2V4YW1wbGUuY29t0bCxVXdoaXRl0NdhYmNkZWZns7Rstrd+KaJpahAFCKKmNdG4uVhsb2NhdGlvbtFxutS7jLyrvb7AxFRmbGFnVXZlbnVlZNg83fPYPN300bCx0NLBwsMpWWxvbmdpdHVkZVhsYXRpdHVkZSNAAAAAAAAAAFRPc2xv12FiY2RlZmfGx2zJyn4pomlqEAYIoi0u0cvMVnZlY3RvctFxzdbOzwd2ddDR0tTTfNVVc3RhcnRTbWlkU2VuZKKEhKLTfiM/4AAAAAAAANQnJiQle3opKaLWmCNAkTAAAAAAAAAIAA0AFwAgACUAMAA2ADwAQgBNAFQAXgBhAGoAbQB2AHkAggCFAI4AlwCaAKMApgCvALgAuwDEAM0A0ADZAOIA5QDuAPcBAAEJAQ8BEwEYAR4BJwEwATkBQgFFAU4BVwFcAWcBawFuAXcBegGDAYwBjwGYAaEBqgGtAbcBwgHMAc8B2AHbAeQB5wHwAfkB/AIFAggCEQIUAh0CJgIpAjICOwI+AkcCUAJTAlwCZQJoAm4CeQJ7An4ChwKQApMCmAKfAq4CvAK/AsgC0QLZAuIC6ALrAvQC/QL/AwADAwMGAwwDDwMSAx0DIgMrAzADOgM9A0YDTwNYA2EDYwNsA3UDhAOHA4kDigONA5YDmQOeA6EDsAO3A7wDxgPMA9UD2wPkA+0D9gQFBAgECgQLBA4EFwQgBCMEKwQuBDMEOQRCBWAFYwVyBXUFdwV4BXsFhAWHBYwFjwWWBZwFoAWoBb4FwQXHBcgF1wXaBdwF3QXgBeMF7AXvBfgF/QYDBgwGDwYQBhUGHwYoBjEGNgZFBkgGSgZLBk4GUQZYBlsGaAZuBnIGdgZ5BnwGhQaOBpEAAAAAAAACAQAAAAAAAADXAAAAAAAAAAAAAAAAAAAGmg=="))
        let draft = try decoded { try EditImageCanvasArchive.decode(old) }
        XCTAssertEqual(draft.paintings.map(\.action), [.draw, .drawArrow, .clear, .fill])
        XCTAssertEqual(draft.entities.count, 6)
        var saved: [([EditImageDrawTouch], [EditImageCanvasEntity])] = []
        let session = EditImageCanvasSession(image: try canvasBitmap(1600, 1200), actions: draft.paintings, entities: draft.entities, context: nil,
            updatedImage: { saved.append(($0, $1)) }, closeHandler: {}, options: EditImageCanvasOptions(), savedTools: ([:], 0), persistToolSettings: false)
        session.send(.clear)
        XCTAssertTrue(session.state.touches.isEmpty && session.state.entities.isEmpty)
        session.send(.undo)
        XCTAssertEqual(session.state.touches, draft.paintings)
        XCTAssertEqual(session.state.entities, draft.entities)
        session.commitDone { _ in }
        XCTAssertEqual(saved.first?.0, draft.paintings)
        XCTAssertEqual(saved.first?.1, draft.entities)
    }

    private func decoded<T>(_ work: @escaping () throws -> T) throws -> T {
        let service = ImageDecodeService.headless(), previous = ImageDecodeClient.shared
        ImageDecodeClient.install(ImageDecodeClient { service })
        defer { ImageDecodeClient.install(previous) }
        let decoded = expectation(description: "decoded")
        var result: T?
        DispatchQueue.global().async {
            result = try? work()
            decoded.fulfill()
        }
        wait(for: [decoded], timeout: 15)
        return try XCTUnwrap(result)
    }
    #else
    private func decoded<T>(_ work: () throws -> T) throws -> T { try work() }
    #endif

    private func restoredDraft(_ entity: EditImageCanvasEntity) throws -> [EditImageCanvasEntity] {
        #if !os(macOS)
        if entity.sticker != nil || entity.storyReaction != nil { return [entity] }
        #endif
        let data = try EditImageCanvasArchive.encode(paintings: [], entities: [entity])
        return try decoded { try EditImageCanvasArchive.decode(data).entities }
    }

    func testAStoryPointFindsTheTopmostElementUnderIt() throws {
        let size = CGSize(width: 800, height: 600), middle = CGPoint(x: 400, y: 300)
        let text = EditImageCanvasEntity(content: .text(.init(string: "Canvas test", style: .filled, font: .sanFrancisco, alignment: .center, color: .white, fontSize: 0.2, width: 700)), position: middle, referenceSize: size)
        let shape = EditImageCanvasEntity(content: .shape(.init(type: .rectangle, drawType: .fill, color: .white, lineWidth: 0.5, size: CGSize(width: 100, height: 400))), position: middle, referenceSize: size)
        func found(_ entities: [EditImageCanvasEntity], _ x: CGFloat, _ y: CGFloat) -> Int64? { EditImageCanvasEntity.storyHit(CGPoint(x: x, y: y), in: entities)?.id }
        XCTAssertEqual(found([text, shape], 0.5, 0.5), shape.id)
        XCTAssertEqual(found([shape, text], 0.5, 0.5), text.id)
        XCTAssertEqual(found([text, shape], 0.4, 0.5), text.id)
        XCTAssertNil(found([text, shape], 0.05, 0.05))
    }

    func testRestoredCameraDraftLooksTheSameInPreviewAndExport() throws {
        try skipWithoutCanvasPainter()
        let turned = [".....", ".....", ".....", "..RG.", "..BG.", "..BW.", ".....", ".....", "....."]
        let flipped = [".....", ".....", ".....", "..GR.", "..WB.", "..WB.", ".....", ".....", "....."]
        let both = [".....", ".....", ".....", "..GR.", "..WR.", "..WB.", ".....", ".....", "....."]
        for (width, height, rotation, mirrored, golden) in [(90, 160, 0.3, false, turned), (160, 90, 0.3, false, turned), (90, 160, 0, true, flipped), (160, 90, 0, true, flipped), (90, 160, 0.3, true, both), (160, 90, 0.3, true, both)] {
            var entity = try XCTUnwrap(cameraInset(cameraPhoto(width, height), frame: CGRect(x: 50, y: 88, width: 60, height: 60)))
            (entity.rotation, entity.scale, entity.mirrored) = (rotation, 1.25, mirrored)
            let draft = try restoredDraft(entity)
            let restored = try XCTUnwrap(draft.first)
            XCTAssertEqual([restored.position.x, restored.position.y, restored.rotation, restored.scale], [80, 118, rotation, 1.25])
            XCTAssertEqual(restored.mirrored, mirrored)
            for scale in [1, 2] {
                let size = CGSize(width: 135 * scale, height: 240 * scale)
                let black = try canvasBitmap(135, 240, opaque: true)
                let media = EditImageCanvasMedia(photo: black)
                let surface = try XCTUnwrap(media.makeSurface(size: CGSize(width: 135, height: 240), scale: CGFloat(scale), sampling: false))
                media.update(EditImageCanvasState(touches: [], entities: draft))
                let preview = try XCTUnwrap(canvasSnapshot(surface))
                let export = try XCTUnwrap(EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), entities: draft).videoPaintOverlay(size: size))
                XCTAssertEqual([preview.width, preview.height], [export.width, export.height])
                for image in [preview, export] {
                    XCTAssertEqual(try cameraPixels(image, columns: 5, rows: 9), golden)
                }
                let lit = { (color: CanvasColor) in max(color.redComponent, color.greenComponent, color.blueComponent) * color.alphaComponent > 0.35 }
                let (shown, saved) = (bounds(preview, where: lit), bounds(export, where: lit))
                let circle = CGRect(x: 42.5, y: 80.5, width: 75, height: 75).applying(CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
                for (left, right, expected) in [(shown.minX, saved.minX, circle.minX), (shown.minY, saved.minY, circle.minY), (shown.maxX, saved.maxX, circle.maxX), (shown.maxY, saved.maxY, circle.maxY)] {
                    XCTAssertEqual(left, right, accuracy: 1)
                    XCTAssertEqual(right, expected, accuracy: 1)
                }
            }
        }
    }

    private func reaction(template: Bool = false, dark: Bool = false, mirrored: Bool = false, rotation: CGFloat = 0) throws -> EditImageCanvasEntity {
        let image = try cameraPhoto(40, 40)
        var reaction = EditImageCanvasReaction(reaction: .builtin("x"), image: image, isTemplate: template)
        reaction.isDark = dark
        return EditImageCanvasEntity(content: .reaction(reaction), position: CGPoint(x: 120, y: 120), scale: 2, rotation: rotation, mirrored: mirrored, referenceSize: CGSize(width: 240, height: 240))
    }

    private func canvasOutputs(_ entity: EditImageCanvasEntity, scale: Int) throws -> [LoomPixelImage] {
        try skipWithoutCanvasPainter()
        let size = CGSize(width: 240, height: 240)
        let media = EditImageCanvasMedia()
        let surface = try XCTUnwrap(media.makeSurface(size: size, scale: CGFloat(scale), sampling: false))
        var flipped = entity
        flipped.mirrored.toggle()
        for entity in [flipped, entity] {
            media.update(EditImageCanvasState(touches: [], entities: [entity]))
            surface.updateNow()
        }
        let export = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), entities: [entity]).videoPaintOverlay(size: CGSize(width: 240 * scale, height: 240 * scale))
        return [try XCTUnwrap(canvasSnapshot(surface)), try XCTUnwrap(export)]
    }

    private func check(_ image: LoomPixelImage, _ x: Int, _ y: Int, _ expected: [CGFloat], line: UInt = #line) throws {
        let scale = image.width / 240
        let color = try XCTUnwrap(CanvasBitmap(cgImage: image).colorAt(x: x * scale, y: y * scale))
        XCTAssertEqual(color.alphaComponent, expected[3], accuracy: 0.03, "alpha \(x), \(y)", line: line)
        for (value, part) in zip([color.redComponent, color.greenComponent, color.blueComponent], expected) where expected[3] > 0 {
            XCTAssertEqual(value, part, accuracy: 0.03, "color \(x), \(y)", line: line)
        }
    }

    func testReactionKeepsItsBubbleShadowAndReadablePictureInPreviewAndExport() throws {
        XCTAssertNotNil(TelegramVectorIcons.bundledImage(named: "Icon_Story_InlineReaction"))
        let clear: [CGFloat] = [0, 0, 0, 0], white: [CGFloat] = [1, 1, 1, 1], black: [CGFloat] = [0, 0, 0, 1]
        for template in [false, true] {
            for dark in [false, true] {
                for mirrored in [false, true] {
                    let entity = try reaction(template: template, dark: dark, mirrored: mirrored)
                    for image in try [1, 2].flatMap({ try canvasOutputs(entity, scale: $0) }) {
                        let glyph = dark ? white : black
                        for (x, y) in [(99, 97), (82, 80)] {
                            try check(image, x, y, template ? glyph : [0.8, 0.2, 0.1, 1])
                        }
                        try check(image, 138, 97, template ? glyph : [0.1, 0.7, 0.2, 1])
                        try check(image, 99, 136, template ? glyph : [0.1, 0.2, 0.8, 1])
                        try check(image, 138, 136, template ? glyph : [0.9, 0.9, 0.9, 1])
                        let bubble = dark ? [0, 0, 0, 0.5] : white
                        for (x, y) in [(119, 70), (72, 116), (76, 97), (166, 116), (mirrored ? 71 : 169, 168)] {
                            try check(image, x, y, bubble)
                        }
                        for (x, y) in [(5, 5), (mirrored ? 169 : 71, 176), (120, 50), (120, 186)] {
                            try check(image, x, y, clear)
                        }
                        try check(image, mirrored ? 130 : 110, 171, [0, 0, 0, 0.08])
                    }
                }
            }
        }
    }

    func testRestoredReactionKeepsItsStyleAndTurnsWithItsFrame() throws {
        for mirrored in [false, true] {
            let draft = try XCTUnwrap(restoredDraft(reaction(template: true, dark: true, mirrored: mirrored, rotation: .pi / 2)).first)
            XCTAssertEqual(draft.storyReaction?.isDark, true)
            XCTAssertEqual(draft.rotation, .pi / 2)
            for image in try [1, 2].flatMap({ try canvasOutputs(draft, scale: $0) }) {
                try check(image, 72, mirrored ? 70 : 170, [0, 0, 0, 0.5])
                try check(image, 169, 168, [0, 0, 0, 0])
                try check(image, 124, 119, [1, 1, 1, 1])
            }
        }
    }

    private func badge(_ content: EditImageCanvasEntity.Content, rotation: CGFloat = 0, mirrored: Bool = false) -> EditImageCanvasEntity {
        EditImageCanvasEntity(content: content, position: CGPoint(x: 480, y: 480), scale: 1, rotation: rotation, mirrored: mirrored, referenceSize: CGSize(width: 960, height: 960))
    }

    private func location(_ title: String, _ country: String? = nil, style: EditImageCanvasBadgeStyle = .white) -> EditImageCanvasEntity.Content {
        let venue = MediaArea.Venue(latitude: 1, longitude: 2, venue: nil, address: nil, queryId: nil, resultId: nil)
        var location = EditImageCanvasLocation(venue: venue, title: title, countryCode: country)
        location.style = style
        return .location(location)
    }

    private func link(_ title: String, style: EditImageCanvasBadgeStyle = .white, headline: String? = nil, picture: LoomPixelImage? = nil, large: Bool = true, below: Bool = false) throws -> EditImageCanvasLink {
        var link = try XCTUnwrap(EditImageCanvasLink(address: "https://telegram.org", title: title))
        link.style = style
        guard let headline else { return link }
        var preview = EditImageCanvasLinkPreview(site: "HHHH", headline: headline, summary: "")
        if let picture, canvasDecodesPictures {
            let data = try XCTUnwrap(Platform.current.pngData(picture))
            preview = try decoded {
                var preview = preview
                preview.setThumbnail(data)
                return preview
            }
            XCTAssertTrue(preview.hasImage)
        }
        preview.largeMedia = large
        preview.positionBelowText = below
        link.preview = preview
        return link
    }

    private func badgeSize(_ entity: EditImageCanvasEntity) -> CGSize {
        entity.localSize { _, _ in .zero }
    }

    private func bounds(_ image: LoomPixelImage, in area: CGRect? = nil, where matches: (CanvasColor) -> Bool) -> CGRect {
        let bitmap = CanvasBitmap(cgImage: image)
        let area = area ?? CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var bounds = CGRect.null
        for y in Int(area.minY) ..< Int(area.maxY) {
            for x in Int(area.minX) ..< Int(area.maxX) where bitmap.colorAt(x: x, y: y).map(matches) == true {
                bounds = bounds.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return bounds
    }

    private let longTitles = ["\u{645}\u{642}\u{647}\u{649} \u{648}\u{645}\u{637}\u{639}\u{645} \u{627}\u{644}\u{646}\u{62E}\u{64A}\u{644} \u{627}\u{644}\u{643}\u{628}\u{64A}\u{631} \u{641}\u{64A} \u{648}\u{633}\u{637} \u{627}\u{644}\u{645}\u{62F}\u{64A}\u{646}\u{629} \u{627}\u{644}\u{642}\u{62F}\u{64A}\u{645}\u{629}",
                              "The Quite Long Name of a Coffee House on the Corner"]

    func testRestoredBadgesHaveTheSameBoundsInPreviewAndExport() throws {
        let contents = [location(longTitles[0]), location(longTitles[1], "PL", style: .black), location("Oslo", "NO"),
                        .weather(EditImageCanvasWeather(emoji: "\u{1F324}", temperature: -18)), .weather(EditImageCanvasWeather(emoji: "\u{2600}", temperature: 104, style: .black)),
                        .link(try link(longTitles[0])), .link(try link("Telegram", style: .black)),
                        .link(try link(longTitles[0], style: .black, headline: longTitles[0], picture: cameraPhoto(80, 40), below: true)), .link(try link("Telegram", headline: longTitles[1], picture: cameraPhoto(80, 40), large: false))]
        for content in contents {
            for (rotation, mirrored) in [(CGFloat(0), false), (.pi / 2, false), (0, true)] {
                let entity = badge(content, rotation: rotation, mirrored: mirrored)
                let draft = try XCTUnwrap(restoredDraft(entity).first)
                XCTAssertEqual(draft.content, content)
                let size = badgeSize(entity)
                XCTAssertEqual(badgeSize(draft), size)
                for scale in [1, 2] {
                    let k = CGFloat(scale) / 4
                    let turned = rotation == 0 ? size : CGSize(width: size.height, height: size.width)
                    let expected = CGRect(x: (480 - turned.width / 2) * k, y: (480 - turned.height / 2) * k, width: turned.width * k, height: turned.height * k)
                    let found = try canvasOutputs(draft, scale: scale).map { bounds($0) { $0.alphaComponent > 0.5 } }
                    for (frame, other, accuracy) in [(found[0], found[1], CGFloat(1)), (found[0], expected, 2), (found[1], expected, 2)] {
                        XCTAssertEqual(frame.minX, other.minX, accuracy: accuracy)
                        XCTAssertEqual(frame.minY, other.minY, accuracy: accuracy)
                        XCTAssertEqual(frame.maxX, other.maxX, accuracy: accuracy)
                        XCTAssertEqual(frame.maxY, other.maxY, accuracy: accuracy)
                    }
                }
            }
        }
    }

    func testLongLocationTitlesEndWithAnEllipsisOnTheSideTheyReadTowards() throws {
        try skipWithoutCanvasPainter()
        for (title, rightToLeft) in zip(longTitles, [true, false]) {
            let entity = EditImageCanvasEntity(content: location(title), position: CGPoint(x: 270, y: 270), referenceSize: CGSize(width: 540, height: 960))
            let size = badgeSize(entity)
            XCTAssertLessThanOrEqual(size.width, 540 * 0.88 + 1)
            XCTAssertGreaterThan(size.width, 540 * 0.8)
            for image in try canvasOutputs(entity, scale: 2) {
                let k: CGFloat = 480 / 540
                let plate = CGRect(x: 240 - size.width * k / 2, y: 240 - size.height * k / 2, width: size.width * k, height: size.height * k)
                let text = bounds(image, in: CGRect(x: plate.minX + plate.height, y: plate.minY + 2, width: plate.width - plate.height - 3, height: plate.height - 4)) { $0.alphaComponent > 0.9 && $0.brightnessComponent < 0.3 }
                func ink(_ x: CGFloat) -> CGRect {
                    bounds(image, in: CGRect(x: x, y: plate.minY, width: 7, height: plate.height)) { $0.alphaComponent > 0.9 && $0.brightnessComponent < 0.5 }
                }
                let ends = [ink(text.minX), ink(text.maxX - 7)]
                XCTAssertLessThan(ends[rightToLeft ? 0 : 1].height, 5, title)
                XCTAssertGreaterThan(ends[rightToLeft ? 1 : 0].height, 7, title)
            }
        }
    }

    func testWeatherBadgeFitsBothUnits() throws {
        try skipWithoutCanvasPainter()
        let reference = CGSize(width: 1080, height: 1920)
        for text in ["18\u{B0}C", "64\u{B0}F", "-41\u{B0}C", "104\u{B0}F"] {
            let plan = EditImageCanvasBadgePlan.measure("weather", [.string(text), "\u{1F324}", "\u{1F324}"], referenceSize: reference)
            let height: CGFloat = 106
            let title = canvasTextWidth(text, .monospacedDigitSystemFont(ofSize: height * 0.69, weight: .semibold), kern: -height / 38)
            XCTAssertEqual(plan.size.height, height)
            XCTAssertEqual(plan.size.width, height * 1.173 + title, accuracy: 1, text)
            XCTAssertEqual(plan.radius, height * 0.17, accuracy: 0.001)
        }
    }

    func testBadgeMeasurementsScalePastTheLargestFontSize() {
        let small = badgeSize(EditImageCanvasEntity(content: location(longTitles[1]), position: .zero, referenceSize: CGSize(width: 3000, height: 3000)))
        let large = badgeSize(EditImageCanvasEntity(content: location(longTitles[1]), position: .zero, referenceSize: CGSize(width: 12000, height: 12000)))
        XCTAssertEqual(large.height, small.height * 4, accuracy: 4)
        XCTAssertEqual(large.width, small.width * 4, accuracy: 60)
    }

    func testBadgesOnLargePhotosFillTheirMeasuredBounds() throws {
        for content in [location(longTitles[0]), .weather(EditImageCanvasWeather(emoji: "\u{1F324}", temperature: 18))] {
            let entity = EditImageCanvasEntity(content: content, position: CGPoint(x: 4800, y: 4800), referenceSize: CGSize(width: 9600, height: 9600))
            let size = badgeSize(entity)
            for image in try canvasOutputs(entity, scale: 2) {
                let found = bounds(image) { $0.alphaComponent > 0.5 }
                XCTAssertEqual(found.width, size.width / 20, accuracy: 3)
                XCTAssertEqual(found.height, size.height / 20, accuracy: 3)
            }
        }
    }

    func testWeatherIconFollowsTheStickerAndFallsBackToAnUprightEmoji() throws {
        func fill(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) throws -> LoomPixelImage {
            try canvasBitmap(40, 40, [([red, green, blue], CGRect(x: 0, y: 0, width: 40, height: 40))])
        }
        var weather = EditImageCanvasWeather(emoji: "\u{1F1F5}\u{1F1F1}", temperature: 18)
        let size = badgeSize(badge(.weather(weather)))
        let icon = CGPoint(x: 120 - size.width / 8 + size.height * 0.558 / 4, y: 120)
        for image in try [1, 2].flatMap({ try canvasOutputs(badge(.weather(weather)), scale: $0) }) {
            let scale = CGFloat(image.width) / 240
            let area = CGRect(x: (icon.x - 4) * scale, y: 0, width: 8 * scale, height: CGFloat(image.height))
            let red = bounds(image, in: area) { $0.alphaComponent > 0.9 && $0.redComponent > 0.6 && $0.redComponent - $0.greenComponent > 0.3 }
            XCTAssertGreaterThan(red.minY, 118 * scale)
            XCTAssertLessThan(red.maxY, 125 * scale)
        }
        for image in try canvasOutputs(badge(.weather(EditImageCanvasWeather(emoji: "\u{2600}", temperature: 18))), scale: 2) {
            XCTAssertFalse(bounds(image) { $0.alphaComponent > 0.9 && $0.redComponent > 0.8 && $0.blueComponent < 0.5 }.isNull)
        }
        for (red, green, blue) in [(0.9, 0.2, 0.1), (0.1, 0.4, 0.9)] as [(CGFloat, CGFloat, CGFloat)] {
            weather.artwork = EditImageCanvasEntity.Sticker(image: try fill(red, green, blue), baseSize: CGSize(width: 40, height: 40), fileId: nil)
            for image in try [1, 2].flatMap({ try canvasOutputs(badge(.weather(weather)), scale: $0) }) {
                for (x, y) in [(0, 0), (-3, -3), (3, -3), (-3, 3), (3, 3)] {
                    try check(image, Int(icon.x) + x, 120 + y, [red, green, blue, 1])
                }
            }
        }
        for (red, green, blue) in [(0.1, 0.7, 0.2), (0.8, 0.7, 0.1)] as [(CGFloat, CGFloat, CGFloat)] {
            let image = try XCTUnwrap(editImageCanvasAsset(badge(.weather(weather)), cache: EditImageCanvasTextLayoutCache(), frame: fill(red, green, blue), scale: 1))
            let color = try XCTUnwrap(CanvasBitmap(cgImage: image).colorAt(x: Int(size.height * 0.558), y: image.height / 2).flatMap(canvasSRGBColor))
            XCTAssertEqual(color.greenComponent, green, accuracy: 0.1)
            XCTAssertEqual(color.redComponent, red, accuracy: 0.1)
        }
    }

    func testBadgeStylesColorThePlateTheTextAndThePin() throws {
        XCTAssertNotNil(TelegramVectorIcons.bundledImage(named: "Icon_EditImageLocation"))
        let black: [CGFloat] = [0, 0, 0, 1], white: [CGFloat] = [1, 1, 1, 1]
        for (style, plate, dark) in [(.white, white, true), (.black, black, false), (.transparent, [0, 0, 0, 0.2], false), (.custom, [0.2, 0.4, 0.6, 0.8], false)] as [(EditImageCanvasBadgeStyle, [CGFloat], Bool)] {
            guard case var .location(location) = location("Oslo", style: style) else { return XCTFail() }
            if style == .custom { location.customColor = EditImageCanvasColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.8) }
            var entity = badge(.location(location))
            entity.scale = 2
            let size = badgeSize(entity)
            for image in try canvasOutputs(entity, scale: 2) {
                let frame = CGRect(x: 240 - size.width / 2, y: 240 - size.height / 2, width: size.width, height: size.height)
                try check(image, 120, Int(frame.minY / 2) + 1, plate)
                try check(image, 120, Int(frame.minY / 2) - 2, [0, 0, 0, 0])
                let text = bounds(image, in: CGRect(x: 240, y: frame.minY, width: frame.width / 2, height: frame.height)) { $0.alphaComponent > 0.9 && (dark ? $0.brightnessComponent < 0.1 : $0.brightnessComponent > 0.9) }
                XCTAssertGreaterThan(text.height, 10)
                XCTAssertEqual(text.midY, 240, accuracy: 2)
                let pin = bounds(image, in: CGRect(x: frame.minX, y: frame.minY, width: frame.height * 0.8, height: frame.height)) {
                    guard $0.alphaComponent > 0.9 else { return false }
                    switch style {
                    case .white, .black: return $0.greenComponent - $0.redComponent > 0.3
                    default: return $0.brightnessComponent > 0.9
                    }
                }
                XCTAssertEqual(pin.midY, 240, accuracy: 2)
                XCTAssertGreaterThan(pin.height, pin.width)
                XCTAssertEqual(pin.midX, frame.minX + frame.height * 0.48, accuracy: 2)
            }
        }
    }

    func testLinkBadgesColorThePlateTheTitleAndTheIcon() throws {
        XCTAssertNotNil(TelegramVectorIcons.bundledImage(named: "Icon_EditImageStoryLink"))
        for (address, height) in [("t.me", 47), ("telegram.org", 35)] as [(String, CGFloat)] {
            XCTAssertEqual(try badgeSize(badge(.link(XCTUnwrap(EditImageCanvasLink(address: address, title: "HHHH"))))).height, height)
        }
        let blue: [CGFloat] = [0.04, 0.52, 1], cyan: [CGFloat] = [0.39, 0.82, 1], white: [CGFloat] = [1, 1, 1], black: [CGFloat] = [0, 0, 0]
        for (style, plate, title, icon) in [(.white, [1, 1, 1, 1], blue, blue), (.black, [0, 0, 0, 1], cyan, cyan), (.transparent, [0, 0, 0, 0.2], white, white), (.custom, [0.9, 0.8, 0.2, 1], black, white)] as [(EditImageCanvasBadgeStyle, [CGFloat], [CGFloat], [CGFloat])] {
            var link = try link("HHHH", style: style)
            if style == .custom { link.customColor = EditImageCanvasColor(red: 0.9, green: 0.8, blue: 0.2) }
            var entity = badge(.link(link))
            entity.scale = 3
            let size = CGSize(width: badgeSize(entity).width * 1.5, height: badgeSize(entity).height * 1.5)
            let frame = CGRect(x: 240 - size.width / 2, y: 240 - size.height / 2, width: size.width, height: size.height)
            for image in try canvasOutputs(entity, scale: 2) {
                try check(image, 120, Int(frame.minY / 2) + 2, plate)
                try check(image, 120, Int(frame.minY / 2) - 2, [0, 0, 0, 0])
                func painted(_ color: [CGFloat], _ x: CGFloat, _ width: CGFloat, _ accuracy: CGFloat) -> CGRect {
                    bounds(image, in: CGRect(x: x, y: frame.minY, width: width, height: frame.height)) { pixel in
                        pixel.alphaComponent > 0.5 && zip([pixel.redComponent, pixel.greenComponent, pixel.blueComponent], color).allSatisfy { abs($0 - $1) < accuracy }
                    }
                }
                let (left, right) = (painted(icon, frame.minX, frame.height * 0.8, 0.35), painted(title, frame.minX + frame.height * 0.9, frame.width - frame.height, 0.12))
                XCTAssertEqual(left.midY, 240, accuracy: 3)
                XCTAssertEqual(left.midX, frame.minX + frame.height * 0.48, accuracy: 3)
                XCTAssertEqual(right.midY, 240, accuracy: 3)
                XCTAssertGreaterThan(right.height, frame.height * 0.4)
            }
        }
    }

    func testLinkCardsPlaceThePictureTheTextAndTheLabelInPreviewAndExport() throws {
        try skipWithoutCanvasPainter()
        let picture = try cameraPhoto(80, 40)
        for dark in [false, true] {
            for (below, large, hasPicture) in [(false, true, true), (true, true, true), (false, false, true), (true, false, true), (true, true, false)] where canvasDecodesPictures || !hasPicture {
                let link = try link("HHHH", style: dark ? .black : .white, headline: "HHHH", picture: hasPicture ? picture : nil, large: large, below: below)
                var entity = badge(.link(link))
                let height: CGFloat = !hasPicture ? 196 : large ? 486 : 234
                XCTAssertEqual(badgeSize(entity).width, 620 * 960 / 1080, accuracy: 0.001)
                XCTAssertEqual(badgeSize(entity).height, height * 960 / 1080, accuracy: 0.001)
                XCTAssertEqual(link.previewImage(width: 310, dark: dark).map { [$0.width, $0.height] }, [620, Int(height)])
                entity.scale = 1.5
                let unit: CGFloat = 960 / 1080 * 1.5 / 4
                func point(_ x: CGFloat, _ y: CGFloat) -> (Int, Int) { (Int(120 + (x - 310) * unit), Int(120 + (y - height / 2) * unit)) }
                let top: CGFloat = below ? 76 : 20
                let paper: [CGFloat] = dark ? [0.11, 0.15, 0.19, 1] : [1, 1, 1, 1], accent: [CGFloat] = dark ? [0.39, 0.82, 1, 1] : [0.04, 0.52, 1, 1]
                let panel = zip(paper, accent).map { $0 * 0.9 + $1 * 0.1 }
                for image in try canvasOutputs(entity, scale: 2) {
                    for (x, y, color) in [(310, 10, paper), (310, height - 8, paper), (310, top + 8, panel), (2, 2, [0, 0, 0, 0])] as [(CGFloat, CGFloat, [CGFloat])] {
                        let (x, y) = point(x, y)
                        try check(image, x, y, color)
                    }
                    if hasPicture {
                        let frame = large ? CGRect(x: 36, y: top + 100, width: 548, height: 274) : CGRect(x: 478, y: top + 16, width: 106, height: 106)
                        for (x, y, color) in [(-0.1, -0.2, [0.8, 0.2, 0.1, 1]), (0.1, -0.2, [0.1, 0.7, 0.2, 1]), (-0.1, 0.2, [0.1, 0.2, 0.8, 1]), (0.1, 0.2, [0.9, 0.9, 0.9, 1])] as [(CGFloat, CGFloat, [CGFloat])] {
                            let (x, y) = point(frame.midX + x * frame.width, frame.midY + y * frame.height)
                            try check(image, x, y, color)
                        }
                    }
                    func row(_ baseline: CGFloat, _ color: [CGFloat], _ x: CGFloat, _ cap: CGFloat) {
                        let left = 240 + (x - 310) * unit * 2, base = 240 + (baseline - height / 2) * unit * 2, size = cap * unit * 2
                        let found = bounds(image, in: CGRect(x: left, y: base - size - 4, width: size * 3, height: size + 8)) { pixel in
                            zip([pixel.redComponent, pixel.greenComponent, pixel.blueComponent], color).allSatisfy { abs($0 - $1) < 0.15 }
                        }
                        XCTAssertEqual(found.maxY, base, accuracy: 2)
                        XCTAssertEqual(found.height, size, accuracy: 2)
                    }
                    row(top + 41, accent, 40, 17.6)
                    row(top + 75, dark ? [1, 1, 1] : [0.13, 0.13, 0.13], 36, 20.4)
                    row(below ? 53 : height - 35, accent, 20, 22.5)
                }
            }
        }
    }

    func testCropCanvasShowsThePhotoAndTracksItemDrags() throws {
        let pasted = try canvasBitmap(20, 20)
        var data = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), selectedRect: .zero)
        data.layers = ["7": .init(url: URL(fileURLWithPath: "/pasted"), image: pasted)]
        data.history = ["items": [["id": "7", "image": "canvas:item:7", "x": 30, "y": 40, "w": 50, "h": 60, "mx": .double(600.0 / 392), "my": .double(400.0 / 262)]], "selectedItem": "7"]
        let canvas = try surface(canvasBitmap(600, 400), data)
        let photo = try XCTUnwrap(canvas.surface.platformView.pageRect(id: "photo"))
        XCTAssertEqual(photo, CGRect(x: 4, y: 69, width: 392, height: 262))
        #if os(macOS)
        func bitmaps(_ layer: CALayer?) -> Int {
            guard let layer else { return 0 }
            let own = CFGetTypeID(layer.contents as CFTypeRef) == CGImage.typeID ? 1 : 0
            return own + (layer.sublayers ?? []).reduce(0) { $0 + bitmaps($1) }
        }
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in bitmaps(canvas.surface.platformView.layer) >= 2 }, object: nil)], timeout: 5)
        #endif
        let item = try XCTUnwrap(canvas.surface.platformView.pageRect(id: "item-7"))
        XCTAssertEqual(item, CGRect(x: 34, y: 109, width: 50, height: 60))
        XCTAssertNotNil(canvas.surface.platformView.pageRect(id: "item-7-br"))
        canvas.surface.handle("itemMovePress", [.string("7"), .bool(true)])
        canvas.surface.handle("itemMoveDrag", [.string("7"), .double(5), .double(-3)])
        canvas.surface.handle("pickItem", [.string("7"), .bool(false)])
        canvas.surface.platformView.updateNow()
        XCTAssertEqual(try XCTUnwrap(canvas.surface.platformView.pageRect(id: "item-7")).origin, CGPoint(x: 39, y: 106))
        try canvas.attach(LoomScreenController(XCTUnwrap(LoomScreenRegistry.entry("avatar.editimage")).source, environment: environment))
        canvas.surface.handle("canvasCommand", ["flip"])
        let reopened = try surface(canvasBitmap(600, 400), canvas.data)
        XCTAssertEqual(try XCTUnwrap(reopened.surface.platformView.pageRect(id: "item-7")).origin, CGPoint(x: 39, y: 106))
        reopened.surface.handle("canvasCommand", ["undo"])
        reopened.surface.platformView.updateNow()
        XCTAssertEqual(try XCTUnwrap(reopened.surface.platformView.pageRect(id: "item-7")).origin, CGPoint(x: 34, y: 109))
        canvas.surface.set("hidden", .bool(true))
        canvas.surface.platformView.updateNow()
        XCTAssertNil(canvas.surface.platformView.pageRect(id: "photo"))
    }

    #if !os(macOS)
    func testOnlyAVisibleCropEditorTakesCopyAndPaste() throws {
        let host = try surface(canvasBitmap(600, 400), EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"))), window = PortableWindow(size: CGSize(width: 800, height: 700))
        var config = LoomScreenConfiguration(), passedOn = 0
        host.bind(&config)
        let modal = try XCTUnwrap(LoomScreens.make(.bundled(id: "avatar.editimage", bundle: .module), environment: environment, account: nil, state: config.state, libraries: config.libraries, media: config.media) as? LoomScreenModal)
        modal.screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 760, height: 560))
        host.attach(modal.screen)
        window.copyhandler = { passedOn += 1 }
        host.surface.platformView.onWindowChange?(.attachment(window))
        for hidden in [true, false] {
            modal.screen.platformView?.isHidden = hidden
            window.copyhandler?()
            XCTAssertEqual(window.pastehandler?(), !hidden)
            XCTAssertEqual(passedOn, 1)
        }
        let platform = Platform.current, decoder = ImageDecodeClient.shared, clipboard = MemoryPasteboard(), helpers = HeadlessIsolatedHelpers()
        defer { Platform.install(platform); ImageDecodeClient.install(decoder) }
        let service = IsolatedTransport(helper: .imageDecode, backend: helpers, limits: IsolatedHelper.imageDecodeLimits), file = URL(fileURLWithPath: #filePath)
        let reply = ImageDecodeReply(width: 2, height: 1).withPixels(Data(count: 8), width: 2, height: 1, preserveSourceColorSpace: true)
        helpers.handle("ImageDecodeService") { _, answer in answer(.message(reply.message)) }
        ImageDecodeClient.install(ImageDecodeClient { service })
        Platform.install(Platform.headless(pasteboard: clipboard))
        for (files, count) in [([], 1), ([file, file], 3)] {
            XCTAssertTrue((files.isEmpty || clipboard.writeFileURLs(files)) && clipboard.setData(Data([1]), forType: .png))
            XCTAssertEqual(window.pastehandler?(), true)
            wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in host.surface.slotValue("items")?.asList?.count == count }, object: nil)], timeout: 5)
            window.copyhandler?()
            XCTAssertEqual(host.data.images.map(\.image.width), Array(repeating: 2, count: count))
            XCTAssertEqual(clipboard.filePaths, files.isEmpty ? nil : [file.path])
        }
    }
    #endif

    func testStandaloneEditorAsksForBlurredBackdrop() throws {
        func meta(_ state: [String: Value], _ id: String = "media.image_canvas") throws -> LoomRecord {
            try LoomScreenController(XCTUnwrap(LoomScreenRegistry.entry(id)).source, environment: environment, state: state).meta
        }
        XCTAssertEqual(try meta(["alone": true])["backdrop"]?.asString, "blur")
        XCTAssertNil(try meta(["alone": false])["backdrop"])
        XCTAssertEqual(try ([["alone": true], ["alone": false], ["alone": true, "overClosing": true]].map { try meta($0) } + [[:], ["avatar": true], ["story": true]].map { try meta($0, "avatar.editimage") } + ["media.video_editor", "media.video_crop", "media.video_tools"].map { try meta([:], $0) }).map { $0["holdsInput"]?.isTruthy == true }, [true, true, false, true, false, false, true, true, true])
        XCTAssertTrue(LoomScreens.controller("media.image_canvas", environment: environment, state: ["alone": true, "embedded": true]) is LoomScreenController)
    }
}
