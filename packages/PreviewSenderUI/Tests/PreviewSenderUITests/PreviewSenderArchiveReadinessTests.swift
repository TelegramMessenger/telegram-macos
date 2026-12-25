import Foundation
import Postbox
import SwiftSignalKit
import TelegramMediaImages
import TelegramMediaResources
import XCTest
import PreviewSenderRules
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
        let id = UInt32.random(in: .min ... .max)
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
            return .single(.ready)
        }
        PreviewSenderChatHooks.install(hooks)
        let readiness = PreviewSenderArchiveReadiness()
        defer { readiness.dispose() }
        func ready(_ path: String, _ files: [URL], within seconds: TimeInterval) -> Bool {
            let resource = LocalFileArchiveMediaResource(randomId: Int64(path.hashValue), path: path)
            readiness.observe([resource], files: files)
            let deadline = Date().addingTimeInterval(seconds)
            while readiness.state(resource.id) != .ready, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            return readiness.state(resource.id) == .ready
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

    func testArchiveHoldsEveryPickedFileOnce() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let long = "1. " + String(repeating: "a", count: 252)
        let names = ["report.pdf", "report.pdf", "Report.PDF", "docs", "docs", ".env", long]
        let files = names.enumerated().map { root.appendingPathComponent("\($0)").appendingPathComponent($1) }
        for (index, file) in files.enumerated() {
            let folder = names[index] == "docs"
            try manager.createDirectory(at: folder ? file : file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([UInt8(index)]).write(to: folder ? file.appendingPathComponent("inside") : file)
        }
        let archive = previewArchive(id: UInt32.random(in: .min ... .max), files: files)
        defer { for path in [root.path, archive.path] { try? manager.removeItem(atPath: path) } }
        var hooks = PreviewSenderChatHooks()
        hooks.archiveResourceReady = { _ in .single(.ready) }
        PreviewSenderChatHooks.install(hooks)
        for _ in 0 ..< 2 {
            let resource = LocalFileArchiveMediaResource(randomId: Int64(archive.path.hashValue), path: archive.path), readiness = PreviewSenderArchiveReadiness()
            defer { readiness.dispose() }
            readiness.observe([resource], files: files)
            let deadline = Date().addingTimeInterval(10)
            while readiness.state(resource.id) != .ready, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            XCTAssertEqual(readiness.state(resource.id), .ready)
            let entries = try manager.contentsOfDirectory(at: URL(fileURLWithPath: archive.path), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            let contents = entries.compactMap { (try? Data(contentsOf: $0)) ?? (try? Data(contentsOf: $0.appendingPathComponent("inside"))) }
            XCTAssertEqual(entries.count, files.count)
            XCTAssertEqual(Set(contents), Set(files.indices.map { Data([UInt8($0)]) }))
            XCTAssertTrue(Set(entries.map(\.lastPathComponent)).isSuperset(of: ["report.pdf", "report (1).pdf", "docs", "docs (1)", "_env"]))
        }
    }

    func testAFileThatCannotBeCopiedAndAnArchiveThatFailsKeepTheirReason() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let archive = previewArchive(id: UInt32.random(in: .min ... .max), files: [missing])
        defer { try? FileManager.default.removeItem(atPath: archive.path) }
        let resource = LocalFileArchiveMediaResource(randomId: Int64(archive.path.hashValue), path: archive.path)
        for (files, answer, expected) in [([missing], .ready, .failed), ([], .failed, .failed), ([], .tooLarge, .tooLarge)] as [([URL], PreviewSenderArchiveState, PreviewSenderArchiveState)] {
            var hooks = PreviewSenderChatHooks()
            hooks.archiveResourceReady = { _ in .single(answer) }
            PreviewSenderChatHooks.install(hooks)
            let readiness = PreviewSenderArchiveReadiness()
            defer { readiness.dispose() }
            XCTAssertEqual(readiness.state(resource.id), .waiting)
            readiness.observe([resource], files: files)
            let deadline = Date().addingTimeInterval(10)
            while readiness.state(resource.id) == .waiting, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            XCTAssertEqual(readiness.state(resource.id), expected)
        }
    }

    func testAShownFailureIsTriedAgainOnceForEachSendAndARepairedFolderIsReady() {
        let tries = Atomic(value: 0), removed = Atomic(value: 0), answer = Atomic<PreviewSenderArchiveState>(value: .failed)
        var hooks = PreviewSenderChatHooks()
        hooks.archiveResourceReady = { _ in
            _ = tries.modify { $0 + 1 }
            return .single(.waiting) |> then(.single(answer.with { $0 }) |> delay(0.05, queue: .concurrentDefaultQueue()))
        }
        hooks.removeArchiveResource = { _ in _ = removed.modify { $0 + 1 } }
        PreviewSenderChatHooks.install(hooks)
        let resource = LocalFileArchiveMediaResource(randomId: 1, path: "/tmp/archive-retry"), other = LocalFileArchiveMediaResource(randomId: 2, path: "/tmp/archive-other")
        let readiness = PreviewSenderArchiveReadiness()
        defer { readiness.dispose() }
        var finished = 0
        readiness.retryFinished = { finished += 1 }
        func settle(_ state: PreviewSenderArchiveState) {
            let deadline = Date().addingTimeInterval(10)
            while readiness.state(resource.id) != state, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            XCTAssertEqual(readiness.state(resource.id), state)
        }
        func counts() -> [Int] { [tries.with { $0 }, removed.with { $0 }, finished] }

        readiness.observe([resource])
        XCTAssertFalse(readiness.retry())
        settle(.failed)
        XCTAssertFalse(readiness.retry(), "the reason has to be shown first")
        readiness.failureShown()
        settle(.failed)
        XCTAssertEqual(counts(), [1, 0, 0], "showing the reason starts nothing")

        _ = answer.swap(.tooLarge)
        XCTAssertTrue(readiness.retry())
        XCTAssertTrue(readiness.retry(), "a second click waits for the same try")
        XCTAssertEqual(readiness.state(resource.id), .waiting)
        settle(.tooLarge)
        XCTAssertFalse(readiness.isRetrying)
        XCTAssertFalse(readiness.retry(), "the held send shows the new reason")
        XCTAssertEqual(counts(), [2, 1, 1])

        readiness.failureShown()
        _ = answer.swap(.ready)
        XCTAssertTrue(readiness.retry())
        settle(.ready)
        XCTAssertFalse(readiness.retry())
        XCTAssertEqual(counts(), [3, 2, 2])

        readiness.failureShown()
        readiness.observe([other])
        XCTAssertFalse(readiness.retry(), "other files start without the old failure")
    }

    func testANewTryEndsWithTheFinishedArchiveOrTheFirstFailureAndNotWhilePacking() {
        var pipes: [MediaResourceId: ValuePipe<PreviewSenderArchiveState>] = [:]
        let resources = (1 ... 2).map { LocalFileArchiveMediaResource(randomId: $0, path: "/tmp/archive-try-\($0)") }
        for resource in resources { pipes[resource.id] = ValuePipe() }
        let signals = pipes.mapValues { $0.signal() }
        var hooks = PreviewSenderChatHooks()
        hooks.archiveResourceReady = { signals[$0.id]! }
        PreviewSenderChatHooks.install(hooks)
        for (end, isFirstEnough) in [(PreviewSenderArchiveState.failed, true), (.tooLarge, true), (.ready, false)] {
            let readiness = PreviewSenderArchiveReadiness()
            defer { readiness.dispose() }
            var finished = 0
            readiness.retryFinished = { finished += 1 }
            func send(_ states: [PreviewSenderArchiveState]) {
                let deadline = Date().addingTimeInterval(10)
                repeat {
                    for (resource, state) in zip(resources, states) { pipes[resource.id]!.putNext(state) }
                    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                } while resources.map({ readiness.state($0.id) }) != states && Date() < deadline
                XCTAssertEqual(resources.map { readiness.state($0.id) }, states)
            }
            readiness.observe(resources)
            send([.failed, .waiting])
            readiness.failureShown()
            XCTAssertTrue(readiness.retry())
            for states in [[.waiting, .waiting], [.packing, .waiting], [.packing, .packing]] as [[PreviewSenderArchiveState]] {
                send(states)
                XCTAssertEqual(finished, 0, "\(states)")
                XCTAssertTrue(readiness.isRetrying)
            }
            send([end, .packing])
            XCTAssertEqual(finished, isFirstEnough ? 1 : 0, "\(end)")
            send([end, .ready])
            send([end, .ready])
            XCTAssertEqual(finished, 1, "\(end)")
        }
    }

    func testArchiveHoldsWhatPickedLinksPointTo() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString), photos = root.appendingPathComponent("photos"), picked = root.appendingPathComponent("picked")
        for folder in [photos, picked] { try manager.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("photo".utf8).write(to: photos.appendingPathComponent("1.jpg"))
        let links = [("folder", "../photos"), ("file", "../photos/1.jpg"), ("absolute", photos.path), ("broken", "../" + root.lastPathComponent)]
        for (name, target) in links { try manager.createSymbolicLink(atPath: picked.appendingPathComponent(name).path, withDestinationPath: target) }
        let files = links.map { picked.appendingPathComponent($0.0) }, archive = previewArchive(id: UInt32.random(in: .min ... .max), files: files)
        defer { for path in [root.path, archive.path] { try? manager.removeItem(atPath: path) } }
        var hooks = PreviewSenderChatHooks()
        hooks.archiveResourceReady = { _ in .single(.ready) }
        PreviewSenderChatHooks.install(hooks)
        let resource = LocalFileArchiveMediaResource(randomId: Int64(archive.path.hashValue), path: archive.path), readiness = PreviewSenderArchiveReadiness()
        defer { readiness.dispose() }
        readiness.observe([resource], files: files)
        let deadline = Date().addingTimeInterval(10)
        while readiness.state(resource.id) != .ready, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(readiness.state(resource.id), .ready)
        for name in ["folder", "file", "absolute"] { try manager.removeItem(at: picked.appendingPathComponent(name)) }
        for name in ["folder/1.jpg", "file", "absolute/1.jpg"] {
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: archive.path + "/" + name)), Data("photo".utf8), name)
        }
        XCTAssertFalse(manager.fileExists(atPath: archive.path + "/broken"))
    }

    func testSendChecksArchiveReadinessWhileTheArchiverReportsProgressOnItsOwnQueue() {
        let archiverQueue = Queue(name: "ArchiverContext")
        let finishedArchives = Atomic(value: 0)
        let resources = (0 ..< 8).map { LocalFileArchiveMediaResource(randomId: Int64($0), path: "/tmp/archive-\($0)") }
        let readiness = PreviewSenderArchiveReadiness()
        let reads = Atomic(value: 0)
        var hooks = PreviewSenderChatHooks()
        hooks.archiveResourceReady = { archive in
            Signal { subscriber in
                archiverQueue.async {
                    let last = finishedArchives.with { $0 == resources.count - 1 }
                    for tick in 0 ..< 20_000 {
                        let state: PreviewSenderArchiveState = tick % 2 == 1 ? .ready : .waiting
                        subscriber.putNext(state)
                        if last && tick.isMultiple(of: 125) {
                            DispatchQueue.main.async {
                                XCTAssertEqual(readiness.state(archive.id), state)
                                _ = reads.modify { $0 + 1 }
                            }
                        }
                    }
                    subscriber.putNext(.ready)
                    _ = finishedArchives.modify { $0 + 1 }
                }
                return EmptyDisposable
            }
        }
        PreviewSenderChatHooks.install(hooks)

        readiness.observe(resources)

        let deadline = Date().addingTimeInterval(60)
        while finishedArchives.with({ $0 }) < resources.count || reads.with({ $0 }) < 160 || !resources.allSatisfy({ readiness.state($0.id) == .ready }), Date() < deadline {
            _ = resources.map { readiness.state($0.id) }
            RunLoop.main.run(until: Date())
        }
        XCTAssertEqual(finishedArchives.with { $0 }, resources.count)
        XCTAssertTrue(resources.allSatisfy { readiness.state($0.id) == .ready })
        XCTAssertEqual(reads.with { $0 }, 160)
        readiness.dispose()
    }
}
