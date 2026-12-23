@testable import ClientApp
import Foundation
import ImageDecodeIsolated
import LoomCore
import MediaPlayback
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

class SampleStoriesTests: XCTestCase {
    var readsVideos = true

    override func setUp() {
        super.setUp()
        let helpers = HeadlessIsolatedHelpers()
        helpers.handle(IsolatedHelper.imageDecode.name) { _, answer in
            guard let image = DecodedImage(width: 1, height: 1, pixels: [255, 255, 255, 255]) else { return answer(.failure(.unsupportedInput)) }
            answer(.reply(ImageDecodeReply.encode(image)))
        }
        helpers.handle(IsolatedHelper.mediaPlayback.name) { [weak self] request, answer in
            func reply(_ words: [Int64], _ bytes: [UInt8] = []) { answer(.reply(Data(words.flatMap { word in (0 ..< 8).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } } + bytes))) }
            guard self?.readsVideos == true else { return answer(.failure(.unsupportedInput)) }
            switch request.payload.first {
            case 1: reply([0, 2, 2, 60_000_000, 0, 0])
            case 4: reply([0, 1, 1, 0], [UInt8](repeating: 255, count: 16))
            default: reply([0])
            }
        }
        Platform.install(Platform.headless(isolatedHelpers: helpers))
    }

    override func tearDown() {
        Platform.install(Platform.headless())
        super.tearDown()
    }

    func sample() throws -> SampleStories { try SampleStories(self) }
}

final class SampleStories {
    static let mira = SamplePeers.id(2), tomas = SamplePeers.id(3), ada = SamplePeers.id(4), noor = SamplePeers.id(5), own = SamplePeers.id(1)

    let app: SampleApp
    private let test: XCTestCase

    init(_ test: XCTestCase) throws {
        self.test = test
        app = try SampleApp(test, opensSettings: false)
        app.size = CGSize(width: 1000, height: 700)
        try app.settle("stories") { app.app.screens["stories"]?.value("stories").asList?.isEmpty == false }
    }

    var stories: ClientStories? { app.app.main?.stories }
    var labels: ClientLabels { ClientLabels(app.app.strings, events: app.app.events, account: app.account.peerId) }
    var viewer: ClientStoryViewer? { stories?.viewer }
    var media: ClientStoryMedia? { viewer?.media }
    var focus: [Int64] { (viewer?.focused).map { [$0.peerId.toInt64(), Int64($0.id)] } ?? [] }

    func unseen(_ id: PeerId) -> Int? { stories?.entries.first { $0.story.peer.id == id }?.story.unseenCount }

    func open(_ id: PeerId) throws {
        try app.tap("story-card-\(id.toInt64())")
        do {
            try app.settle("viewer") { viewer?.media?.phase == .playing }
        } catch {
            throw Failure("\(error), viewer \(viewer != nil), focus \(focus), phase \(String(describing: media?.phase)), loaded \(media?.isLoaded == true), paused \(viewer?.isPaused == true), facts \(viewer?.screen.value("data").fields ?? [:])")
        }
    }

    func step(back: Bool = false, _ what: String, _ done: () -> Bool) throws {
        viewer?.screen.send("advanceStory", [.bool(back)])
        try app.settle(what, done)
    }

    func end() { if let id = viewer?.focused { viewer?.screen.send("mediaPhase", ["finished", .string(ClientStoryViewer.key(id))]) } }

    func change(_ body: @escaping (Transaction) -> Void) { _ = test.first(app.account.postbox.transaction { body($0) }) }

    func reads() -> [PeerId] {
        test.first(app.account.postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeViewStories, limit: 20))?.entries.map(\.peerId) ?? []
    }
}
