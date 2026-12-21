import Foundation
import Postbox
import SwiftSignalKit
import TelegramMediaResources
import XCTest
@testable import PreviewSenderUI

final class PreviewSenderArchiveReadinessTests: XCTestCase {
    override func tearDown() {
        PreviewSenderChatHooks.install(PreviewSenderChatHooks())
        super.tearDown()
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
