import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import TelegramStart

final class FilmLayerTests: XCTestCase {
    private func frame(_ width: Int, _ height: Int, turn: PlatformVideoFrame.Turn = .none, luma: (Int) -> UInt8) throws -> PlatformVideoFrame {
        let count = width * height, planes = (0 ..< count).map(luma) + [UInt8](repeating: 90, count: count / 4) + [UInt8](repeating: 240, count: count / 4)
        return try XCTUnwrap(PlatformVideoFrame(width: width, height: height, look: .init(turn: turn), planes: planes))
    }

    private func settle() {
        let settled = expectation(description: "main queue")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 5)
    }

    func testOnlyTheLastFrameIsDrawnUpright() throws {
        let layer = FilmLayer()
        layer.show(try frame(8, 4) { _ in 16 })
        layer.show(try frame(4, 2, turn: .quarter) { $0 == 0 ? 180 : 81 })
        XCTAssertNil(layer.contents)
        settle()
        let picture = try XCTUnwrap(layer.contents as? LoomPixelImage)
        XCTAssertEqual([picture.width, picture.height], [2, 4])
        let light = stride(from: 0, to: picture.pixels.count, by: 4).map { Int(picture.pixels[$0 + 1]) }
        XCTAssertEqual(light.firstIndex(of: light.max() ?? 0), 1)
        XCTAssertGreaterThan(picture.pixels[2], picture.pixels[0])
    }

    func testClearingWinsOverAWaitingFrame() throws {
        let layer = FilmLayer()
        layer.show(try frame(4, 2) { _ in 100 })
        layer.clear()
        settle()
        XCTAssertNil(layer.contents)
        layer.setAspectFill(false)
        XCTAssertEqual(layer.contentsGravity, .resizeAspect)
    }

    func testAPreviewOfASharedScreenFillsItsViewWithTheWholePicture() throws {
        let surface = StartFilms.shareSurface(), other = StartFilms.shareSurface()
        let view = try XCTUnwrap(surface.content as? LoomHostView), film = try XCTUnwrap(surface.frames as? FilmLayer)
        XCTAssertFalse(view === other.content)
        view.frame = CGRect(x: 10, y: 20, width: 135, height: 90)
        XCTAssertTrue(film.superlayer === view.layer)
        XCTAssertEqual(film.frame, CGRect(x: 0, y: 0, width: 135, height: 90))
        XCTAssertEqual(film.contentsGravity, .resizeAspect)
        surface.frames.show(try frame(4, 2) { _ in 100 })
        settle()
        XCTAssertEqual((film.contents as? LoomPixelImage)?.width, 4)
    }

    #if os(Linux)
    func testTheLinuxAppShowsThePreviewsOfItsScreensAndWindowsInThisView() {
        XCTAssertTrue(StartServices.options().shareSurface()?.frames is FilmLayer)
    }
    #endif
}
