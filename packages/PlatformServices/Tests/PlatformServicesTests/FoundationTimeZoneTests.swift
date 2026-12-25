import Foundation
@testable import PlatformServices
import XCTest

final class FoundationTimeZoneTests: XCTestCase {
    func testAReplacementIsNotReplacedAgain() {
        for (name, replacement) in FoundationTimeZone.replacements {
            XCTAssertNil(FoundationTimeZone.replacements[replacement], name)
            XCTAssertNotEqual(name, replacement)
        }
        XCTAssertEqual(FoundationTimeZone.usableIdentifier("Asia/Kolkata"), "Asia/Calcutta")
        XCTAssertEqual(FoundationTimeZone.usableIdentifier("Etc/UTC"), "GMT")
        XCTAssertEqual(FoundationTimeZone.usableIdentifier("Europe/Berlin"), "Europe/Berlin")
        XCTAssertEqual(FoundationTimeZone.usableIdentifier("Not/AZone"), "Not/AZone")
    }

    func testAReplacementKeepsTheOffsets() throws {
        var checked = 0
        for (name, replacement) in FoundationTimeZone.replacements where name != "Antarctica/Troll" {
            guard let zone = TimeZone(identifier: name), let other = TimeZone(identifier: replacement) else { continue }
            checked += 1
            for month in 0 ..< 14 * 12 {
                let date = Date(timeIntervalSince1970: 1_798_000_000 + Double(month) * 30.5 * 86_400)
                XCTAssertEqual(zone.secondsFromGMT(for: date), other.secondsFromGMT(for: date), "\(name) as \(replacement) at \(date)")
            }
        }
        #if os(Windows)
        XCTAssertEqual(checked, FoundationTimeZone.replacements.count - 1)
        #else
        try XCTSkipIf(checked == 0, "this system knows none of the names")
        #endif
    }

    func testUsableTimeZoneKeepsAGoodZone() throws {
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        XCTAssertEqual(FoundationTimeZone.usable(berlin).identifier, "Europe/Berlin")
        let utc = try XCTUnwrap(TimeZone(identifier: "Etc/UTC"))
        XCTAssertEqual(FoundationTimeZone.usable(utc).secondsFromGMT(), 0)
    }

    func testOnlyWindowsReplacesAName() {
        #if os(Windows)
        XCTAssertEqual(FoundationTimeZone.zone(identifier: "Asia/Kolkata")?.identifier, "Asia/Calcutta")
        #else
        XCTAssertEqual(FoundationTimeZone.zone(identifier: "Europe/Volgograd")?.identifier, "Europe/Volgograd")
        #endif
        XCTAssertNil(FoundationTimeZone.zone(identifier: "Not/AZone"))
    }

    #if os(Windows)
    private static let probe = "FOUNDATION_TIME_ZONE_PROBE"

    private static var names: [String] {
        Set(TimeZone.knownTimeZoneIdentifiers).union(FoundationTimeZone.replacements.keys).union(FoundationTimeZone.replacements.values).sorted()
    }

    func testNoNameStopsAFormatter() throws {
        let names = Self.names
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = folder.appendingPathComponent("names"), progress = folder.appendingPathComponent("progress")
        try Data(names.joined(separator: "\n").utf8).write(to: list)
        var next = 0, stopped: [String] = []
        while next < names.count {
            try Data("\(next)".utf8).write(to: progress)
            let child = Process()
            child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            child.arguments = ["PlatformServicesTests.FoundationTimeZoneTests/testTheChildThatFormats"]
            child.environment = ProcessInfo.processInfo.environment.merging([Self.probe: folder.path]) { $1 }
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            try child.run()
            let end = Date(timeIntervalSinceNow: 120)
            while child.isRunning, Date() < end { Thread.sleep(forTimeInterval: 0.02) }
            if child.isRunning {
                child.terminate()
                return XCTFail("still running")
            }
            if child.terminationStatus == 0 { break }
            let reached = try Int(String(contentsOf: progress, encoding: .utf8)) ?? next
            stopped.append(names[min(reached, names.count - 1)])
            next = reached + 1
        }
        XCTAssertEqual(stopped, [])
    }

    func testTheChildThatFormats() throws {
        guard let folder = ProcessInfo.processInfo.environment[Self.probe].map(URL.init(fileURLWithPath:)) else { return }
        let names = try String(contentsOf: folder.appendingPathComponent("names"), encoding: .utf8).components(separatedBy: "\n")
        let progress = folder.appendingPathComponent("progress")
        var index = try Int(String(contentsOf: progress, encoding: .utf8)) ?? 0
        let winter = Date(timeIntervalSince1970: 1_800_000_000), summer = Date(timeIntervalSince1970: 1_785_000_000)
        while index < names.count {
            try Data("\(index)".utf8).write(to: progress)
            if let zone = FoundationTimeZone.zone(identifier: names[index]) {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US")
                formatter.timeStyle = .short
                formatter.timeZone = zone
                _ = formatter.string(from: winter) + formatter.string(from: summer)
            }
            index += 1
        }
        exit(0)
    }
    #endif
}
