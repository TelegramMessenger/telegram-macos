@testable import ClientApp
import Foundation
import IsolatedProcess
import LoomCore
import PlatformServices
import Postbox
import TelegramCore
import XCTest

final class ClientAudioTests: XCTestCase {
    private var sample: SampleApp!
    private let mira = SamplePeers.id(2), ada = SamplePeers.id(4)

    override func setUpWithError() throws {
        ProcessIsolatedBackend.install()
        sample = try SampleApp(self, opensSettings: false)
    }

    override func tearDown() {
        sample = nil
        Platform.install(Platform.headless())
    }

    private var main: ClientMain { sample.app.main! }
    private var player: ClientPlayer? { main.media.player }

    private func messages(_ tags: MessageTags) throws -> [Message] {
        try XCTUnwrap(first(sample.account.postbox.transaction { [ada] transaction in
            var found: [Message] = []
            transaction.withAllMessages(peerId: ada, namespace: Namespaces.Message.Cloud) {
                if !$0.tags.isDisjoint(with: tags) { found.append($0) }
                return true
            }
            return found.sorted { $0.index < $1.index }
        }))
    }

    private func press(_ message: Message) throws {
        if sample.history?.peerId != ada { main.open(ada) }
        try sample.settle("the voice message") { sample.history?.rows.contains { $0.key == Int(message.stableId) } == true }
        XCTAssertEqual(sample.history?.screen.emitted?("chatAudio", [.int(Int(message.stableId)), "play"]), true)
    }

    private func hear(_ message: Message) throws { try sample.settle("message \(message.id.id)") { player?.message == message.id && player?.state != .fetching } }

    private func paused(_ message: Message) throws {
        try press(message)
        try hear(message)
        try sample.tap("play")
        try sample.settle("a pause") { player?.state == .paused }
    }

    func testTheBarFollowsTheOrderOfTheChat() throws {
        let voices = try messages(.voiceOrInstantVideo)
        XCTAssertEqual(voices.count, 3)
        try paused(voices[0])
        try sample.tap("next")
        try hear(voices[1])
        try sample.tap("next")
        try hear(voices[2])
        try sample.tap("previous")
        try hear(voices[1])
        try sample.settle("the next one by itself") { player?.message == voices[2].id }
        try sample.settle("the end of the list") { player == nil && !sample.shows("player") }
    }

    func testTheBarStaysWhenAnotherChatIsOpened() throws {
        let voice = try messages(.voiceOrInstantVideo)[0]
        try paused(voice)
        weak var playing = player
        main.open(mira)
        try sample.settle("the other chat") { sample.history?.peerId == mira && sample.shows("header") }
        XCTAssertTrue(sample.shows("player"))
        XCTAssertNotNil(playing)
        XCTAssertTrue(player === playing)
        try sample.tap("play")
        try sample.settle("playback") { player?.state == .playing }
        let start = try XCTUnwrap(player?.position)
        try sample.settle("progress") { (player?.position ?? 0) > start + 0.1 }
    }

    func testSeekingStaysInsideTheMessage() throws {
        let voice = try messages(.voiceOrInstantVideo)[0], key = Value.int(Int(voice.stableId))
        try paused(voice)
        let length = try XCTUnwrap(player?.duration)
        try sample.tap("progress")
        XCTAssertEqual(player?.position ?? -1, length / 2, accuracy: length / 50)
        for (share, place) in [(0.25, length / 4), (-2, 0), (9, length)] {
            XCTAssertEqual(sample.history?.screen.emitted?("chatAudioScrub", [key, .double(share), true]), true)
            XCTAssertEqual(player?.position ?? -1, place, accuracy: 0.01)
        }
    }

    func testTheSpeedIsChosenAndKept() throws {
        let voices = try messages(.voiceOrInstantVideo)
        try paused(voices[0])
        for (title, rate) in [("1.5x", 1.5), ("2x", 2), ("1x", 1)] {
            try sample.tap("rate")
            try sample.tap(title)
            try sample.settle("speed \(title)") { player?.rate == rate && !sample.shows("menu") }
        }
        try sample.tap("rate")
        try sample.tap("2x")
        try sample.tap("next")
        try hear(voices[1])
        XCTAssertEqual(player?.rate, 2)
        try sample.tap("close")
        try sample.settle("no bar") { player == nil && !sample.shows("player") }
        try press(voices[0])
        try hear(voices[0])
        XCTAssertEqual(player?.rate, 2)
        try press(try messages(.music)[0])
        try hear(try messages(.music)[0])
        XCTAssertEqual(player?.rate, 1)
    }

    func testClosingTheBarStopsPlaybackAndFreesIt() throws {
        try paused(try messages(.music)[0])
        weak var playing = player
        weak var session = player?.film.session
        XCTAssertNotNil(session)
        try sample.tap("close")
        try sample.settle("free memory") { playing == nil && session == nil && !sample.shows("player") }
        XCTAssertNil(player)
    }

    func testAVideoInTheGalleryPausesTheBar() throws {
        try press(try messages(.music)[0])
        try sample.settle("music") { player != nil && sample.shows("player") }
        try sample.tap(try XCTUnwrap(try messages(.photoOrVideo).last))
        try sample.settle("the gallery") { main.gallery.player?.state == .playing }
        XCTAssertTrue(player == nil || player?.state == .paused)
    }

    func testLockingPausesTheBarAndHidesIt() throws {
        try sample.app.lock.vault.enable("right")
        sample.app.lock.refresh()
        try press(try messages(.voiceOrInstantVideo)[2])
        try hear(try messages(.voiceOrInstantVideo)[2])
        sample.app.lock.lock()
        try sample.settle("lock screen") { sample.shows("passcode") }
        XCTAssertEqual(player?.state, .paused)
        XCTAssertFalse(sample.shows("player"))
    }
}
