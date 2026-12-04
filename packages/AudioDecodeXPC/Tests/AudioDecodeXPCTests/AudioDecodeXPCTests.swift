import AudioDecodeCore
import AudioDecodeServer
import AudioDecodeXPC
import LoomAudioPayload
import LoomPayloadTransport
import XCTest

final class StubService: NSObject, NSXPCListenerDelegate, AudioDecodeServiceProtocol {
    let answer: (@escaping (Data?, String?) -> Void) -> Void

    init(answer: @escaping (@escaping (Data?, String?) -> Void) -> Void) {
        self.answer = answer
    }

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
        answer { data, error in
            let header = data.map { LoomPayloadPages.inline($0, request: request, kind: AudioDecodeServiceInterface.payloadKind) ?? $0 }
            reply(header, error)
        }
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
            let reply = try c.decodeSync(data, fileExtension: ext)
            let p = try LoomAudioPayload.decode(reply, limits: .plugin)
            XCTAssertGreaterThan(p.frames, 1000)
            let local = try AudioDecoder.decode(data, fileExtension: ext)
            XCTAssertEqual([p.sampleRate, p.channels, p.frames], [local.sampleRate, local.channels, local.frames])
        }
        XCTAssertThrowsError(try c.decodeSync(Fixtures.caf, fileExtension: "wav")) { XCTAssertEqual($0 as? AudioDecodeClientError, .rejected(.unsupported)) }
        XCTAssertThrowsError(try c.decodeSync(Fixtures.wav, fileExtension: "mp3")) { XCTAssertEqual($0 as? AudioDecodeClientError, .rejected(.unsupported)) }
        XCTAssertThrowsError(try c.decodeSync(Data(count: LoomAudioLimits.plugin.maxFileBytes + 1), fileExtension: "wav")) {
            XCTAssertEqual($0 as? AudioDecodeClientError, .rejected(.tooLarge))
        }
    }

    func testServiceRefusesToDecodeOutsideTheSandbox() {
        let c = client(AudioDecodeService())
        XCTAssertThrowsError(try c.decodeSync(Fixtures.wav, fileExtension: "wav")) { XCTAssertEqual($0 as? AudioDecodeClientError, .rejected(.notSandboxed)) }
    }

    func testClientRejectsInvalidRepliesFromACompromisedService() {
        let valid = LoomAudioPayload(sampleRate: 48000, channels: 1, frames: 10, samples: [Float](repeating: 0.1, count: 10)).encoded()
        var nan = valid
        nan.replaceSubrange(16..<20, with: withUnsafeBytes(of: Float.nan.bitPattern) { Data($0) })
        let long = LoomAudioPayload(sampleRate: 8000, channels: 1, frames: 8000 * 61, samples: [Float](repeating: 0, count: 8000 * 61)).encoded()
        let replies: [(Data?, String?)] = [(Data([1, 2, 3]), nil), (nan, nil), (long, nil), (valid, "malformed"), (nil, nil), (nil, String(repeating: "x", count: 1000))]
        for (data, error) in replies {
            let c = client(StubService { $0(data, error) })
            XCTAssertThrowsError(try c.decodeSync(Fixtures.wav, fileExtension: "wav")) { XCTAssertEqual($0 as? AudioDecodeClientError, .invalidReply) }
        }
        let rejected = client(StubService { $0(nil, "something-else") })
        XCTAssertThrowsError(try rejected.decodeSync(Fixtures.wav, fileExtension: "wav")) { XCTAssertEqual($0 as? AudioDecodeClientError, .rejected(.failed)) }
        let ok = client(StubService { $0(valid, nil) })
        XCTAssertEqual(try ok.decodeSync(Fixtures.wav, fileExtension: "wav"), valid)
    }

    func testClientTimesOutOnAStalledServiceAndRecovers() throws {
        var held: [(Data?, String?) -> Void] = []
        let lock = NSLock()
        let c = client(StubService { reply in
            lock.lock()
            held.append(reply)
            lock.unlock()
        })
        let start = Date()
        XCTAssertThrowsError(try c.decodeSync(Fixtures.wav, fileExtension: "wav", timeout: 0.3)) { XCTAssertEqual($0 as? AudioDecodeClientError, .timeout) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        let unavailable = AudioDecodeClient(serviceName: nil)
        XCTAssertFalse(unavailable.isAvailable)
        XCTAssertThrowsError(try unavailable.decodeSync(Fixtures.wav, fileExtension: "wav")) { XCTAssertEqual($0 as? AudioDecodeClientError, .unavailable) }
    }

    func testServiceWatchdogAndQueueLimits() {
        let fired = expectation(description: "watchdog")
        fired.assertForOverFulfill = false
        let service = AudioDecodeService(timeout: 0, requiresSandbox: false, onTimeout: { fired.fulfill() })
        let big = Fixtures.surround
        for _ in 0..<12 {
            service.decodeAudio(big, fileExtension: "wav") { _, _ in }
        }
        let busy = expectation(description: "busy")
        busy.assertForOverFulfill = false
        for _ in 0..<8 {
            service.decodeAudio(big, fileExtension: "wav") { _, error in
                if error == AudioDecodeFailure.busy.rawValue { busy.fulfill() }
            }
        }
        wait(for: [fired, busy], timeout: 10)
    }
}
