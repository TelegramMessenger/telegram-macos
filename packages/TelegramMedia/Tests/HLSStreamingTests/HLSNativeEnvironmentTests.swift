import Foundation
import HLSPlayback
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import HLSStreaming

final class HLSNativeEnvironmentTests: MediaBoxTestCase {
    private final class Parts: HLSNativePartMaker {
        var requests: [HLSAppendRequest] = [], removed: [HLSSegmentKey] = []
        var outcome = HLSAppendOutcome.appended(start: 0, end: 5)

        func makePart(level: Int, request: HLSAppendRequest, completion: @escaping (HLSAppendOutcome) -> Void) {
            requests.append(request)
            completion(outcome)
        }

        func remove(keys: [HLSSegmentKey]) { removed += keys }
    }

    private let parts = Parts()
    private let file = FileMediaReference.standalone(media: makeTestFile(id: 10, size: 4000))
    private var progress: [Int64] = [], outcomes: [HLSLoadOutcome] = []

    private func makeEnvironment() -> HLSNativeEnvironment {
        let environment = HLSNativeEnvironment(engine: engine, userLocation: .other, files: [HLSNativeQualityFile(level: 0, file: file, playlistFile: file, size: 4000)], partStore: parts)
        var known = 0
        environment.onDiskStateKnown = { known += 1 }
        XCTAssertEqual(environment.missingBytes(level: 0, range: 0 ..< 1000), 1000)
        wait("the state of the disk is known") { environment.isDiskStateKnown }
        XCTAssertEqual(known, 1)
        return environment
    }

    private func load(_ environment: HLSNativeEnvironment, level: Int = 0, _ range: Range<Int64>) -> HLSCancellable {
        environment.load(level: level, range: range, priority: .playback, progress: { self.progress.append($0) }, completion: { self.outcomes.append($0) })
    }

    func testALoadReportsItsBytesAndCompletesOnce() {
        let environment = makeEnvironment()
        _ = load(environment, 1000 ..< 3000)
        wait("the server is asked") { server.active == 1 }
        server.send(Data(count: 500), at: 1000)
        wait("progress is reported") { progress == [500] }
        XCTAssertEqual(environment.missingBytes(level: 0, range: 0 ..< 2000), 1500)
        server.send(Data(count: 1500), at: 1500)
        wait("the load completes") { !outcomes.isEmpty }
        settle()
        XCTAssertEqual(outcomes, [.completed(networkBytes: 2000, isSampleable: true)])
        XCTAssertEqual(environment.missingBytes(level: 0, range: 1000 ..< 3000), 0)
        wait("the request ends") { server.active == 0 }
    }

    func testBytesOnDiskNeedNoRequestAndDoNotCompleteInline() {
        engine.resources.storeResourceData(id: EngineMediaResource.Id(file.media.resource.id), data: Data(count: 4000), synchronous: true)
        let environment = makeEnvironment()
        _ = load(environment, 0 ..< 4000)
        XCTAssertEqual(outcomes, [])
        wait("the load completes") { !outcomes.isEmpty }
        XCTAssertEqual(outcomes, [.completed(networkBytes: 0, isSampleable: false)])
        XCTAssertEqual(progress, [])
        XCTAssertEqual(server.requests, [])
    }

    func testACancelledLoadStaysSilentAndDropsItsRequest() {
        let environment = makeEnvironment()
        let cancellable = load(environment, 0 ..< 2000)
        wait("the server is asked") { server.active == 1 }
        cancellable.cancel()
        cancellable.cancel()
        wait("the request is dropped") { server.active == 0 }
        server.send(Data(count: 2000))
        settle()
        XCTAssertEqual(outcomes, [])
        XCTAssertEqual(progress, [])
    }

    func testAFailedFetchFailsTheLoad() {
        let environment = makeEnvironment()
        _ = load(environment, 0 ..< 2000)
        wait("the server is asked") { server.active == 1 }
        server.fail()
        wait("the load fails") { !outcomes.isEmpty }
        XCTAssertEqual(outcomes, [.failed])
    }

    func testALoadThatJoinsAnotherFetchDoesNotMeasureTheLink() {
        let preload = engine.resources.fetch(reference: file.resourceReference(file.media.resource), userLocation: .other, userContentType: .video, range: (0 ..< 2000, .default)).start()
        defer { preload.dispose() }
        wait("the preload runs") { server.active == 1 }
        let environment = makeEnvironment()
        var isFetching = false
        let status = (engine.resources.status(resource: EngineMediaResource(file.media.resource)) |> deliverOnMainQueue).start(next: { if case .Fetching(true, _) = $0 { isFetching = true } })
        defer { status.dispose() }
        wait("the fetch is known") { isFetching }
        _ = load(environment, 0 ..< 2000)
        server.send(Data(count: 2000))
        wait("the load completes") { !outcomes.isEmpty }
        XCTAssertEqual(outcomes, [.completed(networkBytes: 2000, isSampleable: false)])
    }

    func testUnknownLevelsFail() {
        let environment = makeEnvironment()
        for level in [-1, 1] {
            XCTAssertEqual(environment.missingBytes(level: level, range: 0 ..< 10), 10)
            XCTAssertEqual(environment.missingBytes(level: level, range: 5 ..< 5), 0)
            _ = load(environment, level: level, 0 ..< 10)
        }
        wait("both loads fail") { outcomes.count == 2 }
        XCTAssertEqual(outcomes, [.failed, .failed])
        XCTAssertEqual(server.requests, [])
    }

    func testPartsAndTimersPassThrough() {
        let environment = makeEnvironment(), key = HLSSegmentKey(level: 0, index: 3)
        let request = HLSAppendRequest(key: key, initRange: 0 ..< 10, dataRange: 10 ..< 20, nominalStart: 0, nominalEnd: 5)
        var appended: [HLSAppendOutcome] = []
        environment.append(level: 0, request: request) { appended.append($0) }
        parts.outcome = .failed
        environment.append(level: 0, request: request) { appended.append($0) }
        environment.remove(keys: [key])
        XCTAssertEqual(appended, [.appended(start: 0, end: 5), .failed])
        XCTAssertEqual(parts.requests, [request, request])
        XCTAssertEqual(parts.removed, [key])

        var fired: [String] = []
        let cancelled = environment.schedule(after: 0.01) { fired.append("cancelled") }
        _ = environment.schedule(after: 0.02) { fired.append("kept") }
        cancelled.cancel()
        wait("the timer fires") { !fired.isEmpty }
        XCTAssertEqual(fired, ["kept"])
    }
}
