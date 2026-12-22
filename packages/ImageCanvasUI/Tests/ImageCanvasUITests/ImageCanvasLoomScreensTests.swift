import AppKit
import ImageDecodeServer
import ImageDecodeXPC
import XCTest
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramCore
import TelegramTheme
@testable import ImageCanvasUI

final class ImageCanvasLoomScreensTests: XCTestCase {
    private let screenIds = ["imagecanvas.cutout", "avatar.editimage", "media.image_canvas", "media.video_editor", "media.video_crop", "media.video_tools"]
    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.imageCanvasMakeStickerPicker)
        super.tearDown()
    }

    func testRegisterPopulatesImageCanvasScreensWithBundledDocuments() throws {
        ImageCanvasLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertEqual(entry.requiresAccount, id == "avatar.editimage" || id == "imagecanvas.cutout", id)
            XCTAssertNotNil(entry.makeConfiguration, id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    private func surface(_ image: CGImage, _ data: EditedImageData) throws -> ImageCanvasHost {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let host = try XCTUnwrap(ImageCanvasHost(environment, account: nil, image: image, data: data, settings: .plain))
        host.view.setFrameSize(CGSize(width: 400, height: 400))
        return host
    }

    func testCropCanvasRestoresSavedSelectionOnFirstLayout() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let data = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), selectedRect: CGRect(x: 40, y: 50, width: 120, height: 90))
        let host = try surface(image, data)
        XCTAssertEqual(["w", "h", "rx", "ry", "rw", "rh"].map { host.view.runtime.value(of: $0)?.asInt }, [392, 262, 40, 50, 120, 90])
    }

    func testCropCanvasScalesTheSavedPixelCropToItsSize() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        var data = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), selectedRect: CGRect(x: 40, y: 50, width: 120, height: 90))
        data.selectedPixelRect = CGRect(x: 300, y: 200, width: 300, height: 200)
        let host = try surface(image, data)
        for (name, expected) in [("rx", 196.0), ("ry", 131), ("rw", 196), ("rh", 131)] {
            XCTAssertEqual(try XCTUnwrap(host.view.runtime.value(of: name)?.asFiniteDouble), expected, accuracy: 0.001, name)
        }
    }

    func testChangingTheSelectionClearsTheSavedPixelCrop() {
        var data = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"))
        data.selectedPixelRect = CGRect(x: 300, y: 200, width: 300, height: 200)
        data.selectedRect = CGRect(x: 40, y: 50, width: 120, height: 90)
        XCTAssertNil(data.selectedPixelRect)
    }

    func testCanvasRasterizesRotationAndCropWithTransparentPixels() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.clear(CGRect(x: 0, y: 0, width: 40, height: 20))
        ctx.setFillColor(NSColor.red.cgColor)
        ctx.fill(CGRect(x: 20, y: 0, width: 20, height: 20))
        let edit = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), orientation: .right)
        let page = try XCTUnwrap(edit.canvasPage(XCTUnwrap(ctx.makeImage()), crop: CGRect(x: 4, y: 5, width: 12, height: 30), overlays: true, paint: true))
        let output = try XCTUnwrap(ImageDecodeEngine.decode(page))
        let image = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2)?.image)
        XCTAssertEqual([image.width, image.height], [12, 30])
        let pixels = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual(pixels[3], 255)
        XCTAssertEqual(pixels[29 * image.bytesPerRow + 3], 0)
    }

    private func cameraPhoto(_ width: Int, _ height: Int, space: CFString = CGColorSpace.sRGB) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: space))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func fill(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ rect: CGRect) throws {
            context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [red, green, blue, 1])))
            context.fill(rect)
        }
        let half = CGFloat(min(width, height)) / 2
        let (x, y) = (CGFloat(width) / 2, CGFloat(height) / 2)
        try fill(1, 1, 0, CGRect(x: 0, y: 0, width: width, height: height))
        try fill(0.8, 0.2, 0.1, CGRect(x: x - half, y: y, width: half, height: half))
        try fill(0.1, 0.7, 0.2, CGRect(x: x, y: y, width: half, height: half))
        try fill(0.1, 0.2, 0.8, CGRect(x: x - half, y: y - half, width: half, height: half))
        try fill(0.9, 0.9, 0.9, CGRect(x: x, y: y - half, width: half, height: half))
        return try XCTUnwrap(context.makeImage())
    }

    private func cameraPixels(_ image: CGImage, columns: Int, rows: Int) throws -> [String] {
        let bitmap = NSBitmapImageRep(cgImage: image)
        return try (0 ..< rows).map { row in
            try (0 ..< columns).map { column in
                let color = try XCTUnwrap(bitmap.colorAt(x: (2 * column + 1) * image.width / (2 * columns), y: (2 * row + 1) * image.height / (2 * rows)))
                let bright = [color.redComponent, color.greenComponent, color.blueComponent].map { $0 * color.alphaComponent > 0.45 }
                return [[false, false, false]: ".", [true, false, false]: "R", [false, true, false]: "G", [false, false, true]: "B", [true, true, true]: "W"][bright] ?? "?"
            }.joined()
        }
    }

    private func cameraBounds(_ image: CGImage) -> CGRect {
        let bitmap = NSBitmapImageRep(cgImage: image)
        var bounds = CGRect.null
        for y in 0 ..< image.height {
            for x in 0 ..< image.width {
                guard let color = bitmap.colorAt(x: x, y: y), max(color.redComponent, color.greenComponent, color.blueComponent) * color.alphaComponent > 0.35 else { continue }
                bounds = bounds.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return bounds
    }

    private func cameraInset(_ photo: CGImage, frame: CGRect = CGRect(x: 0, y: 0, width: 60, height: 60)) -> EditImageCanvasEntity? {
        .cameraInset(photo, frame: frame, referenceSize: CGSize(width: 135, height: 240))
    }

    func testCameraInsetKeepsTheMiddleOfPortraitAndLandscapePhotosInACircle() throws {
        let golden = ["...RRGG...", ".RRRRGGGG.", ".RRRRGGGG.", "RRRRRGGGGG", "RRRRRGGGGG", "BBBBBWWWWW", "BBBBBWWWWW", ".BBBBWWWW.", ".BBBBWWWW.", "...BBWW..."]
        for (width, height, side) in [(90, 160, 90), (160, 90, 90), (90, 90, 90), (1200, 1620, 1080), (1620, 1200, 1080)] {
            for space in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
                let name = "\(width)x\(height) \(space)"
                let image = try XCTUnwrap(cameraInset(cameraPhoto(width, height, space: space))?.sticker?.image)
                XCTAssertEqual([image.width, image.height, image.bitsPerComponent], [side, side, 8], name)
                XCTAssertEqual(image.colorSpace?.name, CGColorSpace.sRGB, name)
                XCTAssertEqual(try cameraPixels(image, columns: 10, rows: 10), golden, name)
                let bitmap = NSBitmapImageRep(cgImage: image)
                let source = try XCTUnwrap(CGColor(colorSpace: XCTUnwrap(CGColorSpace(name: space)), components: [0.8, 0.2, 0.1, 1])?
                    .converted(to: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), intent: .defaultIntent, options: nil)?.components)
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

    private func decoded<T>(_ work: @escaping () throws -> T) throws -> T {
        let service = ImageDecodeService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let (previous, endpoint) = (ImageDecodeClient.shared, listener.endpoint)
        ImageDecodeClient.install(ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) })
        defer {
            ImageDecodeClient.install(previous)
            service.invalidateAll()
            listener.invalidate()
        }
        let decoded = expectation(description: "decoded")
        var result: T?
        DispatchQueue.global().async {
            result = try? work()
            decoded.fulfill()
        }
        wait(for: [decoded], timeout: 15)
        return try XCTUnwrap(result)
    }

    private func restoredDraft(_ entity: EditImageCanvasEntity) throws -> [EditImageCanvasEntity] {
        let data = try EditImageCanvasArchive.encode(paintings: [], entities: [entity])
        return try decoded { try EditImageCanvasArchive.decode(data).entities }
    }

    func testRestoredCameraDraftLooksTheSameInPreviewAndExport() throws {
        let turned = [".....", ".....", ".....", "..RG.", "..BG.", "..BW.", ".....", ".....", "....."]
        let flipped = [".....", ".....", ".....", "..GR.", "..WB.", "..WB.", ".....", ".....", "....."]
        for (width, height, rotation, golden) in [(90, 160, 0.3, turned), (160, 90, 0.3, turned), (90, 160, 0, flipped), (160, 90, 0, flipped)] {
            var entity = try XCTUnwrap(cameraInset(cameraPhoto(width, height), frame: CGRect(x: 50, y: 88, width: 60, height: 60)))
            (entity.rotation, entity.scale, entity.mirrored) = (rotation, 1.25, rotation == 0)
            let draft = try restoredDraft(entity)
            let restored = try XCTUnwrap(draft.first)
            XCTAssertEqual([restored.position.x, restored.position.y, restored.rotation, restored.scale], [80, 118, rotation, 1.25])
            XCTAssertEqual(restored.mirrored, rotation == 0)
            for scale in [1, 2] {
                let size = CGSize(width: 135 * scale, height: 240 * scale)
                let black = try XCTUnwrap(CGContext(data: nil, width: 135, height: 240, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
                let media = EditImageCanvasMedia(photo: black)
                let surface = try XCTUnwrap(media.makeSurface(size: CGSize(width: 135, height: 240), scale: CGFloat(scale), sampling: false))
                media.update(EditImageCanvasState(tool: .pen, tools: [:], touches: [], entities: draft))
                let preview = try XCTUnwrap(LoomLayerSnapshot.image(of: surface))
                let export = try XCTUnwrap(EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), entities: draft).videoPaintOverlay(size: size))
                XCTAssertEqual([preview.width, preview.height], [export.width, export.height])
                for image in [preview, export] {
                    XCTAssertEqual(try cameraPixels(image, columns: 5, rows: 9), golden)
                }
                let (shown, saved) = (cameraBounds(preview), cameraBounds(export))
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
        installCanvasHooks(image)
        var reaction = EditImageCanvasReaction(reaction: .builtin("x"), image: image, isTemplate: template)
        reaction.isDark = dark
        return EditImageCanvasEntity(content: .reaction(reaction), position: CGPoint(x: 120, y: 120), scale: 2, rotation: rotation, mirrored: mirrored, referenceSize: CGSize(width: 240, height: 240))
    }

    private func canvasOutputs(_ entity: EditImageCanvasEntity, scale: Int) throws -> [CGImage] {
        let size = CGSize(width: 240, height: 240)
        let media = EditImageCanvasMedia()
        let surface = try XCTUnwrap(media.makeSurface(size: size, scale: CGFloat(scale), sampling: false))
        var flipped = entity
        flipped.mirrored.toggle()
        for entity in [flipped, entity] {
            media.update(EditImageCanvasState(tool: .pen, tools: [:], touches: [], entities: [entity]))
            surface.updateNow()
        }
        let export = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), entities: [entity]).videoPaintOverlay(size: CGSize(width: 240 * scale, height: 240 * scale))
        return [try XCTUnwrap(LoomLayerSnapshot.image(of: surface)), try XCTUnwrap(export)]
    }

    private func check(_ image: CGImage, _ x: Int, _ y: Int, _ expected: [CGFloat], line: UInt = #line) throws {
        let scale = image.width / 240
        let color = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: x * scale, y: y * scale))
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
        let draft = try XCTUnwrap(restoredDraft(reaction(template: true, dark: true, rotation: .pi / 2)).first)
        XCTAssertEqual(draft.storyReaction?.isDark, true)
        XCTAssertEqual(draft.rotation, .pi / 2)
        for image in try [1, 2].flatMap({ try canvasOutputs(draft, scale: $0) }) {
            try check(image, 72, 170, [0, 0, 0, 0.5])
            try check(image, 169, 168, [0, 0, 0, 0])
            try check(image, 124, 119, [1, 1, 1, 1])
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

    private func link(_ title: String, style: EditImageCanvasBadgeStyle = .white, headline: String? = nil, picture: CGImage? = nil, large: Bool = true, below: Bool = false) throws -> EditImageCanvasLink {
        var link = try XCTUnwrap(EditImageCanvasLink(address: "https://telegram.org", title: title))
        link.style = style
        guard let headline else { return link }
        var preview = EditImageCanvasLinkPreview(site: "HHHH", headline: headline, summary: "")
        if let picture {
            let data = try XCTUnwrap(NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]))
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

    private func bounds(_ image: CGImage, in area: CGRect? = nil, where matches: (NSColor) -> Bool) -> CGRect {
        let bitmap = NSBitmapImageRep(cgImage: image)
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

    func testWeatherBadgeFitsBothUnits() {
        let reference = CGSize(width: 1080, height: 1920)
        for text in ["18\u{B0}C", "64\u{B0}F", "-41\u{B0}C", "104\u{B0}F"] {
            let plan = EditImageCanvasBadgePlan.measure("weather", [.string(text), "\u{1F324}", "\u{1F324}"], referenceSize: reference)
            let height: CGFloat = 106
            let title = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: height * 0.69, weight: .semibold), .kern: -height / 38])
            XCTAssertEqual(plan.size.height, height)
            XCTAssertEqual(plan.size.width, height * 1.173 + title.size().width, accuracy: 1, text)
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
        func fill(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            return try XCTUnwrap(context.makeImage())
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
            let image = try XCTUnwrap(editImageCanvasAsset(badge(.weather(weather)), cache: EditImageCanvasTextLayoutCache(), frame: fill(red, green, blue), size: size, scale: 1, zoom: 1))
            let color = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: Int(size.height * 0.558), y: image.height / 2)?.usingColorSpace(.sRGB))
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
        let picture = try cameraPhoto(80, 40)
        for dark in [false, true] {
            for (below, large, hasPicture) in [(false, true, true), (true, true, true), (false, false, true), (true, false, true), (true, true, false)] {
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
        func bitmap(_ width: Int, _ height: Int) throws -> CGImage {
            try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        }
        let pasted = try bitmap(20, 20)
        let stableId = AnyHashable(Int64(7))
        var data = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), selectedRect: .zero)
        data.images = [.init(url: URL(fileURLWithPath: "/pasted"), img: NSImage(cgImage: pasted, size: NSSize(width: 20, height: 20)), stableId: stableId, rect: NSRect(x: 30, y: 40, width: 50, height: 60), multiplier: CGSize(width: 600.0 / 392, height: 400.0 / 262), rotation: 0)]
        data.selectedImage = stableId
        let canvas = try surface(bitmap(600, 400), data)
        let photo = try XCTUnwrap(canvas.view.element(id: "photo"))
        XCTAssertEqual(canvas.view.rect(of: photo), CGRect(x: 4, y: 69, width: 392, height: 262))
        func bitmaps(_ layer: CALayer?) -> Int {
            guard let layer else { return 0 }
            let own = CFGetTypeID(layer.contents as CFTypeRef) == CGImage.typeID ? 1 : 0
            return own + (layer.sublayers ?? []).reduce(0) { $0 + bitmaps($1) }
        }
        XCTAssertGreaterThanOrEqual(bitmaps(canvas.view.layer), 2)
        let item = try XCTUnwrap(canvas.view.element(id: "item-7"))
        XCTAssertEqual(canvas.view.rect(of: item), CGRect(x: 34, y: 109, width: 50, height: 60))
        XCTAssertNotNil(canvas.view.element(id: "item-7-br"))
        _ = canvas.view.runtime.handle("itemMovePress", [.string("7"), .bool(true)])
        _ = canvas.view.runtime.handle("itemMoveDrag", [.string("7"), .double(5), .double(-3)])
        _ = canvas.view.runtime.handle("pickItem", [.string("7"), .bool(false)])
        canvas.view.updateNow()
        XCTAssertEqual(canvas.view.rect(of: try XCTUnwrap(canvas.view.element(id: "item-7"))).origin, CGPoint(x: 39, y: 106))
        canvas.view.runtime.set("hidden", .bool(true))
        canvas.view.updateNow()
        XCTAssertNil(canvas.view.element(id: "photo"))
    }

    func testStandaloneEditorAsksForBlurredBackdrop() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        func meta(alone: Bool) -> [String: Value] {
            EditImageCanvasLoomLibrary.make(image: image, actions: [], entities: [], context: nil, updatedImage: { _, _ in }, closeHandler: {},
                options: .init(alone: alone), initialToolSettings: (EditImageCanvasToolSettings.defaults(), .pen), persistToolSettings: false, fixedViewportSize: NSMakeSize(720, 600)).configuration.meta
        }
        XCTAssertEqual(meta(alone: true)["backdrop"]?.asString, "blur")
        XCTAssertNil(meta(alone: false)["backdrop"])
    }

    func testImageCanvasAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Bool, EditImageCanvasStickerPicker?>.imageCanvasMakeStickerPicker.name, "imageCanvas.makeStickerPicker")
        XCTAssertFalse(AppActions.isRegistered(.imageCanvasMakeStickerPicker))
        AppActions.register(.imageCanvasMakeStickerPicker) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.imageCanvasMakeStickerPicker))
        AppActions.unregister(.imageCanvasMakeStickerPicker)
        XCTAssertFalse(AppActions.isRegistered(.imageCanvasMakeStickerPicker))
    }
}
