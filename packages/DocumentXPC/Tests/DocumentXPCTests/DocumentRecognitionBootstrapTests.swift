import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC

private final class RecognitionBootstrapService: FakeDocumentService {
    let lock = NSLock()
    var ready: ((Bool) -> Void)?
    var connected: (() -> Void)?
    var recognized: (() -> Void)?

    override func ping(reply: @escaping (Bool) -> Void) {
        lock.lock(); ready = reply; lock.unlock()
        connected?()
    }
    func allowRequests() {
        lock.lock(); let reply = ready; ready = nil; lock.unlock()
        reply?(true)
    }
    override func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        recognized?(); reply(DocumentWire.encode([DocumentRecognition]()))
    }
}

final class DocumentRecognitionBootstrapTests: XCTestCase {
    private func client(_ service: RecognitionBootstrapService, file: URL? = nil, seedPoison: Bool = true, hashed: @escaping (Int) -> Void) throws -> DocumentClient {
        #if DEBUG
        let file = try file ?? makeTempPoisonFile(prefix: "recognition-bootstrap")
        if seedPoison { var policy = DocumentFailurePolicy(file: file); policy.record(Data(repeating: 1, count: 32)) }
        let client = try makeTestClient(service: service, poisonFile: file)
        client.testDidHashBytes = hashed
        client.testRecognizeWithoutSurface = { _, reply in service.recognized?(); reply(DocumentWire.encode([DocumentRecognition]())) }
        return client
        #else
        throw XCTSkip("Bootstrap instrumentation requires debug build")
        #endif
    }

    private func waitAdmitted(_ client: DocumentClient, count: Int) {
        client.importSanitizedText(data: Data("queue barrier".utf8), format: .rtf) { _ in XCTFail("cancelled barrier callback") }.cancel()
        awaitCallback("admitted", timeout: 3) { done in
            DispatchQueue.global().async {
                let deadline = Date().addingTimeInterval(2)
                while client.admittedRequestCount != count && Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }
                XCTAssertEqual(client.admittedRequestCount, count)
                done()
            }
        }
    }

    func testBootstrapOverlapsFirstImageStagesOnceCancelsAndHandlesStartupTimeout() throws {
        let lock = NSLock()
        let s1 = RecognitionBootstrapService()
        let ping1 = expectation(description: "ping"), prep1 = expectation(description: "prep")
        s1.connected = { ping1.fulfill() }
        var chunks = 0
        let c1 = try client(s1) { _ in XCTAssertFalse(Thread.isMainThread); lock.lock(); chunks += 1; lock.unlock(); prep1.fulfill() }
        let done1 = expectation(description: "done")
        c1.recognize(image: try makeTestImage(), mode: .textAndQR) { XCTAssertFalse(Thread.isMainThread); XCTAssertNotNil($0); done1.fulfill() }
        wait(for: [ping1, prep1], timeout: 0.3)
        s1.allowRequests()
        wait(for: [done1], timeout: 2)
        lock.lock(); XCTAssertEqual(chunks, 1); lock.unlock()
        XCTAssertEqual(c1.admittedRequestCount, 0)

        let s2 = RecognitionBootstrapService()
        let ping2 = expectation(description: "ping2"), prep2 = expectation(description: "prep2")
        s2.connected = { ping2.fulfill() }
        let c2 = try client(s2) { _ in prep2.fulfill() }
        let disp2 = expectation(description: "disp2"); disp2.isInverted = true
        let cb2 = expectation(description: "cb2"); cb2.isInverted = true
        s2.recognized = { disp2.fulfill() }
        let req2 = c2.recognize(image: try makeTestImage(), mode: .textAndQR) { _ in cb2.fulfill() }
        wait(for: [ping2, prep2], timeout: 0.3)
        req2.cancel(); s2.allowRequests()
        wait(for: [disp2, cb2], timeout: 0.05)
        XCTAssertEqual(c2.admittedRequestCount, 0)

        let s3 = RecognitionBootstrapService()
        let prep3 = expectation(description: "prep3"), done3 = expectation(description: "done3")
        let disp3 = expectation(description: "disp3"); disp3.isInverted = true
        s3.recognized = { disp3.fulfill() }
        let c3 = try client(s3) { _ in prep3.fulfill() }
        c3.startupTimeout = 0.05; c3.backoff = 0.001
        weak var retainedImage: CGImage?
        try autoreleasepool {
            let input = try makeTestImage()
            retainedImage = input
            c3.recognize(image: input, mode: .textAndQR) { XCTAssertNil($0); done3.fulfill() }
        }
        wait(for: [prep3, done3], timeout: 2)
        XCTAssertEqual(c3.admittedRequestCount, 0)
        XCTAssertNil(retainedImage)
        s3.allowRequests()
        wait(for: [disp3], timeout: 0.05)
    }

    func testPreparedImageSeesNewPoisonAndStagesOnlyFirstQueuedImage() throws {
        let lock = NSLock()
        let file = try makeTempPoisonFile(prefix: "recognition-shared-poison")
        let s1 = RecognitionBootstrapService()
        let ping1 = expectation(description: "ping")
        s1.connected = { ping1.fulfill() }
        var hashes1 = 0
        let c1 = try client(s1, file: file, seedPoison: false) { _ in lock.lock(); hashes1 += 1; lock.unlock() }
        let input = try makeTestImage()
        let done1 = expectation(description: "rejected"), disp1 = expectation(description: "disp1")
        disp1.isInverted = true
        s1.recognized = { disp1.fulfill() }
        c1.recognize(image: input, mode: .textAndQR) { XCTAssertNil($0); done1.fulfill() }
        wait(for: [ping1], timeout: 2)
        waitAdmitted(c1, count: 1)
        lock.lock(); XCTAssertEqual(hashes1, 0); lock.unlock()
        var otherPolicy = DocumentFailurePolicy(file: file)
        otherPolicy.record(try XCTUnwrap(DocumentClient.pixelDigest(image: input, prefix: "vision:8:8")))
        s1.allowRequests()
        wait(for: [done1, disp1], timeout: 0.1)
        XCTAssertEqual(c1.admittedRequestCount, 0)

        let s2 = RecognitionBootstrapService()
        let firstPrepared = expectation(description: "first prepared")
        var hashes2 = 0, calls2 = 0
        let c2 = try client(s2) { _ in lock.lock(); hashes2 += 1; let first = hashes2 == 1; lock.unlock(); if first { firstPrepared.fulfill() } }
        s2.recognized = { lock.lock(); calls2 += 1; lock.unlock() }
        let completed = expectation(description: "both recognized")
        completed.expectedFulfillmentCount = 2
        c2.recognize(image: try makeTestImage(), mode: .textAndQR) { XCTAssertNotNil($0); completed.fulfill() }
        c2.recognize(image: try makeTestImage(), mode: .textAndQR) { XCTAssertNotNil($0); completed.fulfill() }
        wait(for: [firstPrepared], timeout: 2)
        waitAdmitted(c2, count: 2)
        lock.lock(); XCTAssertEqual([hashes2, calls2], [1, 0]); lock.unlock()
        s2.allowRequests()
        wait(for: [completed], timeout: 2)
        lock.lock(); XCTAssertEqual([hashes2, calls2], [2, 2]); lock.unlock()
        XCTAssertEqual(c2.admittedRequestCount, 0)
    }
}
