#if os(Linux)
import Foundation
@testable import PlatformLinux
import XCTest

final class LinkHandoverTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("handover-\(UUID().uuidString)").path
    private var arrived: [[String]] = []

    override func setUpWithError() throws { try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: false) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(atPath: root) }

    private func listen() throws -> LinkHandover {
        try XCTUnwrap(LinkHandover(folder: root) { [unowned self] in arrived.append($0) })
    }

    private func send(_ links: [String], to folder: String? = nil, within seconds: TimeInterval = 10) -> XCTestExpectation {
        let isTaken = expectation(description: "\(links) taken"), folder = folder ?? root
        DispatchQueue.global().async {
            if LinkHandover.send(links, to: folder, within: seconds) { isTaken.fulfill() }
        }
        return isTaken
    }

    private func connected() throws -> LinuxDescriptor {
        let client = try XCTUnwrap(HandoverSocket(folder: root))
        XCTAssertTrue(client.connects())
        return client.socket
    }

    func testLinksArriveAndTheConnectionEnds() throws {
        let copy = try listen()
        let isTakenLate = send(["tg://resolve?domain=a", "", "https://t.me/ü"], within: 2)
        Thread.sleep(forTimeInterval: 5)
        wait(for: [isTakenLate], timeout: 10)
        wait(for: [send([])], timeout: 10)
        XCTAssertEqual(arrived, [["tg://resolve?domain=a", "https://t.me/ü"], []])
        let client = try connected(), isAnswered = expectation(description: "answer, then the end")
        XCTAssertTrue(HandoverSocket.write([0], to: client))
        DispatchQueue.global().async {
            guard (try? client.read(upTo: 1, for: 10)) == [1] else { return }
            do { _ = try client.read(upTo: 1, for: 1) } catch { isAnswered.fulfill() }
        }
        wait(for: [isAnswered], timeout: 15)
        withExtendedLifetime(copy) {}
    }

    func testTheTokenOfASecondStartArrivesApartFromTheLinks() throws {
        var tokens: [String] = []
        let copy = try XCTUnwrap(LinkHandover(folder: root, received: { [unowned self] in arrived.append($0) }, receivedToken: { tokens.append($0) }))
        for token in ["host;1_TIME7", "", "a\nb", String(repeating: "a", count: 1025), nil] {
            let isTaken = expectation(description: "taken")
            DispatchQueue.global().async { [root] in
                if LinkHandover.send(["tg://a"], to: root, token: token, within: 10) { isTaken.fulfill() }
            }
            wait(for: [isTaken], timeout: 15)
        }
        XCTAssertEqual(tokens, ["host;1_TIME7"])
        XCTAssertEqual(arrived, Array(repeating: ["tg://a"], count: 5))
        withExtendedLifetime(copy) {}
    }

    func testTheStartupTokenComesFromEitherVariable() {
        XCTAssertEqual(LinkHandover.startupToken(["XDG_ACTIVATION_TOKEN": "w", "DESKTOP_STARTUP_ID": "x"]), "w")
        XCTAssertEqual(LinkHandover.startupToken(["XDG_ACTIVATION_TOKEN": "", "DESKTOP_STARTUP_ID": "x"]), "x")
        XCTAssertNil(LinkHandover.startupToken([:]))
    }

    func testManySendersAtOnce() throws {
        let copy = try listen(), links = (0 ..< 40).map { ["tg://\($0)"] }
        wait(for: links.map { send($0) }, timeout: 20)
        XCTAssertEqual(Set(arrived), Set(links))
        XCTAssertEqual(arrived.count, 40)
        withExtendedLifetime(copy) {}
    }

    func testEachFolderHasItsOwnCopy() throws {
        let long = root + "/" + String(repeating: "d", count: 200)
        try FileManager.default.createDirectory(atPath: long, withIntermediateDirectories: false)
        var others: [[String]] = []
        let copy = try listen(), other = try XCTUnwrap(LinkHandover(folder: long) { others.append($0) })
        wait(for: [send(["other"], to: long), send(["own"])], timeout: 10)
        XCTAssertEqual(arrived, [["own"]])
        XCTAssertEqual(others, [["other"]])
        withExtendedLifetime((copy, other)) {}
    }

    func testASocketLeftBehindIsNoAnswerAndIsReplaced() throws {
        XCTAssertFalse(LinkHandover.send(["early"], to: root, within: 0.1))
        XCTAssertEqual(HandoverSocket(folder: root)?.listens(), true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/" + HandoverSocket.name))
        XCTAssertFalse(LinkHandover.send(["lost"], to: root, within: 0.1))
        let copy = try listen()
        wait(for: [send(["found"])], timeout: 10)
        XCTAssertEqual(arrived, [["found"]])
        withExtendedLifetime(copy) {}
    }

    func testASecondStartTriesAgainUntilTheFirstListens() throws {
        let place = try XCTUnwrap(HandoverSocket(folder: root))
        XCTAssertTrue(place.listens())
        let isTaken = send(["patient"])
        var client: LinuxDescriptor?
        while client == nil { client = place.nextClient() }
        let copy = try listen()
        client = nil
        wait(for: [isTaken], timeout: 10)
        XCTAssertEqual(arrived, [["patient"]])
        withExtendedLifetime(copy) {}
    }

    func testAMessageThatIsTooLongIsRefused() throws {
        let copy = try listen(), fits = String(repeating: "a", count: HandoverSocket.limit - 1), client = try connected()
        XCTAssertTrue(HandoverSocket.write([UInt8](("\0" + fits + "a").utf8), to: client))
        XCTAssertThrowsError(try client.read(upTo: 1, for: 1))
        wait(for: [send([fits])], timeout: 10)
        XCTAssertEqual(arrived, [[fits]])
        withExtendedLifetime(copy) {}
    }

    func testSilentClientsDelayNothingAndAreClosed() throws {
        let copy = try listen(), silent = try (0 ..< 8).map { _ in try connected() }
        wait(for: [send(["quick"], within: 1)], timeout: 5)
        XCTAssertEqual(arrived, [["quick"]])
        XCTAssertThrowsError(try silent[0].read(upTo: 1, for: 5))
        XCTAssertThrowsError(try silent[7].read(upTo: 1, for: 1))
        withExtendedLifetime(copy) {}
    }

    func testAFrozenCopyWithAFullQueueIsNoAnswer() throws {
        let frozen = try XCTUnwrap(HandoverSocket(folder: root))
        XCTAssertTrue(frozen.listens())
        XCTAssertFalse(LinkHandover.send(["frozen"], to: root, within: 0.1))
        let waiting = Array(sequence(state: ()) { [root] _ in HandoverSocket(folder: root).flatMap { $0.connects() ? $0 : nil } })
        XCTAssertFalse(waiting.isEmpty)
        XCTAssertFalse(LinkHandover.send(["frozen"], to: root, within: 0.1))
        withExtendedLifetime(frozen) {}
    }

    func testLinksCountAsTakenOnlyWhenTheAppHasThem() throws {
        let copy = try listen()
        XCTAssertFalse(LinkHandover.send(["given up"], to: root, within: 0.3))
        let client = try connected()
        XCTAssertTrue(HandoverSocket.write([UInt8]("\0patient".utf8), to: client))
        XCTAssertThrowsError(try connected().read(upTo: 1, for: 5))
        XCTAssertNil(try client.read(upTo: 1, for: 0))
        XCTAssertEqual(arrived, [])
        wait(for: [send(["last"])], timeout: 10)
        XCTAssertEqual(arrived, [["patient"], ["last"]])
        XCTAssertEqual(try client.read(upTo: 1, for: 1), [1])
        withExtendedLifetime(copy) {}
    }

    func testNothingIsInheritedByOtherPrograms() throws {
        let place = try XCTUnwrap(HandoverSocket(folder: root))
        XCTAssertTrue(place.listens())
        let client = try connected(), accepted = try XCTUnwrap(place.nextClient())
        for descriptor in [place.socket, place.folder, client, accepted] {
            XCTAssertEqual(fcntl(descriptor.number, F_GETFD) & FD_CLOEXEC, FD_CLOEXEC)
        }
    }

    func testAReleasedHandoverStopsListening() throws {
        var copy: LinkHandover? = try listen()
        XCTAssertNotNil(copy)
        _ = try connected()
        copy = nil
        let end = ProcessInfo.processInfo.systemUptime + 10
        while HandoverSocket(folder: root)?.connects() == true, ProcessInfo.processInfo.systemUptime < end { usleep(5000) }
        XCTAssertEqual(HandoverSocket(folder: root)?.connects(), false)
        XCTAssertNil(LinkHandover(folder: root + "/missing") { _ in })
    }
}
#endif
