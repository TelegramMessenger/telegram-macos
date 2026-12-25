import MediaPlayerCore
import XCTest
@testable import TelegramMedia

final class LiveMediaPartsPlayerTests: XCTestCase {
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
