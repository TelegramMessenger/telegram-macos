import Foundation
import Postbox
import SwiftSignalKit
import TelegramMediaImages
import TelegramMediaResources
import XCTest
@testable import PreviewSenderUI

final class PreviewSenderArchiveReadinessTests: XCTestCase {
    override func tearDown() {
        PreviewSenderChatHooks.install(PreviewSenderChatHooks())
        super.tearDown()
    }

    func testArchiveWaitsForARenderAndHoldsOnlyTheFilesLeftInThePreview() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = ["kept.txt", "edited.mp4"].map(folder.appendingPathComponent)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: files[0])
        let id = arc4random()
        let both = previewArchive(id: id, files: files), one = previewArchive(id: id, files: [files[0]])
        let render = ValuePipe<PendingVideoRenderEvent>()
        PendingVideoRenders.shared.add(path: files[1].path, info: PendingVideoRenderInfo(duration: 1, dimensions: .zero, hasAudio: false, frame: { nil }), rendering: render.signal())
        defer {
            PendingVideoRenders.shared.cancel(path: files[1].path)
            for path in [folder.path, both.path, one.path] { try? FileManager.default.removeItem(atPath: path) }
        }
        let started = Atomic<[String: [String]]>(value: [:])
        var hooks = PreviewSenderChatHooks()
        hooks.archiveResourceReady = { resource in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: resource.path).sorted()) ?? []
            _ = started.modify { $0.merging([resource.path: names]) { $1 } }
            return .single(true)
        }
        PreviewSenderChatHooks.install(hooks)
        let readiness = PreviewSenderArchiveReadiness()
        defer { readiness.dispose() }
        func ready(_ path: String, _ files: [URL], within seconds: TimeInterval) -> Bool {
            let resource = LocalFileArchiveMediaResource(randomId: Int64(path.hashValue), path: path)
            readiness.observe([resource], files: files)
            let deadline = Date().addingTimeInterval(seconds)
            while !readiness.isReady(resource.id), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            return readiness.isReady(resource.id)
        }
        XCTAssertFalse(ready(both.path, files, within: 0.3))
        XCTAssertNil(started.with { $0[both.path] })
        try Data("edited".utf8).write(to: files[1])
        render.putNext(.completed(true))
        XCTAssertTrue(ready(both.path, files, within: 10))
        XCTAssertEqual(started.with { $0[both.path] }, ["edited.mp4", "kept.txt"])
        XCTAssertTrue(ready(one.path, [files[0]], within: 10))
        XCTAssertEqual(started.with { $0[one.path] }, ["kept.txt"])
    }

    func testSendChecksArchiveReadinessWhileTheArchiverReportsProgressOnItsOwnQueue() {
        let archiverQueue = Queue(name: "ArchiverContext")
        let finishedArchives = Atomic(value: 0)
        var hooks = PreviewSenderChatHooks()
        hooks.archiveResourceReady = { _ in
            Signal { subscriber in
                archiverQueue.async {
                    for tick in 0 ..< 20_000 {
                        subscriber.putNext(tick % 2 == 1)
                    }
                    subscriber.putNext(true)
                    _ = finishedArchives.modify { $0 + 1 }
                }
                return EmptyDisposable
            }
        }
        PreviewSenderChatHooks.install(hooks)

        let resources = (0 ..< 8).map { LocalFileArchiveMediaResource(randomId: Int64($0), path: "/tmp/archive-\($0)") }
        let readiness = PreviewSenderArchiveReadiness()
        readiness.observe(resources)

        let deadline = Date().addingTimeInterval(60)
        var reads = 0
        while finishedArchives.with({ $0 }) < resources.count || !resources.allSatisfy({ readiness.isReady($0.id) }), Date() < deadline {
            _ = resources.map { readiness.isReady($0.id) }
            reads += 1
            RunLoop.main.run(until: Date())
        }
        XCTAssertEqual(finishedArchives.with { $0 }, resources.count)
        XCTAssertTrue(resources.allSatisfy { readiness.isReady($0.id) })
        XCTAssertGreaterThan(reads, 100)
        readiness.dispose()
    }
}
