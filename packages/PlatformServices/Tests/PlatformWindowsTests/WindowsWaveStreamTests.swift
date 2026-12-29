#if os(Windows)
import Dispatch
import PlatformWindowsAudioNative
import XCTest

private var unprepareResult: UInt32 = 0
private var closes = 0

final class WindowsWaveStreamTests: XCTestCase {
    private func open() throws -> OpaquePointer {
        closes = 0
        unprepareResult = 0
        let wave = platform_windows_wave(
            open: { handle, _, _ in handle?.pointee = .init(handle); return 0 },
            prepare: { _, _ in 0 },
            write: { _, _ in 0 },
            reset: { _ in 0 },
            unprepare: { _, _ in unprepareResult },
            close: { _ in closes += 1; return unprepareResult })
        return try XCTUnwrap(platform_windows_audio_open_driver(wave, 48000, 2, 960))
    }

    func testAWriteToADeviceThatReturnsNoBuffersFails() throws {
        let stream = try open()
        let bytes = [UInt8](repeating: 0, count: 3840)
        for _ in 0 ..< 4 { XCTAssertNotEqual(platform_windows_audio_write(stream, bytes, 3840), 0) }
        let returned = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            XCTAssertEqual(platform_windows_audio_write(stream, bytes, 3840), 0)
            returned.signal()
        }
        if returned.wait(timeout: .now() + 15) == .timedOut {
            XCTFail("the write never returned")
            platform_windows_audio_interrupt(stream)
            _ = returned.wait(timeout: .now() + 15)
        }
        platform_windows_audio_close(stream)
    }

    func testCloseEndsTheDeviceWhenTheDriverIsGone() throws {
        for gone: UInt32 in [2, 5, 6] {
            let stream = try open()
            unprepareResult = gone
            platform_windows_audio_close(stream)
            XCTAssertEqual(closes, 1, "MMRESULT \(gone)")
        }
    }

    func testCloseKeepsBuffersTheDriverIsStillPlaying() throws {
        let stream = try open()
        unprepareResult = 33
        platform_windows_audio_close(stream)
        XCTAssertEqual(closes, 0)
    }
}
#endif
