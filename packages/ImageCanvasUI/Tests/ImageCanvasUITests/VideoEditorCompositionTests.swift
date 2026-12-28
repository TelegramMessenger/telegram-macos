import PlatformServices
import PlatformTestSupport
import XCTest
@testable import ImageCanvasUI

final class VideoEditorCompositionTests: XCTestCase {
    private final class Films: PlatformFilms, PlatformMediaDecoding {
        let composed = StandInScreen(), ordinary = StandInScreen()
        private lazy var films = PortableFilms(decoder: self, encoders: .init(picture: { _ in nil }, sound: { _ in nil }, sample: { _, _ in self }), makeVideoMedia: { _ in nil }, makeSurface: { self.composed })
        var mediaEditing: PlatformMediaEditing { films.mediaEditing }
        var makeVideoMedia: (IsolatedBackend) -> PlatformVideoMedia? { films.makeVideoMedia }
        func makeMediaPlayer() -> PlatformMediaPlayer { PortableMediaPlayer(surface: ordinary, open: { _, _, _, _ in nil }) }
        func makeLoopingVideoPlayer(url: URL, range: PlatformMediaRange?) -> PlatformLoopingVideoPlayer { films.makeLoopingVideoPlayer(url: url, range: range) }
        func makeVideoEditSession(url: URL) -> PlatformVideoEditSession? { nil }
        func makeVideoFileExport(_ request: PlatformVideoFileExportRequest) -> PlatformVideoFileExport? { nil }
        func contents(of url: URL) -> PlatformMediaContents? { nil }
        func openPictures(of url: URL) -> PlatformMediaPictureReader? { nil }
        func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? { nil }
    }

    func testPreviewTakesTheCompositionPlayerNotTheOneForFiles() {
        let previous = Platform.current, films = Films()
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(films: films))
        EditVideoEditorSession(context: nil, url: URL(fileURLWithPath: "/film.mp4"), edited: nil, onCancelled: nil, completion: { _, _ in }).detach()
        XCTAssertEqual(films.composed.fills, false, "the preview went to the player that knows only files")
    }
}
