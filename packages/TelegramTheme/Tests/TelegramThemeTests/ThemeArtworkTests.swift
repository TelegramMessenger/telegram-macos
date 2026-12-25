import Colors; import Foundation
import ColorPalette
import LoomCore; import LoomGeometry; import LoomUI
import XCTest
@testable import TelegramTheme

final class ThemeArtworkTests: XCTestCase {
    private struct Bytes {
        let width: Int
        let values: [UInt8]

        init(_ image: LoomPixelImage) {
            var drawing = LoomPictureDrawing(size: image.pixelSize, space: deviceColorSpace)
            drawing.draw(image, in: drawing.bounds, quality: .none, blend: .copy)
            var values: [UInt8] = []
            _ = drawing.image { pixels, width, height, bytesPerRow in
                for row in 0 ..< height { values += pixels[row * bytesPerRow ..< row * bytesPerRow + width * 4] }
            }
            (width, self.values) = (image.width, values)
        }

        subscript(x: Int, y: Int) -> [UInt8] { Array(values[(y * width + x) * 4 ..< (y * width + x) * 4 + 4]) }
    }

    private let size = CGSize(width: 20, height: 20)
    private let red = PlatformColor(0xff0000)
    private let blue = PlatformColor(0x0000ff)

    private func upperHalf(_ color: PlatformColor) -> LoomPixelImage {
        var drawing = LoomPictureDrawing(size: size, space: deviceColorSpace)
        drawing.fill(CGRect(x: 0, y: 10, width: 20, height: 10), color.cgColor)
        return drawing.image()!
    }

    private func draw(_ layers: [ThemeArtworkLayer], rotated: Bool = false) -> Bytes {
        Bytes(renderThemeArtwork(size, layers, rotated: rotated, scale: 1))
    }

    func testShapesKeepTheirColorAndCoverage() {
        let disc = draw([.shape(#"<circle cx="10" cy="10" r="8"/>"#, red)])
        XCTAssertEqual(disc[10, 10], [0, 0, 255, 255])
        XCTAssertEqual(disc[0, 0], [0, 0, 0, 0])
        XCTAssertTrue((1 ... 254).contains(disc[4, 4][3]))
        XCTAssertEqual(disc[4, 4][2], disc[4, 4][3])
    }

    func testAClipHoldsForEveryLayerAfterIt() {
        let art = draw([.clip(#"<rect width="10" height="20"/>"#), .fill(red.cgColor), .shape(#"<rect y="10" width="20" height="10"/>"#, blue, copy: true)])
        XCTAssertEqual(art[5, 5], [0, 0, 255, 255])
        XCTAssertEqual(art[5, 15], [255, 0, 0, 255])
        XCTAssertEqual(art[15, 5], [0, 0, 0, 0])
        XCTAssertEqual(art[15, 15], [0, 0, 0, 0])
    }

    func testACopiedShapeReplacesWhatIsUnderIt() {
        let glass = blue.withAlphaComponent(0.5), square = #"<rect width="20" height="20"/>"#
        XCTAssertEqual(draw([.fill(red.cgColor), .shape(square, glass, copy: true)])[10, 10], [128, 0, 0, 128])
        let mixed = draw([.fill(red.cgColor), .shape(square, glass)])[10, 10]
        XCTAssertEqual([mixed[0], mixed[1], mixed[3]], [128, 0, 255])
        XCTAssertEqual(Int(mixed[2]), 127, accuracy: 1)
    }

    func testOnlyImagesMasksAndGradientsTurn() {
        let image = upperHalf(red)
        XCTAssertEqual(draw([.image(image, size.bounds)])[10, 2], [0, 0, 255, 255])
        XCTAssertEqual(draw([.image(image, size.bounds)], rotated: true)[10, 2], [0, 0, 0, 0])
        XCTAssertEqual(draw([.image(image, size.bounds)], rotated: true)[10, 17], [0, 0, 255, 255])
        XCTAssertEqual(draw([.mask(image), .fill(blue.cgColor)], rotated: true)[10, 17], [255, 0, 0, 255])
        XCTAssertEqual(draw([.shape(#"<rect width="20" height="10"/>"#, red)], rotated: true)[10, 2], [0, 0, 255, 255])
    }

    func testACutoutOpensTheLayersBelow() {
        let art = draw([.fill(red.cgColor), .imageCutout(upperHalf(.black), size.bounds)])
        XCTAssertEqual(art[10, 2], [0, 0, 0, 0])
        XCTAssertEqual(art[10, 17], [0, 0, 255, 255])
    }

    func testDifferenceInvertsAnOpaquePicture() {
        let art = draw([.mask(upperHalf(.black)), .difference, .fill(.white), .image(upperHalf(red), size.bounds)])
        XCTAssertEqual(art[10, 2], [255, 255, 0, 255])
        XCTAssertEqual(art[10, 17], [0, 0, 0, 0])
    }

    func testAGradientRunsFromTheFirstColorAtTheBottom() {
        let art = draw([.gradient([red, blue])])
        XCTAssertGreaterThan(art[10, 18][2], art[10, 18][0])
        XCTAssertGreaterThan(art[10, 1][0], art[10, 1][2])
        let rounded = draw([.gradient([red, blue], cornerRadius: 10)])
        XCTAssertEqual(rounded[0, 0], [0, 0, 0, 0])
        XCTAssertGreaterThan(rounded[2, 10][2], rounded[2, 10][0])
        XCTAssertGreaterThan(rounded[17, 10][0], rounded[17, 10][2])
    }

    func testAStrokeLeavesItsMiddleOpen() {
        let ring = draw([.stroke(red, lineWidth: 2, inset: 3)])
        XCTAssertEqual(ring[10, 10], [0, 0, 0, 0])
        XCTAssertEqual(ring[3, 10], [0, 0, 255, 255])
    }
}
