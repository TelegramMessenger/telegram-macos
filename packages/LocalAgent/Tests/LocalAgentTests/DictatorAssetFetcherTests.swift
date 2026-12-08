import Foundation
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import LocalAgent

final class DictatorAssetFetcherTests: LocalAgentTestCase {
    static let quietLog: Void = {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let logger = Logger(rootPath: root, basePath: root + "/logs")
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
    }()

    override func setUp() {
        super.setUp()
        _ = DictatorAssetFetcherTests.quietLog
    }

    private final class FakeChannel {
        struct Call: Equatable {
            let name: String
            let fingerprint: String?
            let build: Int?
        }

        var calls: [Call] = []
        private var subscribers: [String: Subscriber<DictatorAssetEvent, DictatorAssetError>] = [:]

        var fetch: DictatorAssetFetcher.Fetch {
            return { [weak self] name, fingerprint, build in
                Signal { subscriber in
                    self?.calls.append(Call(name: name, fingerprint: fingerprint, build: build))
                    self?.subscribers[name] = subscriber
                    return EmptyDisposable
                }
            }
        }

        func progress(_ name: String, _ bytes: Int64, of total: Int64) {
            subscribers[name]?.putNext(.progress(bytes, total))
        }

        func ready(_ name: String, _ fingerprint: String) {
            subscribers[name]?.putNext(.ready(URL(fileURLWithPath: "/tmp/\(name)/\(fingerprint)"), fingerprint))
            subscribers[name]?.putCompletion()
        }

        func fail(_ name: String, _ error: DictatorAssetError) {
            subscribers[name]?.putError(error)
        }
    }

    private func spin(_ what: String, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(condition(), what)
    }

    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    private func fetcher(metered: Bool = false) -> DictatorAssetFetcher {
        let fetcher = DictatorAssetFetcher()
        fetcher.available = { true }
        fetcher.metered = { metered }
        fetcher.publicKey = Data(repeating: 1, count: 32)
        return fetcher
    }

    func testTheSilentDownloadTakesOneAssetAtATimeBaseFirst() {
        let channel = FakeChannel()
        let fetcher = fetcher()
        fetcher.prefetch(build: 5, fetch: channel.fetch)
        spin("the base starts first") { channel.calls.count == 1 }
        XCTAssertEqual(channel.calls.first, FakeChannel.Call(name: "golden-base", fingerprint: nil, build: 5))
        fetcher.prefetch(build: 5, fetch: channel.fetch)
        settle()
        XCTAssertEqual(channel.calls.count, 1, "asking again doesn't start a second download")
        channel.ready("golden-base", "0123456789abcdef")
        spin("then the memory pack") { channel.calls.count == 2 }
        XCTAssertEqual(channel.calls.last?.name, "memory-pack")
        channel.fail("memory-pack", .noPost)
        spin("a missing post moves on to the toolbox") { channel.calls.count == 3 }
        XCTAssertEqual(channel.calls.last?.name, "toolbox-pack")
        channel.ready("toolbox-pack", "1111111111111111")
        spin("and opencode last") { channel.calls.count == 4 }
        XCTAssertEqual(channel.calls.map(\.name), DictatorAssetFetcher.setupAssets)
        channel.ready("opencode-pack", "2222222222222222")
        settle()
        XCTAssertEqual(channel.calls.count, 4)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: DictatorAssetFetcher.pendingKey), 0, "nothing is left to resume at the next launch")
    }

    func testDictatorJoinsTheRunningDownloadAndHearsItsProgress() {
        let channel = FakeChannel()
        let fetcher = fetcher()
        var reports: [[String: Any]] = []
        fetcher.prefetch(build: 5, fetch: channel.fetch)
        spin("the base starts") { channel.calls.count == 1 }
        channel.progress("golden-base", 3_000_000, of: 10_000_000)
        settle()
        XCTAssertTrue(fetcher.serve(["name": "golden-base", "fingerprint": "0123456789abcdef", "build": 5], fetch: channel.fetch) { reports.append($0) })
        spin("Dictator hears where the download is") { !reports.isEmpty }
        XCTAssertEqual(reports.first?["state"] as? String, "downloading")
        XCTAssertEqual(reports.first?["bytes"] as? Int64, 3_000_000)
        XCTAssertEqual(reports.first?["fingerprint"] as? String, "0123456789abcdef")
        channel.progress("golden-base", 6_000_000, of: 10_000_000)
        spin("and its progress") { reports.contains { $0["bytes"] as? Int64 == 6_000_000 } }
        channel.ready("golden-base", "0123456789abcdef")
        spin("and that it is ready") { reports.last?["state"] as? String == "ready" }
        XCTAssertEqual(channel.calls.filter { $0.name == "golden-base" }.count, 1, "one download serves both")
    }

    func testAnAssetDictatorAsksForStartsAtOnceAndAMismatchIsFetchedAgain() {
        let channel = FakeChannel()
        let fetcher = fetcher()
        var reports: [[String: Any]] = []
        fetcher.prefetch(build: 5, fetch: channel.fetch)
        spin("the base starts") { channel.calls.count == 1 }
        XCTAssertTrue(fetcher.serve(["name": "memory-pack", "fingerprint": "3333333333333333", "build": 5], fetch: channel.fetch) { reports.append($0) })
        spin("a waiting asset starts when Dictator asks for it") { channel.calls.count == 2 }
        XCTAssertEqual(channel.calls.last, FakeChannel.Call(name: "memory-pack", fingerprint: "3333333333333333", build: 5))
        XCTAssertTrue(fetcher.serve(["name": "golden-base", "fingerprint": "0123456789abcdef", "build": 5], fetch: channel.fetch) { reports.append($0) })
        settle()
        channel.ready("golden-base", "fedcba9876543210")
        spin("the newest post isn't the one Dictator needs, so its own is fetched") { channel.calls.contains(FakeChannel.Call(name: "golden-base", fingerprint: "0123456789abcdef", build: 5)) }
        XCTAssertEqual(channel.calls.filter { $0.name == "toolbox-pack" }.count, 1, "the silent queue moves on meanwhile")
        XCTAssertFalse(reports.contains { $0["name"] as? String == "golden-base" && $0["state"] as? String == "ready" })
        channel.fail("memory-pack", .unsigned)
        spin("a refused manifest is reported") { reports.contains { $0["state"] as? String == "failed" } }
        XCTAssertEqual(reports.first { $0["state"] as? String == "failed" }?["error"] as? String, DictatorAssetError.unsigned.text)
    }

    func testAMeteredNetworkWaitsForDictatorAndAMacThatCantRunItDoesNothing() {
        let channel = FakeChannel()
        let metered = fetcher(metered: true)
        metered.prefetch(build: 5, fetch: channel.fetch)
        settle()
        XCTAssertEqual(channel.calls.count, 0, "nothing downloads silently on a metered or Low Data network")
        XCTAssertTrue(metered.serve(["name": "golden-base", "fingerprint": "0123456789abcdef"], fetch: channel.fetch) { _ in })
        spin("but Dictator's own request goes ahead") { channel.calls.count == 1 }
        let unsupported = fetcher()
        unsupported.available = { false }
        unsupported.prefetch(build: 5, fetch: channel.fetch)
        XCTAssertFalse(unsupported.serve(["name": "golden-base"], fetch: channel.fetch) { _ in })
        XCTAssertFalse(fetcher().serve(["name": "../golden"], fetch: channel.fetch) { _ in })
        settle()
        XCTAssertEqual(channel.calls.count, 1)
        #if arch(x86_64)
        XCTAssertFalse(DictatorInstaller.runsOnThisMac, "never on Intel")
        #else
        XCTAssertEqual(DictatorInstaller.runsOnThisMac, ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)))
        #endif
    }
}
