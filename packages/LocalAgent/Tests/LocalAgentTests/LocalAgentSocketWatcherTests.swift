import XCTest
import Foundation
@testable import LocalAgent

private final class Flag {
    private let lock = NSLock()
    private var events = 0

    func hit() {
        lock.lock()
        events += 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}

private func bindSocket(at path: String) -> Int32 {
    unlink(path)
    let server = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: path.utf8)
        raw[path.utf8.count] = 0
    }
    let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    XCTAssertEqual(bound, 0)
    XCTAssertEqual(Darwin.listen(server, 4), 0)
    return server
}

private func eventually(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() {
            return true
        }
        usleep(5000)
    }
    return condition()
}

final class LocalAgentSocketWatcherTests: LocalAgentTestCase {
    private var root: String!

    override func setUp() {
        super.setUp()
        root = (NSTemporaryDirectory() as NSString).appendingPathComponent("la-watch-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: root)
        super.tearDown()
    }

    func testReportsTheSocketAppearingAndDisappearing() {
        let path = (root as NSString).appendingPathComponent("agent.sock")
        let present = Flag()
        let absent = Flag()
        let watcher = LocalAgentSocketWatcher(path: path, changed: {
            if LocalAgentSocketWatcher.isSocket(path) {
                present.hit()
            } else {
                absent.hit()
            }
        })
        watcher.start()
        XCTAssertTrue(eventually { absent.count == 1 })
        XCTAssertEqual(watcher.watchedDirectory, root)
        let server = bindSocket(at: path)
        XCTAssertTrue(eventually { present.count >= 1 })
        close(server)
        unlink(path)
        XCTAssertTrue(eventually { absent.count >= 2 })
        let again = bindSocket(at: path)
        defer {
            close(again)
            unlink(path)
        }
        XCTAssertTrue(eventually { present.count >= 2 })
        watcher.cancel()
    }

    func testWatchesTheNearestExistingDirectoryUntilTheSocketDirectoryAppears() throws {
        let directory = (root as NSString).appendingPathComponent("AH/n")
        let path = (directory as NSString).appendingPathComponent("agent.sock")
        let present = Flag()
        let watcher = LocalAgentSocketWatcher(path: path, changed: {
            if LocalAgentSocketWatcher.isSocket(path) {
                present.hit()
            }
        })
        watcher.start()
        XCTAssertTrue(eventually { watcher.watchedDirectory == self.root })
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        XCTAssertTrue(eventually { watcher.watchedDirectory == directory })
        let server = bindSocket(at: path)
        defer {
            close(server)
            unlink(path)
        }
        XCTAssertTrue(eventually { present.count >= 1 })
        watcher.cancel()
    }

    func testFollowsASocketDirectoryThatIsRemovedAndCreatedAgain() throws {
        let directory = (root as NSString).appendingPathComponent("AgentHarness")
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let path = (directory as NSString).appendingPathComponent("agent.sock")
        let present = Flag()
        let watcher = LocalAgentSocketWatcher(path: path, changed: {
            if LocalAgentSocketWatcher.isSocket(path) {
                present.hit()
            }
        })
        watcher.start()
        XCTAssertTrue(eventually { watcher.watchedDirectory == directory })
        try FileManager.default.removeItem(atPath: directory)
        XCTAssertTrue(eventually { watcher.watchedDirectory == self.root })
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        XCTAssertTrue(eventually { watcher.watchedDirectory == directory })
        let server = bindSocket(at: path)
        defer {
            close(server)
            unlink(path)
        }
        XCTAssertTrue(eventually { present.count >= 1 })
        watcher.cancel()
    }

    func testIsQuietWhileNothingChangesAndAfterCancel() {
        let path = (root as NSString).appendingPathComponent("agent.sock")
        let events = Flag()
        let watcher = LocalAgentSocketWatcher(path: path, changed: {
            events.hit()
        })
        watcher.start()
        XCTAssertTrue(eventually { events.count == 1 })
        usleep(300_000)
        XCTAssertEqual(events.count, 1)
        watcher.cancel()
        XCTAssertTrue(eventually { watcher.watchedDirectory == nil })
        let server = bindSocket(at: path)
        defer {
            close(server)
            unlink(path)
        }
        usleep(200_000)
        XCTAssertEqual(events.count, 1)
    }

    func testAWatcherThatIsDroppedStopsWatching() {
        let path = (root as NSString).appendingPathComponent("agent.sock")
        let events = Flag()
        weak var weakWatcher: LocalAgentSocketWatcher?
        autoreleasepool {
            let watcher = LocalAgentSocketWatcher(path: path, changed: {
                events.hit()
            })
            weakWatcher = watcher
            watcher.start()
            XCTAssertTrue(eventually { events.count == 1 })
        }
        XCTAssertTrue(eventually { weakWatcher == nil })
        let server = bindSocket(at: path)
        defer {
            close(server)
            unlink(path)
        }
        usleep(200_000)
        XCTAssertEqual(events.count, 1)
    }
}
