import PlatformServices
import XCTest
@testable import ImageCanvasUI

final class VideoEditorCompositionTests: XCTestCase {
    func testThePreviewShowsTheWholePicture() {
        let previous = Platform.current, films = StandInFilms()
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(films: films.films))
        EditVideoEditorSession(context: nil, url: URL(fileURLWithPath: "/film.mp4"), edited: nil, info: nil, onCancelled: nil, completion: { _, _ in }).detach()
        XCTAssertEqual(films.screen.fills, false)
    }
}
