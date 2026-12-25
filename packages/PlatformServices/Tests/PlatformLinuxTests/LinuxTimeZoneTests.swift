import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxTimeZoneTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("linux-time-zone-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["New_York", "Tokyo", "Moscow"] { try Data(name.utf8).write(to: directory.appendingPathComponent(name)) }
        try link("New_York")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private var localtime: String { directory.appendingPathComponent("localtime").path }

    private func link(_ zone: String) throws {
        let temporary = directory.appendingPathComponent("localtime.new")
        try? FileManager.default.removeItem(at: temporary)
        try FileManager.default.createSymbolicLink(at: temporary, withDestinationURL: directory.appendingPathComponent(zone))
        XCTAssertEqual(rename(temporary.path, localtime), 0)
    }

    private final class Files {
        var handler: (() -> Void)?
        var directories: [String] = []

        func watch(_ directory: String, _ handler: @escaping () -> Void) -> PlatformObservation? {
            directories.append(directory)
            self.handler = handler
            return PlatformBlockObservation { self.handler = nil }
        }
    }

    private final class Bus {
        var handler: ((LinuxTimeZoneBus.Change) -> Void)?
        lazy var bus = LinuxTimeZoneBus { [unowned self] handler in
            self.handler = handler
            return PlatformBlockObservation { self.handler = nil }
        }
    }

    private final class Recorder {
        var events: [String] = []
        let lock = NSLock()

        func add(_ event: String) { lock.withLock { events.append(event) } }
        var all: [String] { lock.withLock { events } }
    }

    private func zone(bus: LinuxTimeZoneBus? = nil, files: Files? = nil, recorder: Recorder) -> LinuxTimeZone {
        LinuxTimeZone(zoneFile: localtime, bus: bus, watch: files.map { $0.watch }, apply: { recorder.add("apply") }, notify: { recorder.add("notify") },
                      schedule: { _, action in action(); return PlatformBlockObservation {} }, deliver: { $0() })
    }

    func testTheSignalOfTheBusRefreshesFoundationAndThenPostsTheNotificationOnce() throws {
        let recorder = Recorder(), bus = Bus()
        let watcher = zone(bus: bus.bus, recorder: recorder)
        try link("Tokyo")
        bus.handler?(.properties(changed: ["Timezone"], invalidated: []))
        XCTAssertEqual(recorder.all, ["apply", "notify"])
        bus.handler?(.properties(changed: ["Timezone"], invalidated: []))
        XCTAssertEqual(recorder.all, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testOtherPropertiesAndAnUnchangedFileDoNothing() throws {
        let recorder = Recorder(), bus = Bus()
        let watcher = zone(bus: bus.bus, recorder: recorder)
        try link("Tokyo")
        bus.handler?(.properties(changed: ["NTP", "LocalRTC"], invalidated: ["CanNTP"]))
        XCTAssertEqual(recorder.all, [])
        bus.handler?(.owner)
        XCTAssertEqual(recorder.all, ["apply", "notify"])
        bus.handler?(.owner)
        XCTAssertEqual(recorder.all, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testTheFileOfTheZoneIsFollowedWhenThereIsNoBus() throws {
        let recorder = Recorder(), files = Files()
        let watcher = zone(files: files, recorder: recorder)
        XCTAssertEqual(files.directories, [directory.path])
        files.handler?()
        XCTAssertEqual(recorder.all, [])
        try link("Moscow")
        files.handler?()
        XCTAssertEqual(recorder.all, ["apply", "notify"])
        try link("Tokyo")
        files.handler?()
        try link("New_York")
        files.handler?()
        XCTAssertEqual(recorder.all, ["apply", "notify", "apply", "notify", "apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testAZoneFileThatIsAnotherFileWithTheSameNameCountsAsChanged() throws {
        let recorder = Recorder(), files = Files()
        try FileManager.default.removeItem(atPath: localtime)
        try Data("one".utf8).write(to: URL(fileURLWithPath: localtime))
        let watcher = zone(files: files, recorder: recorder)
        try FileManager.default.removeItem(atPath: localtime)
        try Data("another zone".utf8).write(to: URL(fileURLWithPath: localtime))
        files.handler?()
        XCTAssertEqual(recorder.all, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testAFlurryOfSignalsIsOneRefreshAfterTheSettleTime() throws {
        let recorder = Recorder(), files = Files()
        var scheduled: [() -> Void] = [], cancelled = 0
        let watcher = LinuxTimeZone(zoneFile: localtime, bus: nil, watch: files.watch, apply: { recorder.add("apply") }, notify: { recorder.add("notify") },
                                    schedule: { delay, action in
                                        XCTAssertEqual(delay, LinuxTimeZone.settleTime)
                                        scheduled.append(action)
                                        return PlatformBlockObservation { cancelled += 1 }
                                    }, deliver: { $0() })
        try link("Tokyo")
        for _ in 0 ..< 5 { files.handler?() }
        XCTAssertEqual(recorder.all, [])
        XCTAssertEqual(cancelled, 4)
        scheduled.first?()
        XCTAssertEqual(recorder.all, [])
        scheduled.last?()
        XCTAssertEqual(recorder.all, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testTheFolderChangeKeepsItsWaitWhenTheBusFinishesSchedulingLast() throws {
        let recorder = Recorder(), bus = Bus(), files = Files()
        var scheduled: [() -> Void] = [], cancelled: [Int] = []
        let watcher = LinuxTimeZone(zoneFile: localtime, bus: bus.bus, watch: files.watch, apply: { recorder.add("apply") }, notify: { recorder.add("notify") },
                                    schedule: { _, action in
                                        let index = scheduled.count
                                        scheduled.append(action)
                                        if index == 0 { files.handler?() }
                                        return PlatformBlockObservation { cancelled.append(index) }
                                    }, deliver: { $0() })
        try link("Tokyo")
        bus.handler?(.owner)
        XCTAssertEqual(cancelled, [0])
        scheduled.first?()
        XCTAssertEqual(recorder.all, [])
        scheduled.last?()
        XCTAssertEqual(recorder.all, ["apply", "notify"])
        watcher.stop()
        XCTAssertEqual(cancelled, [0, 1])
    }

    func testAStoppedWatcherSeesNothing() throws {
        let recorder = Recorder(), files = Files(), bus = Bus()
        let watcher = zone(bus: bus.bus, files: files, recorder: recorder)
        watcher.stop()
        XCTAssertNil(files.handler)
        XCTAssertNil(bus.handler)
        try link("Tokyo")
        files.handler?()
        bus.handler?(.owner)
        XCTAssertEqual(recorder.all, [])
    }

    func testTheNotificationIsPostedOnTheDeliveryQueueAfterTheRefresh() throws {
        let recorder = Recorder(), files = Files()
        var delivered: [() -> Void] = []
        let watcher = LinuxTimeZone(zoneFile: localtime, bus: nil, watch: files.watch, apply: { recorder.add("apply") }, notify: { recorder.add("notify") },
                                    schedule: { _, action in action(); return PlatformBlockObservation {} }, deliver: { delivered.append($0) })
        try link("Tokyo")
        files.handler?()
        XCTAssertEqual(recorder.all, [])
        delivered.forEach { $0() }
        XCTAssertEqual(recorder.all, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testAnEnvironmentThatNamesTheZoneIsLeftAlone() {
        XCTAssertNil(LinuxTimeZone.system(watch: Files().watch, environment: ["TZ": "Asia/Tokyo"]))
        XCTAssertNil(LinuxTimeZone.system(watch: Files().watch, environment: ["TZ": ""]))
        XCTAssertNotNil(LinuxTimeZone.system(watch: Files().watch, environment: [:]))
    }

    func testTheBusIgnoresEverythingButTheZone() {
        let bus = Bus()
        var count = 0
        let observation = bus.bus.onZoneChange { count += 1 }
        bus.handler?(.properties(changed: ["NTP"], invalidated: []))
        XCTAssertEqual(count, 0)
        bus.handler?(.properties(changed: [], invalidated: ["Timezone"]))
        bus.handler?(.owner)
        XCTAssertEqual(count, 2)
        observation?.cancel()
        XCTAssertNil(bus.handler)
    }

    #if os(Linux)
    func testARealFolderIsFollowedWhenTheZoneIsReplacedByRename() throws {
        let recorder = Recorder(), done = expectation(description: "refreshed")
        let watcher = LinuxTimeZone(zoneFile: localtime, bus: nil, watch: LinuxTimeZone.watch, apply: { recorder.add("apply") }, notify: { recorder.add("notify"); done.fulfill() }, deliver: { $0() })
        try link("Tokyo")
        wait(for: [done], timeout: 5)
        XCTAssertEqual(recorder.all, ["apply", "notify"])
        let quiet = expectation(description: "quiet")
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { quiet.fulfill() }
        wait(for: [quiet], timeout: 5)
        XCTAssertEqual(recorder.all, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }
    #endif
}
