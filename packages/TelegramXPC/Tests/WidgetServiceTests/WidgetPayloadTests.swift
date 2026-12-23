import XCTest
import zlib
import PlatformServices
import WidgetRenderContract
import WidgetRenderXPC
@testable import WidgetServiceServer

final class WidgetPayloadTests: XCTestCase {
    private var rig: WidgetServiceTestRig!
    private var decoder: WidgetPayloadDecoder!

    override func setUp() {
        rig = WidgetServiceTestRig(installFactories: false)
        let transport = rig.transport
        decoder = WidgetPayloadDecoder { transport }
    }

    override func tearDown() {
        decoder = nil
        rig.tearDown()
    }

    private func compress(_ data: Data, gzip: Bool = false) -> Data {
        let input = [UInt8](data)
        var output = [UInt8](repeating: 0, count: Int(compressBound(uLong(input.count))))
        var length = uLong(output.count)
        XCTAssertEqual(compress2(&output, &length, input, uLong(input.count), Z_BEST_SPEED), Z_OK)
        let zlibStream = Data(output.prefix(Int(length)))
        guard gzip else { return zlibStream }
        let checksum = UInt32(truncatingIfNeeded: crc32(0, input, uInt(input.count)))
        var wrapped = Data([0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x03])
        wrapped.append(contentsOf: zlibStream.dropFirst(2).dropLast(4))
        for value in [checksum, UInt32(truncatingIfNeeded: input.count)] {
            for shift in stride(from: 0, to: 32, by: 8) { wrapped.append(UInt8(truncatingIfNeeded: value >> UInt32(shift))) }
        }
        return wrapped
    }

    private func decoded(_ data: Data, gzipOnly: Bool = false) -> String? {
        let done = expectation(description: "payload")
        var html: String?
        decoder.decode(data, gzipOnly: gzipOnly) { html = $0; done.fulfill() }
        wait(for: [done], timeout: 8)
        return html
    }

    func testWidgetPayloadRoundTripExactLimitAndRejectsBombsAndCorruption() {
        let html = "<div class='widget'>first display</div><script>document.body.dataset.ready='yes'</script>"
        for gzip in [false, true] { XCTAssertEqual(decoded(compress(Data(html.utf8), gzip: gzip)), html) }
        XCTAssertNil(decoded(compress(Data(html.utf8)), gzipOnly: true))
        XCTAssertEqual(decoded(compress(Data(html.utf8), gzip: true), gzipOnly: true), html)
        XCTAssertEqual(decoded(compress(Data(repeating: 97, count: WidgetPayloadDecoder.maximumBytes)))?.utf8.count, WidgetPayloadDecoder.maximumBytes)

        let valid = compress(Data("<div>valid</div>".utf8), gzip: true)
        var corrupt = valid
        corrupt[corrupt.count - 8] ^= 1
        for bad in [compress(Data(repeating: 65, count: WidgetPayloadDecoder.maximumBytes + 1)), compress(Data([0xff, 0xfe])), valid + valid, valid.dropLast(), corrupt, Data()] {
            XCTAssertNil(decoded(bad))
        }
    }

    func testWidgetPayloadRequestReturnsOnMainBeforeConnectionWork() {
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let unavailable = IsolatedTransport(helper: WidgetServiceHelper.helper, backend: HeadlessIsolatedHelpers())
        let client = WidgetPayloadDecoder { entered.signal(); release.wait(); return unavailable }
        let done = expectation(description: "unavailable")
        XCTAssertTrue(Thread.isMainThread)
        client.decode(compress(Data("<div>test</div>".utf8))) { XCTAssertNil($0); done.fulfill() }
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        release.signal()
        wait(for: [done], timeout: 2)
    }
}
