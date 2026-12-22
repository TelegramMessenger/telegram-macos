import XCTest
@testable import LiveCaptions
@testable import LiveCaptionsServer

private func normalized(_ text: String?) -> String {
    return (text ?? "").lowercased().unicodeScalars.filter { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) || $0 == " " }.map(String.init).joined()
}

final class LiveCaptionsXPCTests: XCTestCase {
    private func makeClient(requiresSandbox: Bool) -> (LiveCaptionsClient, NSXPCListener, LiveCaptionsService) {
        let service = LiveCaptionsService()
        service.requiresSandbox = requiresSandbox
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        let client = LiveCaptionsClient(makeConnection: { NSXPCConnection(listenerEndpoint: endpoint) })
        return (client, listener, service)
    }

    func testALoadFailsWhenTheServiceDropsTheConnection() throws {
        final class Refusing: NSObject, NSXPCListenerDelegate {
            func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
                return false
            }
        }
        let delegate = Refusing()
        let listener = NSXPCListener.anonymous()
        listener.delegate = delegate
        listener.resume()
        defer { listener.invalidate() }
        let endpoint = listener.endpoint
        let client = LiveCaptionsClient(makeConnection: { NSXPCConnection(listenerEndpoint: endpoint) })
        defer { client.invalidate() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("captions-\(UUID().uuidString)")
        try Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let done = expectation(description: "load")
        client.load(recognizer: file, voiceDetector: file, threads: 1) { result in
            if case let .failure(.loadFailed(reason)) = result {
                XCTAssertTrue(reason.hasPrefix("the service connection was lost"), reason)
            } else {
                XCTFail("\(result)")
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testTheLastCaptionsArriveAfterClosing() throws {
        final class Service: NSObject, NSXPCListenerDelegate, LiveCaptionsServiceXPC {
            static let last: [CaptionEvent] = [.commit([CaptionWord(text: "last", start: 0, end: 1, join: false)])]

            func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
                connection.exportedInterface = LiveCaptionsXPCInterface.service()
                connection.exportedObject = self
                connection.resume()
                return true
            }

            func ping(reply: @escaping (Bool) -> Void) { reply(true) }
            func load(_ recognizer: FileHandle, voiceDetector: FileHandle, threads: Int32, reply: @escaping (String?, [String]) -> Void) { reply(nil, ["en"]) }
            func open(_ stream: Int64, languages: String, reply: @escaping (Bool) -> Void) { reply(true) }
            func decodeOrdered(_ stream: Int64, samples: Data, reply: @escaping (Data?) -> Void) {
                reply(samples.count == 4 ? CaptionEventWire.encode([.language("en")]) : Data("[]".utf8))
            }

            func finishOrdered(_ stream: Int64, reply: @escaping (Data?) -> Void) { reply(CaptionEventWire.encode(Self.last)) }
            func close(_ stream: Int64, reply: @escaping () -> Void) { reply() }
        }
        let service = Service()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let endpoint = listener.endpoint
        let client = LiveCaptionsClient(makeConnection: { NSXPCConnection(listenerEndpoint: endpoint) })
        defer { client.invalidate() }
        for _ in 0 ..< 20 {
            let finished = expectation(description: "last captions")
            var received: [CaptionEvent] = []
            let stream = client.openStream(languages: ["en"]) { events in
                received += events
                if events == Service.last { finished.fulfill() }
            }
            stream.append([0.5])
            stream.append([0.5, 0.5])
            stream.close()
            wait(for: [finished], timeout: 10)
            XCTAssertEqual(received, [.language("en")] + Service.last)
        }
    }

    func testAnUnsandboxedServiceRefusesToLoad() throws {
        let (client, listener, service) = makeClient(requiresSandbox: true)
        defer { client.invalidate(); listener.invalidate() }
        _ = service
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("captions-\(UUID().uuidString)")
        try Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let done = expectation(description: "load")
        client.load(recognizer: file, voiceDetector: file, threads: 1) { result in
            if LiveCaptionsSandbox.isSandboxed {
                XCTFail("the test process should not be sandboxed")
            }
            XCTAssertEqual(result, .failure(.loadFailed("the service is not sandboxed")))
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testAStreamThroughXPCGivesTheReferenceText() throws {
        guard let directory = ProcessInfo.processInfo.environment["LIVE_CAPTIONS_CORPUS"] else {
            throw XCTSkip("LIVE_CAPTIONS_CORPUS is not set")
        }
        let root = URL(fileURLWithPath: directory)
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("expected.json"))) as? [String: String] ?? [:]
        let (client, listener, service) = makeClient(requiresSandbox: false)
        defer { client.invalidate(); listener.invalidate() }
        _ = service
        let loaded = expectation(description: "load")
        client.load(recognizer: root.appendingPathComponent("en-ru-uk.tzf"), voiceDetector: root.appendingPathComponent("silero_vad.onnx"), threads: 4) { result in
            XCTAssertEqual(try? result.get(), ["en", "ru", "uk"])
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 30)
        for name in ["ru-first", "uk-Lesya", "en-Daniel"] {
            let samples = littleEndianFloats(try Data(contentsOf: root.appendingPathComponent("\(name).f32")))
            let lock = NSLock()
            var committed = ""
            var partials = 0
            let finished = expectation(description: name)
            let reference = try XCTUnwrap(expected[name])
            let stream = client.openStream(languages: [String(name.prefix(2))]) { events in
                lock.lock()
                for event in events {
                    switch event {
                    case let .commit(words):
                        CaptionText.append(words, to: &committed)
                    case .partial:
                        partials += 1
                    default:
                        break
                    }
                }
                let done = committed == reference
                lock.unlock()
                if done {
                    finished.fulfill()
                }
            }
            var offset = 0
            while offset < samples.count {
                let end = min(samples.count, offset + 1_600)
                stream.append(Array(samples[offset ..< end]))
                offset = end
            }
            stream.close()
            wait(for: [finished], timeout: 30)
            lock.lock()
            XCTAssertEqual(committed, reference, name)
            XCTAssertGreaterThan(partials, 3, name)
            lock.unlock()
        }
    }

    func testTheEngineCaptionsCallAudioThroughXPC() throws {
        guard let directory = ProcessInfo.processInfo.environment["LIVE_CAPTIONS_CORPUS"] else {
            throw XCTSkip("LIVE_CAPTIONS_CORPUS is not set")
        }
        let root = URL(fileURLWithPath: directory)
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("expected.json"))) as? [String: String] ?? [:]
        let (client, listener, service) = makeClient(requiresSandbox: false)
        defer { client.invalidate(); listener.invalidate() }
        _ = service
        let loaded = expectation(description: "load")
        client.load(recognizer: root.appendingPathComponent("en-ru-uk.tzf"), voiceDetector: root.appendingPathComponent("silero_vad.onnx"), threads: 4) { _ in
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 30)
        let names = ["ru-first", "en-Daniel"]
        let queue = DispatchQueue(label: "test.engine.xpc")
        var configuration = CallCaptionsEngine.Configuration()
        configuration.finalLineLifetime = 1_000
        configuration.openLineLifetime = 1_000
        configuration.maximumLines = 100
        configuration.maximumLineLength = 10_000
        configuration.idleCloseSeconds = 0.5
        let lock = NSLock()
        var finals: [UInt32: [String]] = [:]
        let engine = CallCaptionsEngine(provider: client, languages: ["ru", "en"], configuration: configuration, queue: queue, update: { lines in
            lock.lock()
            for line in lines where line.isFinal {
                if !(finals[line.speaker] ?? []).contains(line.text) {
                    finals[line.speaker, default: []].append(line.text)
                }
            }
            lock.unlock()
        })
        let clips = try names.map { name -> [Float] in
            let samples = littleEndianFloats(try Data(contentsOf: root.appendingPathComponent("\(name).f32")))
            var upsampled = [Float](repeating: 0, count: samples.count * 3)
            for index in 0 ..< samples.count {
                let next = index + 1 < samples.count ? samples[index + 1] : samples[index]
                upsampled[index * 3] = samples[index]
                upsampled[index * 3 + 1] = samples[index] + (next - samples[index]) / 3
                upsampled[index * 3 + 2] = samples[index] + 2 * (next - samples[index]) / 3
            }
            return upsampled + [Float](repeating: 0, count: 48_000)
        }
        let length = clips.map(\.count).max() ?? 0
        var offset = 0
        while offset < length {
            queue.sync {
                for (index, clip) in clips.enumerated() where offset < clip.count {
                    let end = min(clip.count, offset + 480)
                    var values = clip[offset ..< end].map { Int16(max(-32_768, min(32_767, ($0 * 32_768).rounded()))) }
                    engine.push(speaker: UInt32(index + 1), sampleRate: 48_000, int16: Data(bytes: &values, count: values.count * 2))
                }
            }
            offset += 480
        }
        queue.sync {
            XCTAssertEqual(engine.openStreamCount, 2)
        }
        Thread.sleep(forTimeInterval: 0.6)
        queue.sync {
            engine.tick()
            XCTAssertEqual(engine.openStreamCount, 0)
        }
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            lock.lock()
            let done = names.enumerated().allSatisfy { index, name in normalized(finals[UInt32(index + 1)]?.joined(separator: " ")) == normalized(expected[name]) }
            lock.unlock()
            if done {
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        lock.lock()
        for (index, name) in names.enumerated() {
            XCTAssertEqual(normalized(finals[UInt32(index + 1)]?.joined(separator: " ")), normalized(expected[name]), name)
        }
        lock.unlock()
    }

    func testSamplesDecodeFromAnExplicitLittleEndianFixture() {
        let rows: [(name: String, bytes: [UInt8], decoded: UInt32)] = [
            ("zero", [0x00, 0x00, 0x00, 0x00], 0x0000_0000),
            ("negative zero", [0x00, 0x00, 0x00, 0x80], 0x8000_0000),
            ("half", [0x00, 0x00, 0x00, 0x3f], 0x3f00_0000),
            ("negative three quarters", [0x00, 0x00, 0x40, 0xbf], 0xbf40_0000),
            ("one", [0x00, 0x00, 0x80, 0x3f], 0x3f80_0000),
            ("negative one", [0x00, 0x00, 0x80, 0xbf], 0xbf80_0000),
            ("smallest subnormal", [0x01, 0x00, 0x00, 0x00], 0x0000_0001),
            ("just above one", [0x01, 0x00, 0x80, 0x3f], 0x3f80_0000),
            ("just below negative one", [0x01, 0x00, 0x80, 0xbf], 0xbf80_0000),
            ("ten", [0x00, 0x00, 0x20, 0x41], 0x3f80_0000),
            ("lowest finite", [0xff, 0xff, 0x7f, 0xff], 0xbf80_0000),
            ("positive infinity", [0x00, 0x00, 0x80, 0x7f], 0x0000_0000),
            ("negative infinity", [0x00, 0x00, 0x80, 0xff], 0x0000_0000),
            ("quiet NaN", [0x00, 0x00, 0xc0, 0x7f], 0x0000_0000),
            ("signalling NaN", [0x01, 0x00, 0x80, 0x7f], 0x0000_0000),
            ("negative NaN", [0xff, 0xff, 0xff, 0xff], 0x0000_0000),
        ]
        for row in rows {
            XCTAssertEqual(LiveCaptionsXPCInterface.decode(Data(row.bytes))?.map(\.bitPattern), [row.decoded], row.name)
        }
        let decoded = LiveCaptionsXPCInterface.decode(Data(rows.flatMap(\.bytes)))
        XCTAssertEqual(decoded?.map(\.bitPattern), rows.map(\.decoded))
    }

    func testTrailingBytesAfterWholeSamplesRejectTheBlock() {
        let whole: [UInt8] = [0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x3f]
        XCTAssertEqual(LiveCaptionsXPCInterface.decode(Data(whole)), [1, 0.5])
        for extra in 1...3 {
            XCTAssertNil(LiveCaptionsXPCInterface.decode(Data(whole + [UInt8](repeating: 0x3f, count: extra))), "\(extra)")
        }
    }

    func testTheLargestAppendDecodesEverySampleAndOneMoreIsRejected() {
        let limit = LiveCaptionsXPCInterface.maximumAppendSamples
        let body: [UInt8] = [0x00, 0x00, 0x40, 0xbf]
        let last: [UInt8] = [0x00, 0x00, 0x00, 0x3f]
        var largest = Data(Array(repeating: body, count: limit - 1).joined())
        largest.append(contentsOf: last)
        let decoded = LiveCaptionsXPCInterface.decode(largest)
        XCTAssertEqual(decoded?.count, limit)
        XCTAssertEqual(decoded?.dropLast().allSatisfy { $0 == -0.75 }, true)
        XCTAssertEqual(decoded?.last, 0.5)
        XCTAssertNil(LiveCaptionsXPCInterface.decode(largest + body))
        for extra in 1...3 {
            XCTAssertNil(LiveCaptionsXPCInterface.decode(largest + [UInt8](repeating: 0x00, count: extra)), "\(extra)")
        }
    }
}
