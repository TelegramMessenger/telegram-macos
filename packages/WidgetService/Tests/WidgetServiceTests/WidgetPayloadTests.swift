import XCTest
import zlib
import WidgetEngineServer
import WidgetRenderServer
import WidgetRenderXPC
@testable import WidgetServiceServer

final class WidgetPayloadTests: XCTestCase {
    private var service: WidgetService!
    private var listener: NSXPCListener!
    private var decoder: WidgetPayloadDecoder!

    override func setUp() {
        let engines = WidgetEngineService.configured()
        engines.requiresSandbox = false
        service = WidgetService(engines: engines, renders: WidgetRenderService())
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        decoder = WidgetPayloadDecoder { NSXPCConnection(listenerEndpoint: endpoint) }
    }

    override func tearDown() {
        decoder = nil
        service.invalidateAll()
        listener.invalidate()
        service = nil
        listener = nil
    }

    private func compress(_ data: Data, gzip: Bool = false) -> Data {
        var stream = z_stream()
        XCTAssertEqual(deflateInit2_(&stream, Z_BEST_SPEED, Z_DEFLATED, gzip ? 31 : 15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)), Z_OK)
        defer { deflateEnd(&stream) }
        var result = Data(count: Int(compressBound(uLong(data.count))) + 32)
        let status = data.withUnsafeBytes { input in
            result.withUnsafeMutableBytes { output -> Int32 in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress!)
                stream.avail_in = uInt(input.count)
                stream.next_out = output.bindMemory(to: UInt8.self).baseAddress!
                stream.avail_out = uInt(output.count)
                return deflate(&stream, Z_FINISH)
            }
        }
        XCTAssertEqual(status, Z_STREAM_END)
        result.count = Int(stream.total_out)
        return result
    }

    private func decoded(_ data: Data, gzipOnly: Bool = false) -> String? {
        let done = expectation(description: "payload")
        var html: String?
        decoder.decode(data, gzipOnly: gzipOnly) { html = $0; done.fulfill() }
        wait(for: [done], timeout: 8)
        return html
    }

    func testWidgetPayloadZlibAndGzipCrossTheServiceBoundary() {
        let html = "<div class='widget'>first display</div><script>document.body.dataset.ready='yes'</script>"
        for gzip in [false, true] {
            XCTAssertEqual(decoded(compress(Data(html.utf8), gzip: gzip)), html)
        }
        XCTAssertNil(decoded(compress(Data(html.utf8)), gzipOnly: true))
        XCTAssertEqual(decoded(compress(Data(html.utf8), gzip: true), gzipOnly: true), html)
    }

    func testWidgetPayloadRejectsBombsCorruptionAndInvalidText() {
        XCTAssertNil(decoded(compress(Data(repeating: 65, count: WidgetPayloadDecoder.maximumBytes + 1))))
        XCTAssertNil(decoded(compress(Data([0xff, 0xfe]))))
        let valid = compress(Data("<div>valid</div>".utf8), gzip: true)
        XCTAssertNil(decoded(valid + valid))
        XCTAssertNil(decoded(valid.dropLast()))
        var corrupt = valid
        corrupt[corrupt.count - 8] ^= 1
        XCTAssertNil(decoded(corrupt))
        XCTAssertNil(decoded(Data()))
    }

    func testWidgetPayloadHonorsExactOutputLimit() {
        let text = String(repeating: "a", count: WidgetPayloadDecoder.maximumBytes)
        XCTAssertEqual(decoded(compress(Data(text.utf8)))?.utf8.count, WidgetPayloadDecoder.maximumBytes)
    }

    func testWidgetPayloadRequestReturnsOnMainBeforeConnectionWork() {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let client = WidgetPayloadDecoder {
            entered.signal()
            release.wait()
            return nil
        }
        let done = expectation(description: "unavailable")
        XCTAssertTrue(Thread.isMainThread)
        client.decode(compress(Data("<div>test</div>".utf8))) { value in
            XCTAssertNil(value)
            done.fulfill()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        release.signal()
        wait(for: [done], timeout: 2)
    }

    func testWidgetPayloadFirstLoadWallTimes() {
        for size in [8 * 1024, 64 * 1024, 1024 * 1024] {
            let html = String(repeating: "a", count: size)
            let payload = compress(Data(html.utf8))
            var times: [Double] = []
            for _ in 0 ..< 80 {
                let start = DispatchTime.now().uptimeNanoseconds
                XCTAssertEqual(decoded(payload)?.utf8.count, size)
                times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            times.sort()
            print(String(format: "WidgetPayload bytes=%d samples=80 uncached=true anonymousXPC=true p50=%.3fms p95=%.3fms", size, times[40], times[76]))
        }
    }
}
