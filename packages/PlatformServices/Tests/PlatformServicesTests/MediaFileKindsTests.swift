import PlatformServices
import XCTest

final class MediaFileKindsTests: XCTestCase {
    func testAnEndingIsAFilmOrASound() {
        XCTAssertEqual(Set(MediaFileKinds.filmExtensions).count, MediaFileKinds.filmExtensions.count)
        XCTAssertTrue(Set(MediaFileKinds.filmExtensions).isDisjoint(with: MediaFileKinds.soundExtensions))
        XCTAssertTrue(Set(["mp4", "mov", "webm", "mkv", "avi"]).isSubset(of: MediaFileKinds.filmExtensions))
    }

    func testParametersAndCapitalsDoNotChangeAType() {
        XCTAssertTrue(MediaFileKinds.isSentAsFilm(mimeType: "video/mp4; codecs=\"avc1.42E01E\""))
        XCTAssertTrue(MediaFileKinds.isSentAsFilm(mimeType: "Video/QuickTime"))
        XCTAssertTrue(MediaFileKinds.isShownAsFilm(mimeType: "video/x-msvideo ;a=b"))
        XCTAssertFalse(MediaFileKinds.isSentAsFilm(mimeType: "video/webm; codecs=vp9"))
    }

    func testOnlyMpeg4AndQuickTimeFilmsAreSentAsMedia() {
        for type in ["video/mp4", "video/mov", "video/quicktime", "video/m4v"] {
            XCTAssertTrue(MediaFileKinds.isSentAsFilm(mimeType: type), type)
        }
        for type in ["video/webm", "video/mkv", "video/avi", "video/x-msvideo", "audio/mp4"] {
            XCTAssertFalse(MediaFileKinds.isSentAsFilm(mimeType: type), type)
        }
        XCTAssertTrue(MediaFileKinds.isShownAsFilm(mimeType: "video/quicktime"))
        XCTAssertTrue(MediaFileKinds.isShownAsFilm(mimeType: "video/x-msvideo"))
    }
}
