#if os(Linux)
import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

final class LinkHandoverFilesTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("handover-files-\(UUID().uuidString)").path
    private var links: [[String]] = [], files: [[String]] = []

    override func setUpWithError() throws { try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: false) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(atPath: root) }

    private func listen(takesFiles: Bool = true) throws -> LinkHandover {
        try XCTUnwrap(LinkHandover(folder: root, received: { [unowned self] in links.append($0) }, receivedFiles: takesFiles ? { [unowned self] in files.append($0) } : nil))
    }

    private func sendFiles(_ paths: [String], within seconds: TimeInterval = 10) -> PlatformShareDelivery {
        var result: PlatformShareDelivery?
        let ends = expectation(description: "files handed over")
        DispatchQueue.global().async { [root] in
            result = LinkHandover.sendFiles(paths, to: root, within: seconds)
            ends.fulfill()
        }
        wait(for: [ends], timeout: 20)
        return result ?? .noAnswer
    }

    private func raw(_ bytes: [UInt8]) throws -> LinuxDescriptor {
        let client = try XCTUnwrap(HandoverSocket(folder: root))
        XCTAssertTrue(client.connects())
        XCTAssertTrue(HandoverSocket.write(bytes, to: client.socket))
        return client.socket
    }

    func testFilesArriveAsFilesAndLinksAsLinks() throws {
        let copy = try listen(), names = ["/home/me/a.png", "/home/me/two\nlines", "/home/me/tg://not-a-link"]
        XCTAssertEqual(sendFiles(names), .delivered)
        let link = expectation(description: "link")
        DispatchQueue.global().async { [root] in
            if LinkHandover.send(["tg://resolve?domain=a"], to: root, within: 10) { link.fulfill() }
        }
        wait(for: [link], timeout: 10)
        XCTAssertEqual(files, [names])
        XCTAssertEqual(links, [["tg://resolve?domain=a"]])
        withExtendedLifetime(copy) {}
    }

    func testAListThatIsTooLongOrNotAbsoluteIsRefusedBeforeAnythingIsSent() throws {
        let copy = try listen(), name = "/folder/" + String(repeating: "n", count: 500)
        guard case .refused(.tooLong) = sendFiles(Array(repeating: name, count: 200)) else { return XCTFail("a list of 100 KB must be refused") }
        XCTAssertEqual(sendFiles(["/ok", "tg://resolve?domain=a"]), .refused(.notAPath("tg://resolve?domain=a")))
        XCTAssertEqual(sendFiles([]), .refused(.noFiles))
        XCTAssertEqual(sendFiles((0 ... PlatformShareMessage.fileLimit).map { "/a/\($0)" }), .refused(.tooMany(count: PlatformShareMessage.fileLimit + 1, limit: PlatformShareMessage.fileLimit)))
        XCTAssertEqual(sendFiles(["relative.txt"]), .refused(.notAPath("relative.txt")))
        XCTAssertEqual(files, [])
        XCTAssertEqual(links, [])
        XCTAssertEqual(sendFiles(Array(repeating: name, count: 100)), .delivered)
        XCTAssertEqual(files.map(\.count), [100])
        withExtendedLifetime(copy) {}
    }

    func testAMessageOfFilesThatIsNotRightIsNotTakenAndNotAnswered() throws {
        let copy = try listen(), head = Array(PlatformShareMessage.head.utf8)
        for bytes in [head + [0] + Array("tg://resolve?domain=a".utf8), head + [0] + Array("relative".utf8), head + [0, 0x2F, 0], head + [0, 0x2F, 0xFF]] {
            let client = try raw(bytes)
            XCTAssertThrowsError(try client.read(upTo: 1, for: 3))
        }
        XCTAssertEqual(files, [])
        XCTAssertEqual(links, [])
        XCTAssertEqual(sendFiles(["/ok"]), .delivered)
        withExtendedLifetime(copy) {}
    }

    func testAListOfLinksThatLooksLikeFilesIsStillLinks() throws {
        let copy = try listen()
        let client = try raw([0] + Array((PlatformShareMessage.head + "\0/etc/passwd").utf8))
        let answered = expectation(description: "the answer"), answer = Locked<[UInt8]?>(nil)
        DispatchQueue.global().async {
            answer.value = try? client.read(upTo: 1, for: 10)
            answered.fulfill()
        }
        wait(for: [answered], timeout: 15)
        XCTAssertEqual(answer.value, [1])
        XCTAssertEqual(files, [])
        XCTAssertEqual(links, [[PlatformShareMessage.head, "/etc/passwd"]])
        withExtendedLifetime(copy) {}
    }

    func testACopyThatTakesNoFilesDoesNotAnswerThem() throws {
        let copy = try listen(takesFiles: false)
        XCTAssertEqual(sendFiles(["/ok"], within: 1), .noAnswer)
        XCTAssertEqual(files, [])
        XCTAssertEqual(links, [])
        withExtendedLifetime(copy) {}
    }

    func testNobodyListeningIsNoAnswer() {
        XCTAssertEqual(sendFiles(["/ok"], within: 0.2), .noAnswer)
    }
}
#endif
