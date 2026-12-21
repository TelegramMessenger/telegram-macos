import CrashSignalMarkerTestSupport
import FeatureScreensUI
import XCTest

private func engineOwnsThread(_ name: String) -> Bool { name.hasPrefix("mtproto-") }
private func engineOwnsQueue(_ label: String) -> Bool { label.hasPrefix("org.telegram.MTProtoRust.") }
private func legacyCrashedOnLaunch(_ contents: String) -> Bool {
    let parts = contents.split(whereSeparator: { $0 == " " || $0 == "\n" })
    return parts.count >= 2 && (Double(parts[1]).map { $0 < 15 } ?? false)
}

final class CrashMarkerTests: XCTestCase {
    private var folder: String!
    private var markerPath: String { folder + "/crashhandler-signal" }

    override func setUp() {
        super.setUp()
        folder = NSTemporaryDirectory() + "CrashMarkerTests-" + UUID().uuidString
        try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: nil)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: folder); super.tearDown() }
    private func crash(thread: String, queue: String = "", bundleVersion: String = "283288", signal: Int32 = SIGABRT, file: StaticString = #filePath, line: UInt = #line) -> CrashMarker? {
        XCTAssertEqual(crashOnThreadInChildProcess(markerPath, bundleVersion, thread, queue, signal), 0, file: file, line: line)
        return readCrashMarker(folder: folder)
    }
    private func engineCrash(_ marker: CrashMarker) -> CrashedRun? { marker.crashedRun(onThread: engineOwnsThread, orQueue: engineOwnsQueue) }
    private func write(_ contents: String) { try! contents.write(toFile: markerPath, atomically: true, encoding: .utf8) }

    func testChildCrashRoundTripsFormatAndOwnership() throws {
        let before = Int32(Date().timeIntervalSince1970), abort = try XCTUnwrap(crash(thread: "mtproto-worker-2")), after = Int32(Date().timeIntervalSince1970)
        XCTAssertTrue(abort.signal == SIGABRT && abort.elapsed <= 1 && abort.bundleVersion == "283288" && abort.threadName == "mtproto-worker-2" && abort.isInstantCrash && abort.queueLabel != nil && !engineOwnsQueue(abort.queueLabel ?? "") && abort.timestamp >= before - 1 && abort.timestamp <= after + 1)
        XCTAssertEqual(engineCrash(abort), CrashedRun(bundleVersion: "283288", timestamp: abort.timestamp))

        _ = crash(thread: "mtproto-main", queue: "org.telegram.MTProtoRust.session", signal: SIGSEGV)
        let contents = try String(contentsOfFile: markerPath, encoding: .utf8)
        XCTAssertTrue(["11 0\n", "11 1\n"].contains(where: { contents.hasPrefix($0) }) && contents.hasSuffix("\nbundle 283288\nqueue org.telegram.MTProtoRust.session\nthread mtproto-main\n") && contents.split(separator: "\n", omittingEmptySubsequences: false).count == 5, contents)

        for (thread, queue, bundle, sig, expThread, expQueue, isEngine) in [
            ("mtproto-resolver", "", "283288", SIGBUS, "mtproto-resolver", nil, true),
            ("", "org.telegram.MTProtoRust.streams", "283288", SIGABRT, nil, "org.telegram.MTProtoRust.streams", true),
            ("", "org.telegram.Telegram.trace", "283288", SIGABRT, nil, "org.telegram.Telegram.trace", false),
            ("", "", "283288", SIGABRT, nil, nil, false),
            ("com.apple.NSURLConnectionLoader", "", "283288", SIGABRT, "com.apple.NSURLConnectionLoader", nil, false),
            ("mtproto- worker 1", "org.telegram.MTProtoRust. carrier 2", "283288", SIGABRT, "mtproto- worker 1", "org.telegram.MTProtoRust. carrier 2", true),
            ("mtproto-worker-0", "org.telegram.MTProtoRust.session", "", SIGABRT, "mtproto-worker-0", "org.telegram.MTProtoRust.session", false),
        ] as [(String, String, String, Int32, String?, String?, Bool)] {
            let m = try XCTUnwrap(crash(thread: thread, queue: queue, bundleVersion: bundle, signal: sig))
            XCTAssertTrue(m.signal == sig && m.threadName == expThread && (expQueue == nil || m.queueLabel == expQueue) && m.bundleVersion == (bundle.isEmpty ? nil : bundle))
            XCTAssertEqual(engineCrash(m), isEngine ? CrashedRun(bundleVersion: bundle, timestamp: m.timestamp) : nil)
        }
    }

    func testControlAndNonASCIIBytesAreReplacedAndLongQueueLabelIsCut() throws {
        let marker = try XCTUnwrap(crash(thread: "mtproto-\nworker-\u{e9}", queue: "org.telegram.MTProtoRust.\u{e9}\nx", bundleVersion: "28\n3288"))
        XCTAssertTrue(marker.threadName == "mtproto-?worker-??" && marker.queueLabel == "org.telegram.MTProtoRust.???x" && marker.bundleVersion == "28?3288")
        XCTAssertTrue(try XCTUnwrap(FileManager.default.contents(atPath: markerPath)).allSatisfy { $0 == 0x0a || (0x20...0x7e).contains($0) })

        let label = "org.telegram.MTProtoRust." + String(repeating: "q", count: 600), cut = try XCTUnwrap(crash(thread: "mtproto-main", queue: label)), written = try XCTUnwrap(cut.queueLabel)
        XCTAssertTrue(label.hasPrefix(written) && written.count > 300 && cut.threadName == "mtproto-main" && cut.bundleVersion == "283288")
    }

    private func crashWithCorruptQueueSlot(aborts: Bool, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let start = Date()
        let status = crashWithCorruptQueueSlotInChildProcess(markerPath, "283288", aborts ? 1 : 0)
        XCTAssertEqual(status, 100 + SIGSEGV, "the nested fault reaches the previous SIGSEGV action instead of hanging until the alarm", file: file, line: line)
        XCTAssertLessThan(Date().timeIntervalSince(start), 9, file: file, line: line)
        return try String(contentsOfFile: markerPath, encoding: .utf8)
    }

    func testFaultReadingTheQueueLabelKeepsHeaderAndDies() throws {
        let contents = try crashWithCorruptQueueSlot(aborts: false)
        XCTAssertTrue(["11 0\nbundle 283288\n", "11 1\nbundle 283288\n"].contains(contents), contents)
        let marker = try XCTUnwrap(readCrashMarker(folder: folder))
        XCTAssertTrue(marker.signal == SIGSEGV && marker.bundleVersion == "283288" && marker.queueLabel == nil && marker.threadName == nil)
    }

    func testFaultReadingTheQueueLabelDuringAbortKeepsHeaderAndDies() throws {
        let contents = try crashWithCorruptQueueSlot(aborts: true)
        XCTAssertTrue(["6 0\nbundle 283288\n", "6 1\nbundle 283288\n"].contains(contents), contents)
        XCTAssertEqual(readCrashMarker(folder: folder)?.signal, SIGABRT)
    }

    func testMarkerParsingLegacyMalformedTimestampAndClear() throws {
        _ = crash(thread: "mtproto-worker-1", queue: "org.telegram.MTProtoRust.carrier")
        XCTAssertTrue(legacyCrashedOnLaunch(try String(contentsOfFile: markerPath, encoding: .utf8)))
        write("6 42\nbundle 283288\nqueue org.telegram.MTProtoRust.carrier\nthread mtproto-worker-1\n")
        XCTAssertFalse(legacyCrashedOnLaunch(try String(contentsOfFile: markerPath, encoding: .utf8)))

        write("6 3\n")
        let legacy = try XCTUnwrap(readCrashMarker(folder: folder))
        XCTAssertTrue(legacy.signal == 6 && legacy.elapsed == 3 && legacy.bundleVersion == nil && legacy.queueLabel == nil && legacy.threadName == nil && legacy.isInstantCrash && legacy.crashedRun(onThread: { _ in true }, orQueue: { _ in true }) == nil)

        for (raw, instant, bundle, queue, thread, engineBundle) in [
            ("6 3\nbundle 283288\nthread mtproto-worker-1\n", true, "283288", nil, "mtproto-worker-1", "283288"),
            ("6 3\nbundle 283288\nqueue org.telegram.MTProtoRust.network\n", true, "283288", "org.telegram.MTProtoRust.network", nil, "283288"),
            ("6 3\nbundle 283288\nqueue com.apple.root.default-qos\n", true, "283288", "com.apple.root.default-qos", nil, nil),
            ("6 3600\nbundle 283288\nqueue com.apple.root.default-qos\nthread mtproto-worker-3\n", false, "283288", "com.apple.root.default-qos", "mtproto-worker-3", "283288"),
            ("6 3600\nbundle 283288\nqueue org.telegram.MTProtoRust.session\nthread \n", false, "283288", "org.telegram.MTProtoRust.session", nil, "283288"),
            ("11 1\nfuture value\nthread mtproto-main\nqueue org.telegram.MTProtoRust.streams\nbundle 283290\n", true, "283290", "org.telegram.MTProtoRust.streams", "mtproto-main", "283290"),
        ] as [(String, Bool, String?, String?, String?, String?)] {
            write(raw); let m = try XCTUnwrap(readCrashMarker(folder: folder))
            XCTAssertTrue(m.isInstantCrash == instant && m.bundleVersion == bundle && m.queueLabel == queue && m.threadName == thread && engineCrash(m)?.bundleVersion == engineBundle)
        }
        write("6 3\nbundle 283288\nqueue com.apple.main-thread\nthread mtproto-main\n")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: markerPath)
        let timed = try XCTUnwrap(readCrashMarker(folder: folder))
        XCTAssertTrue(timed.timestamp == 1_700_000_000 && engineCrash(timed) == CrashedRun(bundleVersion: "283288", timestamp: 1_700_000_000))
        clearCrashMarker(folder: folder); XCTAssertNil(readCrashMarker(folder: folder))
        for bad in ["", "6\n", "abort 3\n"] { write(bad); XCTAssertNil(readCrashMarker(folder: folder)) }
    }
}
