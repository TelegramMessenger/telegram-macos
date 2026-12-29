import Foundation
import PlatformLinux
import PlatformServices
import PlatformTestSupport
import XCTest

final class LinuxTimeZoneTests: XCTestCase {
    private lazy var directory = temporaryFolder("linux-time-zone-")
    private let recorder = Locked<[String]>([]), files = Files(), bus = Bus()

    override func setUpWithError() throws {
        for name in ["New_York", "Tokyo", "Moscow"] { try Data(name.utf8).write(to: directory.appendingPathComponent(name)) }
        try link("New_York")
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

    private func zone(zoneFile: String? = nil, bus: LinuxTimeZoneBus? = nil, files: Files? = nil,
                      schedule: PortalLocation.Schedule? = nil, deliver: @escaping (@escaping () -> Void) -> Void = { $0() }) -> LinuxTimeZone {
        LinuxTimeZone(zoneFile: zoneFile ?? localtime, bus: bus, watch: files.map { $0.watch }, apply: { [recorder] in recorder.add("apply") },
                      notify: { [recorder] in recorder.add("notify") }, schedule: schedule ?? { _, action in
                          action()
                          return PlatformBlockObservation {}
                      }, deliver: deliver)
    }

    func testTheSignalOfTheBusRefreshesFoundationAndThenPostsTheNotificationOnce() throws {
        let watcher = zone(bus: bus.bus)
        try link("Tokyo")
        bus.handler?(.properties(changed: ["Timezone"], invalidated: []))
        XCTAssertEqual(recorder.value, ["apply", "notify"])
        bus.handler?(.properties(changed: ["Timezone"], invalidated: []))
        XCTAssertEqual(recorder.value, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testOtherPropertiesAndAnUnchangedFileDoNothing() throws {
        let watcher = zone(bus: bus.bus)
        try link("Tokyo")
        bus.handler?(.properties(changed: ["NTP", "LocalRTC"], invalidated: ["CanNTP"]))
        XCTAssertEqual(recorder.value, [])
        bus.handler?(.owner)
        XCTAssertEqual(recorder.value, ["apply", "notify"])
        bus.handler?(.owner)
        XCTAssertEqual(recorder.value, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testTheFileOfTheZoneIsFollowedWhenThereIsNoBus() throws {
        let watcher = zone(files: files)
        XCTAssertEqual(files.directories, [directory.path])
        files.handler?()
        XCTAssertEqual(recorder.value, [])
        try link("Moscow")
        files.handler?()
        XCTAssertEqual(recorder.value, ["apply", "notify"])
        try link("Tokyo")
        files.handler?()
        try link("New_York")
        files.handler?()
        XCTAssertEqual(recorder.value, ["apply", "notify", "apply", "notify", "apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testRepeatedSlashesBeforeNonASCIISegmentWatchNormalizedDirectory() {
        let watcher = zone(zoneFile: directory.path + "//é", files: files)
        let nested = zone(zoneFile: directory.path + "///sub//é", files: files)
        XCTAssertEqual(files.directories, [directory.path, directory.path + "/sub"])
        withExtendedLifetime((watcher, nested)) {}
    }

    func testAZoneFileThatIsAnotherFileWithTheSameNameCountsAsChanged() throws {
        try FileManager.default.removeItem(atPath: localtime)
        try Data("one".utf8).write(to: URL(fileURLWithPath: localtime))
        let watcher = zone(files: files)
        try FileManager.default.removeItem(atPath: localtime)
        try Data("another zone".utf8).write(to: URL(fileURLWithPath: localtime))
        files.handler?()
        XCTAssertEqual(recorder.value, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testAFlurryOfSignalsIsOneRefreshAfterTheSettleTime() throws {
        var scheduled: [() -> Void] = [], cancelled = 0
        let watcher = zone(files: files, schedule: { delay, action in
            XCTAssertEqual(delay, LinuxTimeZone.settleTime)
            scheduled.append(action)
            return PlatformBlockObservation { cancelled += 1 }
        })
        try link("Tokyo")
        for _ in 0 ..< 5 { files.handler?() }
        XCTAssertEqual(recorder.value, [])
        XCTAssertEqual(cancelled, 4)
        scheduled.first?()
        XCTAssertEqual(recorder.value, [])
        scheduled.last?()
        XCTAssertEqual(recorder.value, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testTheFolderChangeKeepsItsWaitWhenTheBusFinishesSchedulingLast() throws {
        var scheduled: [() -> Void] = [], cancelled: [Int] = []
        let watcher = zone(bus: bus.bus, files: files, schedule: { [files] _, action in
            let index = scheduled.count
            scheduled.append(action)
            if index == 0 { files.handler?() }
            return PlatformBlockObservation { cancelled.append(index) }
        })
        try link("Tokyo")
        bus.handler?(.owner)
        XCTAssertEqual(cancelled, [0])
        scheduled.first?()
        XCTAssertEqual(recorder.value, [])
        scheduled.last?()
        XCTAssertEqual(recorder.value, ["apply", "notify"])
        watcher.stop()
        XCTAssertEqual(cancelled, [0, 1])
    }

    func testAStoppedWatcherSeesNothing() throws {
        let watcher = zone(bus: bus.bus, files: files)
        watcher.stop()
        XCTAssertNil(files.handler)
        XCTAssertNil(bus.handler)
        try link("Tokyo")
        files.handler?()
        bus.handler?(.owner)
        XCTAssertEqual(recorder.value, [])
    }

    func testTheNotificationIsPostedOnTheDeliveryQueueAfterTheRefresh() throws {
        var delivered: [() -> Void] = []
        let watcher = zone(files: files, deliver: { delivered.append($0) })
        try link("Tokyo")
        files.handler?()
        XCTAssertEqual(recorder.value, [])
        delivered.forEach { $0() }
        XCTAssertEqual(recorder.value, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }

    func testAnEnvironmentThatNamesTheZoneIsLeftAlone() {
        XCTAssertNil(LinuxTimeZone.system(watch: Files().watch, environment: ["TZ": "Asia/Tokyo"]))
        XCTAssertNil(LinuxTimeZone.system(watch: Files().watch, environment: ["TZ": ""]))
        XCTAssertNotNil(LinuxTimeZone.system(watch: Files().watch, environment: [:]))
    }

    func testTheBusIgnoresEverythingButTheZone() {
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
        let recorder = Locked<[String]>([]), done = expectation(description: "refreshed")
        let watcher = LinuxTimeZone(zoneFile: localtime, bus: nil, watch: LinuxTimeZone.watch, apply: { recorder.add("apply") }, notify: { recorder.add("notify"); done.fulfill() }, deliver: { $0() })
        try link("Tokyo")
        wait(for: [done], timeout: 5)
        XCTAssertEqual(recorder.value, ["apply", "notify"])
        let quiet = expectation(description: "quiet")
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { quiet.fulfill() }
        wait(for: [quiet], timeout: 5)
        XCTAssertEqual(recorder.value, ["apply", "notify"])
        withExtendedLifetime(watcher) {}
    }
    #endif
}
