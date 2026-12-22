import XCTest
import PlatformServices
@testable import PlatformLinux

private final class FakeBadgeSender: LinuxLauncherBadgeSender {
    var messages: [[UInt8]] = []
    var failures = 0
    var failsAlways = false

    func sendLauncherEntryMessage(_ bytes: [UInt8]) -> Bool {
        if failures > 0 || failsAlways {
            if failures > 0 { failures -= 1 }
            return false
        }
        messages.append(bytes)
        return true
    }
}

private struct DecodedSignal {
    var path: String
    var interface: String
    var member: String
    var uri: String
    var count: Int64
    var visible: Bool
}

private func readUInt32(_ bytes: [UInt8], _ at: inout Int) -> UInt32 {
    let v = UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    at += 4
    return v
}

private func align(_ at: Int, _ alignment: Int) -> Int {
    (at + alignment - 1) & ~(alignment - 1)
}

private func readString(_ bytes: [UInt8], _ at: inout Int) -> String {
    let len = Int(readUInt32(bytes, &at))
    let s = String(bytes: bytes[at..<(at + len)], encoding: .utf8)!
    at += len + 1
    return s
}

private func decodeSignal(_ bytes: [UInt8]) -> DecodedSignal? {
    guard bytes.count > 16, bytes[0] == 0x6c, bytes[1] == 4, bytes[3] == 1 else { return nil }
    var at = 4
    let bodyLength = Int(readUInt32(bytes, &at))
    _ = readUInt32(bytes, &at)
    let fieldsLength = Int(readUInt32(bytes, &at))
    var path = "", interface = "", member = "", signature = ""
    var cursor = at
    let fieldsEnd = at + fieldsLength
    while cursor < fieldsEnd {
        cursor = align(cursor, 8)
        let code = bytes[cursor]
        cursor += 1
        let sigLen = Int(bytes[cursor])
        let sig = String(bytes: bytes[(cursor + 1)..<(cursor + 1 + sigLen)], encoding: .utf8)!
        cursor += sigLen + 2
        var value = ""
        if sig == "g" {
            let len = Int(bytes[cursor])
            value = String(bytes: bytes[(cursor + 1)..<(cursor + 1 + len)], encoding: .utf8)!
            cursor += len + 2
        } else {
            cursor = align(cursor, 4)
            value = readString(bytes, &cursor)
        }
        switch code {
        case 1: path = value
        case 2: interface = value
        case 3: member = value
        case 8: signature = value
        default: break
        }
    }
    guard signature == "sa{sv}" else { return nil }
    at = align(at + fieldsLength, 8)
    guard at + bodyLength <= bytes.count else { return nil }
    let uri = readString(bytes, &at)
    let entriesLength = Int(readUInt32(bytes, &at))
    let entriesEnd = at + entriesLength + (align(at + 4, 8) - (at + 4))
    at = align(at, 8)
    var count: Int64 = 0
    var visible = false
    while at < min(entriesEnd, bytes.count) {
        at = align(at, 8)
        if at >= bytes.count { break }
        let key = readString(bytes, &at)
        let sigLen = Int(bytes[at])
        let sig = String(bytes: bytes[(at + 1)..<(at + 1 + sigLen)], encoding: .utf8)!
        at += sigLen + 2
        if sig == "x" {
            at = align(at, 8)
            var v: UInt64 = 0
            for i in 0..<8 { v |= UInt64(bytes[at + i]) << UInt64(i * 8) }
            at += 8
            if key == "count" { count = Int64(bitPattern: v) }
        } else if sig == "b" {
            at = align(at, 4)
            let v = readUInt32(bytes, &at)
            if key == "count-visible" { visible = v != 0 }
        }
    }
    return DecodedSignal(path: path, interface: interface, member: member, uri: uri, count: count, visible: visible)
}

final class LinuxLauncherBadgeTests: XCTestCase {
    func testUpdateSignalDecodesToCountAndVisibility() {
        let sender = FakeBadgeSender()
        let badge = LinuxLauncherBadge(desktopName: "telegram-desktop", sender: sender)!
        badge.count = 42
        XCTAssertEqual(sender.messages.count, 1)
        let decoded = decodeSignal(sender.messages[0])
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.path, "/com/canonical/Unity/LauncherEntry")
        XCTAssertEqual(decoded?.interface, "com.canonical.Unity.LauncherEntry")
        XCTAssertEqual(decoded?.member, "Update")
        XCTAssertEqual(decoded?.uri, "application://telegram-desktop.desktop")
        XCTAssertEqual(decoded?.count, 42)
        XCTAssertEqual(decoded?.visible, true)
    }

    func testZeroAndNilHideTheCount() {
        let sender = FakeBadgeSender()
        let badge = LinuxLauncherBadge(desktopName: "telegram", sender: sender)!
        badge.count = 7
        badge.count = 0
        XCTAssertEqual(sender.messages.count, 2)
        let decoded = decodeSignal(sender.messages[1])
        XCTAssertEqual(decoded?.count, 0)
        XCTAssertEqual(decoded?.visible, false)
        badge.count = 5
        badge.count = nil
        XCTAssertEqual(sender.messages.count, 4)
        XCTAssertEqual(decodeSignal(sender.messages[3])?.visible, false)
    }

    func testNegativeCountsHide() {
        let sender = FakeBadgeSender()
        let badge = LinuxLauncherBadge(desktopName: "telegram", sender: sender)!
        badge.count = -3
        XCTAssertEqual(decodeSignal(sender.messages[0])?.visible, false)
    }

    func testDuplicateCountsAreNotResent() {
        let sender = FakeBadgeSender()
        let badge = LinuxLauncherBadge(desktopName: "telegram", sender: sender)!
        badge.count = 9
        badge.count = 9
        XCTAssertEqual(sender.messages.count, 1)
        badge.count = nil
        badge.count = nil
        XCTAssertEqual(sender.messages.count, 2)
    }

    func testRetryAfterFailureSendsLatestStateOnce() {
        let sender = FakeBadgeSender()
        let badge = LinuxLauncherBadge(desktopName: "telegram", sender: sender)!
        sender.failures = 1
        badge.count = 3
        XCTAssertEqual(sender.messages.count, 0)
        XCTAssertTrue(badge.pendingDelivery)
        badge.count = 4
        XCTAssertEqual(sender.messages.count, 1)
        XCTAssertEqual(decodeSignal(sender.messages[0])?.count, 4)
        XCTAssertFalse(badge.pendingDelivery)
    }

    func testExplicitRetryDeliversPendingState() {
        let sender = FakeBadgeSender()
        let badge = LinuxLauncherBadge(desktopName: "telegram", sender: sender)!
        sender.failsAlways = true
        badge.count = 11
        XCTAssertEqual(sender.messages.count, 0)
        XCTAssertTrue(badge.pendingDelivery)
        sender.failsAlways = false
        badge.retry()
        XCTAssertEqual(sender.messages.count, 1)
        XCTAssertEqual(decodeSignal(sender.messages[0])?.count, 11)
    }

    func testReplayAfterRestartResendsCurrentState() {
        let sender = FakeBadgeSender()
        let badge = LinuxLauncherBadge(desktopName: "telegram", sender: sender)!
        badge.count = 6
        XCTAssertEqual(sender.messages.count, 1)
        badge.replay()
        XCTAssertEqual(sender.messages.count, 2)
        XCTAssertEqual(decodeSignal(sender.messages[1])?.count, 6)
    }

    func testReplayWithoutAnyPublicationDoesNothing() {
        let sender = FakeBadgeSender()
        let badge = LinuxLauncherBadge(desktopName: "telegram", sender: sender)!
        badge.replay()
        XCTAssertEqual(sender.messages.count, 0)
    }

    func testShutdownClearsAndStopsFurtherSends() {
        let sender = FakeBadgeSender()
        let badge = LinuxLauncherBadge(desktopName: "telegram", sender: sender)!
        badge.count = 8
        badge.shutdown()
        XCTAssertEqual(sender.messages.count, 2)
        XCTAssertEqual(decodeSignal(sender.messages[1])?.visible, false)
        badge.count = 3
        XCTAssertEqual(sender.messages.count, 2)
    }

    func testShutdownWithoutPublishedCountDoesNotSend() {
        let sender = FakeBadgeSender()
        let badge = LinuxLauncherBadge(desktopName: "telegram", sender: sender)!
        badge.shutdown()
        XCTAssertEqual(sender.messages.count, 0)
    }

    func testInvalidDesktopNamesAreRejected() {
        XCTAssertNil(LinuxLauncherBadge(desktopName: "", sender: nil))
        XCTAssertNil(LinuxLauncherBadge(desktopName: ".hidden", sender: nil))
        XCTAssertNil(LinuxLauncherBadge(desktopName: "bad name", sender: nil))
        XCTAssertNil(LinuxLauncherBadge(desktopName: "bad/name", sender: nil))
        XCTAssertNil(LinuxLauncherBadge(desktopName: "trailing.", sender: nil))
        XCTAssertNil(LinuxLauncherBadge(desktopName: "emoji-\u{1F600}", sender: nil))
        XCTAssertNotNil(LinuxLauncherBadge(desktopName: "telegram-desktop", sender: nil))
        XCTAssertNotNil(LinuxLauncherBadge(desktopName: "telegram-desktop.desktop", sender: nil))
        XCTAssertEqual(LinuxLauncherBadge(desktopName: "telegram-desktop.desktop", sender: nil)?.desktopURI, "application://telegram-desktop.desktop")
        XCTAssertEqual(LinuxLauncherBadge(desktopName: "org.telegram.desktop", sender: nil)?.desktopURI, "application://org.telegram.desktop")
    }

    func testLargeCountsSurviveEncoding() {
        let sender = FakeBadgeSender()
        let badge = LinuxLauncherBadge(desktopName: "telegram", sender: sender)!
        badge.count = 4_000_000_000
        XCTAssertEqual(decodeSignal(sender.messages[0])?.count, 4_000_000_000)
    }
}
