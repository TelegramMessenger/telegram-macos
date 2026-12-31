import LoomCore
import LoomUI
import LottiePlayer
import SwiftSignalKit
import TelegramTheme
import XCTest
@testable import ImageCanvasUI

final class EditImageCanvasAnimatedPhotoTests: XCTestCase {
    private final class Corners: LottieRendererBridge {
        let moves: Bool, asked: Atomic<[Double]>
        let hasTerminalFailure = false, terminalFailureCheck = { false }
        init(moves: Bool, asked: Atomic<[Double]> = Atomic(value: [])) { (self.moves, self.asked) = (moves, asked) }
        func startFrame() -> Int32 { 0 }
        func endFrame() -> Int32 { 600 }
        func fps() -> Int32 { 30 }
        func setColor(_: PlatformColor, forKeyPath _: String) {}
        func renderFrameIfPossible(with _: Int32, pixels _: inout [UInt8], width _: Int32, height _: Int32, bytesPerRow _: Int32) -> Bool { false }
        func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout _: TimeInterval) -> Bool {
            _ = asked.modify { $0 + [Double(index) / 30] }
            let colors: [[UInt8]] = [[0, 0, 255, 255], [0, 255, 0, 255], [255, 0, 0, 255], [moves ? UInt8(index % 200) : 0, 255, 255, 255]]
            let rows = [0, 2].map { line in (0 ..< 2).flatMap { side in Array(repeating: colors[line + side], count: Int(width) / 2).joined() } }
            for y in 0 ..< Int(height) { pixels.replaceSubrange((y * Int(bytesPerRow)) ..< (y * Int(bytesPerRow) + Int(width) / 2 * 8), with: rows[y * 2 / Int(height)]) }
            return true
        }
    }

    private let asked = Atomic<[Double]>(value: [])
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tgs"), reference = CGSize(width: 120, height: 160)

    override func setUpWithError() throws { try Data([1]).write(to: file) }

    override func tearDownWithError() throws {
        makeLottieRenderer = nil
        try FileManager.default.removeItem(at: file)
    }

    private func edit() throws -> EditedImageData {
        func entity(_ id: Int64, _ content: EditImageCanvasEntity.Content, _ x: CGFloat, _ y: CGFloat, _ rotation: CGFloat = 0) -> EditImageCanvasEntity {
            .init(id: id, content: content, position: CGPoint(x: x, y: y), scale: rotation < 0 ? 1.5 : 1, rotation: rotation, mirrored: rotation < 0, referenceSize: reference)
        }
        let sticker = EditImageCanvasEntity.Content.sticker(.init(image: try canvasBitmap(64, 64), baseSize: CGSize(width: 40, height: 40), animation: .init(kind: .lottie, path: file.path)))
        let shape = EditImageCanvasEntity.Content.shape(.init(type: .rectangle, drawType: .fill, color: .init(PlatformColor(0x202020)), lineWidth: 0.1, size: CGSize(width: 50, height: 30)))
        let text = EditImageCanvasEntity.Text(string: "Over it", style: .filled, font: EditImageCanvasEntity.TextFont.allCases[0], alignment: .center, color: .white, fontSize: 0.2, width: 90)
        let stroke = EditImageDrawTouch(action: .draw, lines: [CGPoint(x: 5, y: 5), CGPoint(x: 60, y: 80), CGPoint(x: 110, y: 20)], canvasSize: reference, color: PlatformColor(0xff00ff), width: 6)
        return EditedImageData(originalUrl: file, paintings: [stroke], entities: [
            entity(1, shape, 30, 40), entity(2, sticker, 40, 50, 0.4), entity(3, shape, 60, 70), entity(4, sticker, 80, 90, -0.7), entity(5, .text(text), 80, 100),
        ])
    }

    private func photo(_ scale: Int) throws -> LoomPixelImage {
        try canvasBitmap(120 * scale, 160 * scale, space: canvasSRGB, opaque: true, [([0.2, 0.4, 0.8], CGRect(x: 0, y: 0, width: 120 * scale, height: 160 * scale)), ([0.9, 0.8, 0.1], CGRect(x: 0, y: 0, width: 60 * scale, height: 50 * scale))])
    }

    private func shown(_ edit: EditedImageData, _ photo: LoomPixelImage, in stage: CGSize, scale: CGFloat) throws -> (artwork: EditImageCanvasAnimatedPhoto, stage: SimpleLayer) {
        let artwork = try XCTUnwrap(edit.animatedPhoto(photo) as? EditImageCanvasAnimatedPhoto), root = SimpleLayer()
        root.isGeometryFlipped = true
        root.addSublayer(artwork.layer)
        for layer in [root, artwork.layer] { (layer.contentsScale, layer.frame) = (scale, CGRect(origin: .zero, size: stage)) }
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in artwork.stickers != nil }, object: nil)], timeout: 5)
        return (artwork, root)
    }

    private func times(_ seconds: Double) -> [Double] {
        run(seconds)
        return asked.with { $0 }
    }

    private func run(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    func testThePreviewHasThePixelsOfTheComposedPhoto() throws {
        makeLottieRenderer = { _, _, _ in Corners(moves: false) }
        for (scale, stage) in [(1, reference), (2, reference), (1, CGSize(width: 200, height: 160)), (2, CGSize(width: 120, height: 220))] {
            let name = "\(scale) \(stage)", edit = try edit(), photo = try photo(scale), (artwork, root) = try shown(edit, photo, in: stage, scale: CGFloat(scale))
            artwork.setPlayable(true)
            run(0.4)
            artwork.setPlayable(false)
            var composed: LoomPixelImage?
            let done = expectation(description: name)
            DispatchQueue.global().async {
                composed = edit.videoOverlay(base: photo)?(0)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
            let picture = try XCTUnwrap(LoomLayerSnapshot.image(of: root)), old = try XCTUnwrap(composed)
            let place = CGRect(x: (Int(stage.width) - 120) / 2 * scale, y: (Int(stage.height) - 160) / 2 * scale, width: 120 * scale, height: 160 * scale)
            XCTAssertEqual([picture.width, picture.height], [Int(stage.width) * scale, Int(stage.height) * scale], name)
            func pixels(_ image: LoomPixelImage?) throws -> Data { try XCTUnwrap(PlatformImage(XCTUnwrap(image)).pixels(width: old.width, height: old.height, colorSpace: .sRGB)).premultipliedRGBA }
            XCTAssertTrue(try pixels(picture.cropping(to: place)) == pixels(old), name)
        }
    }

    func testTheMainThreadAndAQueueAskOneFilmForItsFramesAtOnce() throws {
        makeLottieRenderer = { _, _, _ in Corners(moves: true) }
        let edit = try edit(), photo = try photo(1), stuck = DispatchWorkItem { fatalError("The film stands still") }, lock = NSLock()
        let made = expectation(description: "made"), done = expectation(description: "done")
        var film: ((Double) -> LoomPixelImage?)?, drawn: [Int: Set<Data?>] = [:]
        DispatchQueue.global().async { film = edit.videoOverlay(base: photo); made.fulfill() }
        wait(for: [made], timeout: 5)
        func ask(_ steps: [Int]) {
            for step in steps { let pixels = film?(Double(step) / 30 + 0.01).flatMap { PlatformImage($0).pixels?.premultipliedRGBA }; lock.withLock { _ = drawn[step, default: []].insert(pixels) } }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: stuck)
        DispatchQueue.global().async { ask(Array(0 ..< 40)); done.fulfill() }
        ask((0 ..< 40).reversed())
        wait(for: [done], timeout: 20)
        stuck.cancel()
        XCTAssertEqual(drawn.values.map(\.count), Array(repeating: 1, count: 40))
        XCTAssertEqual(Set(drawn.values.flatMap { $0 }.compactMap { $0 }).count, 40)
    }

    func testOnlyTheStickersAreDrawnAgain() throws {
        makeLottieRenderer = { _, _, _ in Corners(moves: true) }
        let (artwork, _) = try shown(edit(), photo(2), in: reference, scale: 2), still = try XCTUnwrap(artwork.layer.contents) as AnyObject
        var pictures: [ObjectIdentifier: [AnyObject]] = [:]
        func look(_ layer: LoomPlatformLayer) {
            if let next = layer.contents as AnyObject?, pictures[ObjectIdentifier(layer)]?.last !== next { pictures[ObjectIdentifier(layer), default: []].append(next) }
            layer.sublayers?.forEach(look)
        }
        artwork.stickers?.onUpdate = { look(artwork.layer) }
        artwork.setPlayable(true)
        run(1)
        let counts = pictures.values.map(\.count).sorted()
        XCTAssertTrue(artwork.layer.contents as AnyObject === still)
        XCTAssertEqual(counts.dropLast(2).max(), 1)
        XCTAssertGreaterThan(try XCTUnwrap(counts.suffix(2).first), 5)
    }

    func testTheStickersRestWithTheirStageAndGoOnFromThere() throws {
        makeLottieRenderer = { [asked] _, _, _ in Corners(moves: true, asked: asked) }
        let (artwork, _) = try shown(edit(), photo(1), in: reference, scale: 1)
        [true, false].forEach(artwork.setPlayable)
        XCTAssertEqual(times(0.3), [])
        artwork.setPlayable(true)
        XCTAssertGreaterThan(times(0.6).count, 3)
        artwork.setPlayable(false)
        let rest = times(0.3)
        XCTAssertEqual(times(0.5), rest)
        artwork.setPlayable(true)
        let next = times(0.6).dropFirst(rest.count)
        XCTAssertGreaterThan(next.count, 3)
        for time in next.prefix(2) { XCTAssertEqual(time, try XCTUnwrap(rest.last), accuracy: 0.3) }
    }
}
