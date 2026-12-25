import MediaPlayerCore
import XCTest
@testable import TelegramMedia

final class LiveMediaPartsPlayerTests: XCTestCase {
    func testAFileThatIsNoFilmHasNoInfo() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        try Data(repeating: 7, count: 4_000).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(LiveMediaPartsPlayer.info(path: url.path))
        XCTAssertNil(LiveMediaPartsPlayer.info(path: url.path + ".missing"))
    }

    func testAPlayerWithoutPartsKeepsTheTimeItWasSentTo() {
        let player = LiveMediaPartsPlayer(view: MediaPlayerView())
        var status: MediaPlayerStatus?
        let disposable = player.status.start(next: { status = $0 })
        defer { disposable.dispose() }
        player.setParts([])
        player.seek(timestamp: 5, play: true)
        XCTAssertTrue(waitUntil { status?.timestamp == 5 })
        player.pause()
    }
}
