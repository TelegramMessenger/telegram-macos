@testable import ClientApp
import Foundation
import IsolatedProcess
import LoomCore
import PlatformServices
import Postbox
import TelegramCore
import XCTest

final class ClientGalleryTests: XCTestCase {
    private var sample: SampleApp!
    private var platform: RecordingPlatform!
    private let mira = SamplePeers.id(2), ada = SamplePeers.id(4)

    override func setUpWithError() throws {
        ProcessIsolatedBackend.install()
        try start()
    }

    private func start() throws {
        platform = RecordingPlatform(Platform.current)
        Platform.install(platform)
        sample = try SampleApp(self, opensSettings: false)
    }

    override func tearDown() {
        sample = nil
        Platform.install(Platform.headless())
    }

    private var main: ClientMain { sample.app.main! }
    private var screen: Screen? { sample.app.screens["gallery"] }
    private var shown: String? { screen?.value("item").fields?["id"]?.asString }
    private var player: ClientPlayer? { main.gallery.player }

    private func messages(_ peer: PeerId) throws -> [Message] {
        try XCTUnwrap(first(sample.account.postbox.transaction { transaction in
            var found: [Message] = []
            transaction.withAllMessages(peerId: peer, namespace: Namespaces.Message.Cloud) {
                if $0.tags.contains(.photoOrVideo) { found.append($0) }
                return true
            }
            return found.sorted { $0.index < $1.index }
        }))
    }

    private func name(_ message: Message) -> String { "client-gallery:\(message.stableId)" }

    private func see(_ message: Message) throws { try sample.settle("message \(message.id.id) in the gallery") { shown == name(message) } }

    private func open(_ message: Message) throws {
        if sample.history?.peerId != message.id.peerId { main.open(message.id.peerId) }
        try sample.tap(message)
        try see(message)
    }

    private func item(_ message: Message) throws -> ClientItem { try XCTUnwrap(main.media.item(message)) }

    private func ready(_ message: Message) throws -> ClientImage {
        let item = try item(message)
        try sample.settle("the full picture") { main.media.large(item)?.size == CGSize(width: Int(item.pixels.width), height: Int(item.pixels.height)) }
        return try XCTUnwrap(main.media.large(item))
    }

    private func isEnabled(_ slot: String) -> Bool? { screen?.value("item").fields?[slot]?.isTruthy }

    private func size(_ name: String = "galleryMedia") -> CGSize? {
        var size: CGSize?
        screen?.root.forEachDescendant { if $0.style.id == name { size = $0.frame.size } }
        return size
    }

    func testAClickOpensThePhotoAndTheArrowsMoveThroughTheChat() throws {
        let media = try messages(mira)
        XCTAssertEqual(media.count, 3)
        try open(media[1])
        try sample.settle("neighbours") { isEnabled("previous") == true && isEnabled("next") == true }
        XCTAssertEqual(try ready(media[1]).size, CGSize(width: 512, height: 512))
        XCTAssertEqual(try ready(media[0]).size, CGSize(width: 1920, height: 1200))
        XCTAssertEqual(size(), CGSize(width: 512, height: 512))

        try sample.tap("galleryNext")
        try see(media[2])
        XCTAssertEqual(isEnabled("next"), false)
        XCTAssertEqual(Desktop.taken?("right"), true)
        try see(media[2])
        XCTAssertEqual(Desktop.taken?("left"), true)
        XCTAssertEqual(Desktop.taken?("left"), true)
        try see(media[0])
        XCTAssertEqual(isEnabled("previous"), false)
        XCTAssertNil(player)
        try sample.settle("the wide photo to fit") { size() == CGSize(width: 940, height: 588) }
        try sample.tap("galleryNext")
        try see(media[1])

        XCTAssertEqual(Desktop.back?(), true)
        try sample.settle("the chat") { sample.app.window?.value("gallery") == .null }
        XCTAssertNil(screen)
        XCTAssertEqual(sample.history?.peerId, mira)
    }

    func testZoomGrowsStopsAtTheLimitsAndIsForgotten() throws {
        let media = try messages(mira)
        try open(media[1])
        try sample.settle("neighbours") { isEnabled("next") == true }
        try sample.tap("zoomOut")
        XCTAssertEqual(size()?.width, 512)
        try sample.tap("zoomIn")
        try sample.settle("a bigger photo") { size()?.width == 768 }
        for _ in 0 ..< 8 { screen?.send("galleryTool", ["zoomIn"]) }
        try sample.settle("the largest photo") { size()?.width == 4096 }
        for _ in 0 ..< 8 { screen?.send("galleryTool", ["zoomOut"]) }
        try sample.settle("the whole photo") { size()?.width == 512 }
        try sample.tap("galleryMedia", clicks: 2)
        try sample.settle("twice the size") { size()?.width == 1024 }
        for (distance, place) in [(20, 20), (400, 42), (-200, -42)] {
            try sample.drag("galleryMedia", by: CGFloat(distance))
            try sample.settle("the photo at \(place)") { screen?.value("pan").fields?["x"]?.asDouble == Double(place) }
        }
        try sample.tap("galleryMedia", clicks: 2)
        try sample.settle("the whole photo") { size()?.width == 512 && screen?.value("pan").fields?["x"]?.asDouble == 0 }
        try sample.tap("zoomIn")
        try sample.settle("a bigger photo") { size()?.width == 768 }
        try sample.tap("galleryPrevious")
        try see(media[0])
        try sample.tap("galleryNext")
        try sample.settle("the whole photo") { shown == name(media[1]) && size()?.width == 512 }
    }

    func testClosingAndSwitchingChatsFreePicturesPlayersAndTheScreen() throws {
        let media = try messages(mira)
        for close in [{ try self.sample.tap("galleryClose") }, { self.main.open(self.ada) }] {
            try open(media[1])
            try sample.settle("neighbours") { isEnabled("previous") == true && isEnabled("next") == true }
            weak var full = try ready(media[1])
            weak var beside = try ready(media[0])
            weak var open = screen
            try sample.tap("galleryNext")
            try sample.settle("playback") { player?.state == .playing }
            weak var playing = player
            weak var session = player?.film.session
            XCTAssertNotNil(full)
            XCTAssertNil(beside)
            try close()
            try sample.settle("free memory") { full == nil && playing == nil && session == nil && open == nil }
            XCTAssertEqual(sample.app.window?.value("gallery"), .null)
            XCTAssertNil(sample.app.screens["gallery"])
        }
    }

    func testAVideoPlaysPausesSeeksAndChangesItsSpeed() throws {
        let video = try messages(mira)[2]
        try open(video)
        try sample.settle("playback") { player?.state == .playing && (player?.position ?? 0) > 0.1 }
        try sample.settle("a picture") { player?.film.session.info?.hasPicture == true }
        try sample.tap("galleryPlay")
        try sample.settle("a pause") { player?.state == .paused }
        try sample.tap("galleryRate")
        try sample.settle("the next speed") { screen?.value("rate").asDouble == 1.5 }
        try sample.tap("galleryRate")
        try sample.tap("galleryRate")
        try sample.settle("the first speed") { screen?.value("rate").asDouble == 1 }
        let length = try XCTUnwrap(player?.duration)
        try sample.tap("gallerySeek")
        XCTAssertEqual(player?.position ?? -1, length / 2, accuracy: length / 50)
        for (share, place) in [(0.25, length / 4), (-3, 0), (7, length)] {
            screen?.send("sliderChange", ["gallerySeek", .double(share)])
            XCTAssertEqual(player?.position ?? -1, place, accuracy: 0.01)
        }
        try sample.tap("galleryPlay")
        try sample.settle("the end") { player == nil && screen?.value("playback") == .null }
        XCTAssertEqual(shown, name(video))
        try sample.tap("galleryPlay")
        try sample.settle("playback again") { player?.state == .playing }
    }

    func testNothingIsDecodedWithoutTheHelpers() throws {
        Platform.install(Platform.headless())
        try start()
        let media = try messages(mira)
        try open(media[1])
        sample.draw(60)
        XCTAssertNil(main.media.large(try item(media[1])))
        XCTAssertNotNil(size())
        try sample.tap("galleryNext")
        try see(media[2])
        try sample.settle("the failure") { player == nil }
        XCTAssertNil(main.media.large(try item(media[2])))
    }

    func testSaveAsWritesTheOriginalFile() throws {
        let photo = try messages(mira)[0], target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: target) }
        try open(photo)
        platform.panels.target = target
        try sample.tap("fastSave")
        try sample.settle("a file") { FileManager.default.fileExists(atPath: target.path) }
        let path = try XCTUnwrap(item(photo).original.flatMap { sample.account.postbox.mediaBox.completedResourcePath($0.resource) })
        XCTAssertEqual(try Data(contentsOf: target), try Data(contentsOf: URL(fileURLWithPath: path)))
        XCTAssertEqual(platform.panels.names.count, 1)
        XCTAssertEqual(shown, name(photo))
    }

    func testADeletedPhotoGivesItsPlaceToTheNextOne() throws {
        let media = try messages(mira)
        try open(media[1])
        try sample.settle("neighbours") { isEnabled("previous") == true && isEnabled("next") == true }
        for (gone, left) in [(1, 2), (2, 0)] {
            _ = TelegramEngine(account: sample.account).messages.deleteMessagesInteractively(messageIds: [media[gone].id], type: .forLocalPeer).start()
            try see(media[left])
        }
        _ = TelegramEngine(account: sample.account).messages.deleteMessagesInteractively(messageIds: [media[0].id], type: .forLocalPeer).start()
        try sample.settle("the chat") { screen == nil }
    }

    func testLockingClosesTheGalleryAndKeepsKeysAway() throws {
        try sample.app.lock.vault.enable("right")
        sample.app.lock.refresh()
        try open(try messages(mira)[2])
        try sample.settle("playback") { player?.state == .playing }
        weak var playing = player
        sample.app.lock.lock()
        try sample.settle("lock screen") { sample.shows("passcode") }
        XCTAssertFalse(sample.shows("gallery"))
        XCTAssertNil(screen)
        XCTAssertNil(playing)
        XCTAssertNotEqual(Desktop.taken?("left"), true)
    }
}
