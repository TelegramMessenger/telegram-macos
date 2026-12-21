import AudioDecodeCore
import AudioDecodeServer
@testable import AudioDecodeXPC
import LoomAudioPayload
import LoomPayloadTransport
import XCTest

final class StubService: NSObject, NSXPCListenerDelegate, AudioDecodeServiceProtocol {
    let answer: (@escaping (Data?, String?) -> Void) -> Void
    init(answer: @escaping (@escaping (Data?, String?) -> Void) -> Void) { self.answer = answer }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = AudioDecodeServiceInterface.make()
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func ping(reply: @escaping () -> Void) { reply() }
    func readPayloadPage(_ request: String, index: Int32, reply: @escaping (Int32, Data?) -> Void) { reply(index, nil) }
    func discardPayload(_ request: String) {}
    func decodeAudio(_ data: Data, fileExtension: String, request: String, reply: @escaping (Data?, String?) -> Void) {
        answer { reply($0.map { LoomPayloadPages.inline($0, request: request, kind: AudioDecodeServiceInterface.payloadKind) ?? $0 }, $1) }
    }
}

final class AudioDecodeXPCTests: XCTestCase {
    var listeners: [NSXPCListener] = []
    var delegates: [NSXPCListenerDelegate] = []

    override func tearDown() {
        listeners.forEach { $0.invalidate() }
        listeners = []
        delegates = []
    }

    func client(_ delegate: NSXPCListenerDelegate) -> AudioDecodeClient {
        let listener = NSXPCListener.anonymous()
        listener.delegate = delegate
        listener.resume()
        listeners.append(listener)
        delegates.append(delegate)
        return AudioDecodeClient(endpoint: listener.endpoint)
    }

    func testRoundTripThroughTheServiceProducesValidatedPayloads() throws {
        let c = client(AudioDecodeService(requiresSandbox: false))
        for (data, ext) in [(Fixtures.wav, "wav"), (Fixtures.m4a, "m4a"), (Fixtures.alac, "caf")] {
            let p = try LoomAudioPayload.decode(try c.decodeSync(data, fileExtension: ext), limits: .plugin)
            XCTAssertGreaterThan(p.frames, 1000)
            let local = try AudioDecoder.decode(data, fileExtension: ext)
            XCTAssertEqual([p.sampleRate, p.channels, p.frames], [local.sampleRate, local.channels, local.frames])
        }
        let bad: [(Data, String, AudioDecodeClientError)] = [
            (Fixtures.caf, "wav", .rejected(.unsupported)), (Fixtures.wav, "mp3", .rejected(.unsupported)),
            (Data(count: LoomAudioLimits.plugin.maxFileBytes + 1), "wav", .rejected(.tooLarge)),
        ]
        for (data, ext, expected) in bad {
            XCTAssertThrowsError(try c.decodeSync(data, fileExtension: ext)) { XCTAssertEqual($0 as? AudioDecodeClientError, expected) }
        }
    }

    func testServiceRefusesToDecodeOutsideTheSandbox() {
        let c = client(AudioDecodeService())
        XCTAssertThrowsError(try c.decodeSync(Fixtures.wav, fileExtension: "wav")) { XCTAssertEqual($0 as? AudioDecodeClientError, .rejected(.notSandboxed)) }
    }

    func testClientRejectsInvalidRepliesFromACompromisedService() {
        let valid = LoomAudioPayload(sampleRate: 48000, channels: 1, frames: 10, samples: [Float](repeating: 0.1, count: 10)).encoded()
        var nan = valid
        nan.replaceSubrange(16..<20, with: Data(bytes: [Float.nan.bitPattern], count: 4))
        let long = LoomAudioPayload(sampleRate: 8000, channels: 1, frames: 8000 * 61, samples: [Float](repeating: 0, count: 8000 * 61)).encoded()
        for (data, error) in [(Data([1, 2, 3]), nil), (nan, nil), (long, nil), (valid, "malformed"), (nil, nil), (nil, String(repeating: "x", count: 1000))] as [(Data?, String?)] {
            XCTAssertThrowsError(try client(StubService { $0(data, error) }).decodeSync(Fixtures.wav, fileExtension: "wav")) { XCTAssertEqual($0 as? AudioDecodeClientError, .invalidReply) }
        }
        XCTAssertThrowsError(try client(StubService { $0(nil, "something-else") }).decodeSync(Fixtures.wav, fileExtension: "wav")) { XCTAssertEqual($0 as? AudioDecodeClientError, .rejected(.failed)) }
        XCTAssertEqual(try client(StubService { $0(valid, nil) }).decodeSync(Fixtures.wav, fileExtension: "wav"), valid)
    }

    func testClientTimesOutOnAStalledServiceAndRecovers() throws {
        var held: [(Data?, String?) -> Void] = []
        let lock = NSLock()
        let c = client(StubService { reply in lock.lock(); held.append(reply); lock.unlock() })
        let start = Date()
        XCTAssertThrowsError(try c.decodeSync(Fixtures.wav, fileExtension: "wav", timeout: 0.3)) { XCTAssertEqual($0 as? AudioDecodeClientError, .timeout) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        let unavailable = AudioDecodeClient(serviceName: nil)
        XCTAssertFalse(unavailable.isAvailable)
        XCTAssertThrowsError(try unavailable.decodeSync(Fixtures.wav, fileExtension: "wav")) { XCTAssertEqual($0 as? AudioDecodeClientError, .unavailable) }
        _ = held
    }

    func testClientDeinitFailsPendingWaitersInsteadOfHanging() {
        let received = expectation(description: "received"), failed = expectation(description: "failed")
        var held: ((Data?, String?) -> Void)?
        var outcome: Result<Data, AudioDecodeClientError>?
        var c: AudioDecodeClient? = client(StubService { held = $0; received.fulfill() })
        c?.decode(Fixtures.wav, fileExtension: "wav", timeout: 30) { outcome = $0; failed.fulfill() }
        wait(for: [received], timeout: 5)
        c = nil
        wait(for: [failed], timeout: 2)
        XCTAssertEqual(outcome, .failure(.connection))
        _ = held
    }

    func testServiceWatchdogAndQueueLimits() {
        let fired = expectation(description: "watchdog"), busy = expectation(description: "busy")
        fired.assertForOverFulfill = false
        busy.assertForOverFulfill = false
        let service = AudioDecodeService(timeout: 0, requiresSandbox: false, onTimeout: { fired.fulfill() })
        for _ in 0..<12 { service.decodeAudio(Fixtures.surround, fileExtension: "wav") { _, _ in } }
        for _ in 0..<8 {
            service.decodeAudio(Fixtures.surround, fileExtension: "wav") { _, error in
                if error == AudioDecodeFailure.busy.rawValue { busy.fulfill() }
            }
        }
        wait(for: [fired, busy], timeout: 10)
    }

    func testCompletedDecodeDoesNotRetainConnectionInTimeoutTimer() throws {
        let c = client(AudioDecodeService(requiresSandbox: false))
        c.idleTimeout = 0.05
        _ = try c.decodeSync(Fixtures.wav, fileExtension: "wav", timeout: 30)
        weak let weakConnection = c.connection
        XCTAssertNotNil(weakConnection)
        let deadline = Date().addingTimeInterval(1.0)
        while weakConnection != nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertNil(weakConnection)
    }
}
