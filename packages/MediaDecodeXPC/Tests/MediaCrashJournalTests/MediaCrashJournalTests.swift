import MediaDecodeValidation
import XCTest

final class MediaCrashJournalTests: XCTestCase {
    private let header = "media-decode-thread-crash-v2\n"
    private let a = String(repeating: "a", count: 64)
    private let b = String(repeating: "b", count: 64)
    private let c = String(repeating: "c", count: 64)

    func testOnlyTerminalMarkersRequestPersistence() {
        var journal = MediaCrashJournal()
        for marker: UInt32 in [0, 1, 4, .max] {
            XCTAssertFalse(journal.record(key: a, marker: marker))
        }
        XCTAssertTrue(journal.record(key: a, marker: 2))
        XCTAssertFalse(journal.record(key: a, marker: 3))
        XCTAssertTrue(journal.record(key: b, marker: 3))
        XCTAssertEqual(journal.data, Data((header + a + "\n" + b + "\n").utf8))
        XCTAssertFalse(journal.contains(fingerprint: a))
    }

    func testSharedFingerprintSurvivesUntilLastDigestEviction() {
        var journal = MediaCrashJournal(maximumCount: 2)
        XCTAssertTrue(journal.record(fingerprint: a, digest: b))
        XCTAssertTrue(journal.record(fingerprint: a, digest: c))
        XCTAssertTrue(journal.record(fingerprint: a, digest: b))
        journal = MediaCrashJournal(data: journal.data, maximumCount: 2)
        XCTAssertTrue(journal.record(key: a, marker: 2))
        XCTAssertTrue(journal.contains(fingerprint: a))
        XCTAssertFalse(journal.contains(fingerprint: a, digest: b))
        XCTAssertTrue(journal.contains(fingerprint: a, digest: c))
        XCTAssertTrue(journal.record(key: b, marker: 2))
        XCTAssertFalse(journal.contains(fingerprint: a))
        XCTAssertTrue(journal.contains(a))
    }

    func testMalformedRecordsAreNeverWritten() {
        var journal = MediaCrashJournal()
        for key in ["/private/file", a.uppercased(), a + ":", a + ":" + b + ":" + c, a + "\n" + b, String(a.dropLast()), String(repeating: "é", count: 32)] {
            XCTAssertFalse(journal.record(key: key, marker: 2))
            XCTAssertFalse(MediaCrashJournal(data: Data((header + key).utf8)).contains(key))
        }
        XCTAssertEqual(journal.data, Data((header + "\n").utf8))
    }

    func testHeaderEncodingAndByteLimit() {
        XCTAssertFalse(MediaCrashJournal(data: Data(("v1\n" + a).utf8)).contains(a))
        var data = Data((header + a + "\n").utf8)
        XCTAssertFalse(MediaCrashJournal(data: data + Data([255])).contains(a))
        data.append(Data(repeating: 10, count: MediaCrashJournal.maximumBytes - data.count))
        XCTAssertTrue(MediaCrashJournal(data: data).contains(a))
        data.append(10)
        XCTAssertFalse(MediaCrashJournal(data: data).contains(a))
    }

    func testRestoreAppliesSuffixBeforeValidationAndDeduplication() {
        let data = Data((header + [a, b, b, "bad", c].joined(separator: "\n")).utf8)
        let journal = MediaCrashJournal(data: data, maximumCount: 4)
        XCTAssertEqual(journal.data, Data((header + b + "\n" + c + "\n").utf8))
        XCTAssertEqual(MediaCrashJournal(data: data, maximumCount: 0).data, Data((header + c + "\n").utf8))
    }
}
