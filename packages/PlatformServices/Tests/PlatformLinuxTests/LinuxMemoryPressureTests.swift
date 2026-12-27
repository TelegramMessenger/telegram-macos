@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxMemoryPressureTests: XCTestCase {
    private final class FakeBus: PortalMemoryBus {
        var warn: ((UInt8) -> Void)?

        func onLowMemoryWarning(_ handler: @escaping (UInt8) -> Void) -> PlatformObservation {
            warn = handler
            return PlatformBlockObservation { [weak self] in self?.warn = nil }
        }
    }

    private static let system = "/proc/pressure/memory", app = "/sys/fs/cgroup/user.slice/app-telegram.scope/memory.pressure"
    private let bus = FakeBus()
    private let queue = DispatchQueue(label: "linux-memory")
    private var files: [String: String] = [:]
    private var reads: [String] = []
    private var now: TimeInterval = 0
    private var poll: (() -> Void)?
    private var levels: [PlatformMemoryPressureLevel] = []
    private var observation: PlatformObservation?

    override func setUp() { observe() }

    private func observe(withPortal: Bool = true) {
        observation = nil
        levels = []
        files = [
            "/proc/self/cgroup": "0::/user.slice/app-telegram.scope\n",
            "/proc/meminfo": "MemTotal:       16000000 kB\nMemFree:          200000 kB\nMemAvailable:    1000000 kB\n",
            Self.system: stall(some: "0.00", full: "0.00"),
            Self.app: stall(some: "0.00", full: "0.00"),
        ]
        observation = LinuxMemoryPressure(bus: withPortal ? bus : nil, readFile: { [unowned self] path in
            self.reads.append(path)
            return self.files[path].map { Data($0.utf8) }
        }, clock: { [unowned self] in self.now }, timer: { [unowned self] _, action in
            self.poll = action
            return PlatformBlockObservation { self.poll = nil }
        }, trigger: { _ in nil }).observe(on: queue) { [unowned self] in self.levels.append($0) }
    }

    private func stall(some: String, full: String) -> String {
        "some avg10=\(some) avg60=0.00 avg300=0.00 total=1\nfull avg10=\(full) avg60=0.00 avg300=0.00 total=1\n"
    }

    private func reported() -> [PlatformMemoryPressureLevel] { queue.sync { levels } }

    private func read(_ text: String?) -> [PlatformMemoryPressureLevel] { read(Self.system, text) }

    private func read(_ path: String, _ text: String?) -> [PlatformMemoryPressureLevel] {
        files[path] = text
        reads = []
        now += 10
        poll?()
        return reported()
    }

    func testStallsHaveALevel() {
        for path in [Self.system, Self.app] {
            for (some, full, expected) in [("0.00", "0.00", []), ("4.99", "4.99", []), ("5.00", "0.00", [.warning]), ("80.25", "4.99", [.warning]), ("5.00", "5.00", [.critical]), ("100.00", "100.00", [.critical])] as [(String, String, [PlatformMemoryPressureLevel])] {
                observe()
                XCTAssertEqual(read(path, stall(some: some, full: full)), expected, "\(path) \(some) \(full)")
            }
        }
    }

    func testTheWorseOfTheSystemAndTheAppCounts() {
        files[Self.system] = stall(some: "9.00", full: "0.00")
        XCTAssertEqual(read(Self.app, stall(some: "30.00", full: "20.00")), [.critical])
        observe()
        files[Self.system] = stall(some: "30.00", full: "20.00")
        XCTAssertEqual(read(Self.app, stall(some: "9.00", full: "0.00")), [.critical])
    }

    func testAStallOfAnotherProgramDoesNotCountWhileHalfOfTheMemoryIsAvailable() {
        files["/proc/meminfo"] = "MemTotal: 16000 kB\nMemAvailable: 8001 kB\n"
        XCTAssertEqual(read(stall(some: "90.00", full: "90.00")), [])
        XCTAssertEqual(read("/proc/meminfo", "MemTotal: 16000 kB\nMemAvailable: 8000 kB\n"), [.critical])
    }

    func testTheLimitOfTheAppCountsEvenWhenTheSystemHasMemory() {
        files["/proc/meminfo"] = "MemTotal: 16000 kB\nMemAvailable: 15000 kB\n"
        XCTAssertEqual(read(Self.app, stall(some: "20.00", full: "0.00")), [.warning])
    }

    func testLocalLimitEventsWithoutStallFiles() {
        observe(withPortal: false)
        files[Self.app] = nil
        files[Self.system] = nil
        files["/proc/meminfo"] = "MemTotal: 16000 kB\nMemAvailable: 15000 kB\n"
        let path = "/sys/fs/cgroup/user.slice/app-telegram.scope/memory.events.local"
        let baseline = "high 12\nmax 3\noom 2\noom_kill 1\n"
        XCTAssertEqual(read(path, baseline), [])
        XCTAssertEqual(read(path, "high 13\nmax 3\noom 2\noom_kill 1\n"), [.warning])
        let peak = "high 14\nmax 5\noom 3\noom_kill 1\n"
        XCTAssertEqual(read(path, peak), [.warning, .critical])
        for _ in 0 ..< 8 { XCTAssertEqual(read(path, peak), [.warning, .critical]) }
        XCTAssertEqual(read(path, "max 6\nhigh 14\noom 3\noom_kill 1\n"), [.warning, .critical, .warning])
        XCTAssertEqual(read(path, "oom_kill 2\n"), [.warning, .critical, .warning, .critical])
    }

    func testSharedLimitsAboveTheAppWithoutStallFiles() {
        observe(withPortal: false)
        files[Self.system] = nil
        files["/proc/self/cgroup"] = "0::/user.slice/session/chat\n"
        files["/proc/meminfo"] = "MemTotal: 16000 kB\nMemAvailable: 15000 kB\n"
        let parent = "/sys/fs/cgroup/user.slice/session/memory.events.local"
        let slice = "/sys/fs/cgroup/user.slice/memory.events.local"
        files[slice] = "high 99\noom 1\n"
        XCTAssertEqual(read(parent, "high 2\noom 5\n"), [])
        XCTAssertEqual(read(parent, "high 3\noom 5\n"), [.warning])
        XCTAssertEqual(read(slice, "high 99\noom 2\n"), [.warning, .critical])
        for _ in 0 ..< 8 { XCTAssertEqual(read(parent, "high 3\noom 5\n"), [.warning, .critical]) }
    }

    func testSharedLimitIsVisibleInEitherMountOrder() {
        let leaf = "35 31 0:34 /user.slice/session/chat /run/chat ro - cgroup2 cgroup2 rw\n"
        let parent = "36 31 0:34 /user.slice /run/groups ro - cgroup2 cgroup2 rw\n"
        for mounts in [leaf + parent, parent + leaf] {
            observe(withPortal: false)
            files[Self.system] = nil
            files["/proc/self/cgroup"] = "0::/user.slice/session/chat\n"
            files["/proc/self/mountinfo"] = mounts
            files["/run/chat/memory.events.local"] = "high 0\noom 0\n"
            files["/run/groups/session/chat/memory.events.local"] = "high 0\noom 0\n"
            let path = "/run/groups/session/memory.events.local"
            XCTAssertEqual(read(path, "high 2\noom 5\n"), [], mounts)
            XCTAssertEqual(read(path, "high 3\noom 5\n"), [.warning], mounts)
            XCTAssertEqual(read(path, "high 3\noom 6\n"), [.warning, .critical], mounts)
        }
    }

    func testAppStallsAndEventsCanUseDifferentMounts() {
        files["/proc/self/cgroup"] = "0::/slice/chat\n"
        files["/proc/self/mountinfo"] = """
        35 31 0:34 / /run/groups ro - cgroup2 cgroup2 rw
        36 31 0:34 /slice/cha /run/other ro - cgroup2 cgroup2 rw
        37 31 0:34 /slice/chat /run/chat ro - cgroup2 cgroup2 rw
        """
        let app = "/run/groups/slice/chat/memory.pressure", events = "/run/chat/memory.events.local"
        files["/run/groups/slice/memory.pressure"] = stall(some: "10", full: "10")
        files[app] = stall(some: "0", full: "0")
        XCTAssertEqual(read(events, "high 2\n"), [])
        XCTAssertEqual(read(events, "high 3\n"), [.warning])
        XCTAssertEqual(read(app, stall(some: "10", full: "10")), [.warning, .critical])
        XCTAssertEqual(reads.filter { $0.hasPrefix("/run/") }.sorted(), [
            "/run/chat/memory.pressure", app, "/run/groups/memory.events.local",
            "/run/groups/slice/memory.events.local", events,
        ].sorted())
    }

    func testEqualMountRootsShareOneCounterHistory() {
        let first = "35 31 0:34 /user.slice /run/a ro - cgroup2 cgroup2 rw\n"
        let second = "36 31 0:34 /user.slice /run/b ro - cgroup2 cgroup2 rw\n"
        let a = "/run/a/memory.events.local", b = "/run/b/memory.events.local"
        files["/proc/self/mountinfo"] = first + first + second
        XCTAssertEqual(read(b, "high 7\noom 1\n"), [])
        XCTAssertEqual(reads.filter { $0 == a || $0 == b }, [a, b])
        files["/proc/self/mountinfo"] = second + first
        XCTAssertEqual(read(a, "high 8\noom 1\n"), [.warning])
        XCTAssertEqual(reads.filter { $0 == a || $0 == b }, [a])
        files[a] = nil
        XCTAssertEqual(read(b, "high 8\noom 2\n"), [.warning, .critical])
    }

    func testOnlyLocalEventsThroughTheVisibleMountRootCount() {
        files["/proc/self/mountinfo"] = "35 31 0:34 /user.slice /run/groups rw - cgroup2 cgroup2 rw\n"
        let root = "/run/groups/memory.events.local"
        let unrelated = ["/run/memory.events.local", "/run/groups/memory.events", "/run/groups/other/memory.events.local"]
        for path in unrelated { files[path] = "oom 0\n" }
        XCTAssertEqual(read(root, "max 4\n"), [])
        for path in unrelated { files[path] = "oom 1\n" }
        XCTAssertEqual(read(root, "max 5\n"), [.warning])
        XCTAssertEqual(read("/run/groups/app-telegram.scope/memory.events.local", "oom 9\n"), [.warning])
        XCTAssertEqual(read("/run/groups/app-telegram.scope/memory.events.local", "oom 10\n"), [.warning, .critical])
    }

    func testLegacyMemoryControllerWithoutStalls() {
        observe(withPortal: false)
        files[Self.system] = nil
        files["/proc/self/cgroup"] = "5:memory:/user.slice/chat:1\n"
        files["/proc/self/mountinfo"] = "42 31 0:37 /user.slice/chat:1 /sys/fs/cgroup/memory ro master:26 - cgroup cgroup rw,memory\n"
        let base = "/sys/fs/cgroup/memory/memory."
        files[base + "oom_control"] = "oom_kill_disable 0\nunder_oom 0\noom_kill 2\n"
        XCTAssertEqual(read(base + "failcnt", "8\n"), [])
        XCTAssertEqual(read(base + "failcnt", "9\n"), [.warning])
        XCTAssertEqual(read(base + "oom_control", "under_oom 0\noom_kill 3\n"), [.warning, .critical])
    }

    private let leaf = "36 31 0:37 /user.slice/chat /run/chat ro - cgroup cgroup rw,memory\n"
    private let root = "42 31 0:37 / /run/groups ro - cgroup cgroup rw,memory\n"
    private let direct = "/run/chat/memory.", alias = "/run/groups/user.slice/chat/memory."

    func testLegacyCountersFollowTheGroupAcrossMounts() {
        files["/proc/self/cgroup"] = "5:memory:/user.slice/chat\n"
        for path in [direct, alias] {
            files[path + "failcnt"] = "2\n"
            files[path + "oom_control"] = "under_oom 0\noom_kill 4\n"
        }
        XCTAssertEqual(read("/proc/self/mountinfo", leaf + root), [])
        for path in [direct, alias] { files[path + "failcnt"] = "3\n" }
        XCTAssertEqual(read("/proc/self/mountinfo", root + leaf), [.warning])
        XCTAssertEqual(reads.filter { $0.hasPrefix("/run/") }.sorted(), [direct + "failcnt", direct + "oom_control"])
        files["/proc/self/mountinfo"] = root
        let peak = "under_oom 0\noom_kill 5\n"
        for _ in 0 ..< 8 { XCTAssertEqual(read(alias + "oom_control", peak), [.warning, .critical]) }
    }

    func testLegacyFilesCanUseDifferentMounts() {
        files["/proc/self/cgroup"] = "5:memory:/user.slice/chat\n"
        files["/proc/self/mountinfo"] = leaf + root
        files[direct + "failcnt"] = "2\n"
        XCTAssertEqual(read(alias + "oom_control", "under_oom 0\noom_kill 4\n"), [])
        XCTAssertEqual(read(alias + "oom_control", "under_oom 0\noom_kill 5\n"), [.critical])
        XCTAssertEqual(reads.filter { $0.hasPrefix("/run/") }.sorted(), [direct + "failcnt", direct + "oom_control", alias + "oom_control"])
    }

    func testLegacyCountersSkipInvalidReadingsAndDuplicatePaths() {
        files["/proc/self/cgroup"] = "5:memory:/user.slice/chat\n"
        files["/proc/self/mountinfo"] = leaf + leaf + root
        files[direct + "failcnt"] = "-1\n"
        files[direct + "oom_control"] = "oom_kill_disable 0\nunder_oom x\noom_kill -1\n"
        files[alias + "oom_control"] = "under_oom 1\n"
        XCTAssertEqual(read(alias + "failcnt", "2\n"), [.critical])
        XCTAssertEqual(reads.filter { $0.hasPrefix("/run/") }.sorted(), [direct + "failcnt", direct + "oom_control", alias + "failcnt", alias + "oom_control"])
        files[direct + "oom_control"] = "under_oom 0\noom_kill 4\n"
        for _ in 0 ..< 7 { XCTAssertEqual(read(alias + "failcnt", "2\n"), [.critical]) }
        XCTAssertEqual(read(alias + "failcnt", "3\n"), [.critical, .warning])
        XCTAssertFalse(reads.contains(alias + "oom_control"))
    }

    func testLegacyGroupOrHierarchyChangeAtTheSameMountStartsNewCounters() {
        for (hierarchy, group, count) in [(5, "/chat:1", "1"), (5, "/chat:2", "7"), (6, "/chat:2", "9")] {
            files["/proc/self/cgroup"] = "\(hierarchy):cpu,memory:\(group)\n"
            files["/proc/self/mountinfo"] = "36 31 0:37 \(group) /run/chat ro - cgroup cgroup rw,cpu,memory\n"
            XCTAssertEqual(read(direct + "failcnt", count), [])
        }
        XCTAssertEqual(read(direct + "failcnt", "10"), [.warning])
    }

    func testUnifiedStallsWithUnchangedLegacyCounters() {
        files["/proc/self/cgroup"] = "0::/user.slice/app-telegram.scope\n5:memory:/chat\n"
        files["/proc/self/mountinfo"] = """
        35 31 0:34 /user.slice /sys/fs/cgroup/unified\\040mount rw - cgroup2 cgroup2 rw
        36 31 0:35 / /sys/fs/cgroup/memory rw - cgroup cgroup rw,memory
        """
        let app = "/sys/fs/cgroup/unified mount/app-telegram.scope/memory.pressure"
        files["/sys/fs/cgroup/memory/chat/memory.failcnt"] = "8\n"
        files["/sys/fs/cgroup/memory/chat/memory.oom_control"] = "under_oom 0\noom_kill 2\n"
        XCTAssertEqual(read(app, stall(some: "0.00", full: "0.00")), [])
        XCTAssertEqual(read(app, stall(some: "5.00", full: "0.00")), [.warning])
    }

    func testLegacyOOMIsCurrentEvenOnTheFirstPoll() {
        files["/proc/self/cgroup"] = "0::/other\n5:memory:/chat\n"
        files["/proc/meminfo"] = "MemTotal: 16000 kB\nMemAvailable: 15000 kB\n"
        let path = "/sys/fs/cgroup/memory/chat/memory.oom_control"
        for _ in 0 ..< 10 { XCTAssertEqual(read(path, "under_oom 1\n"), [.critical]) }
    }

    func testGroupChangeStartsNewCountersAndStrongerStallsWin() {
        XCTAssertEqual(read("/sys/fs/cgroup/user.slice/app-telegram.scope/memory.events.local", "high 0\n"), [])
        files["/proc/self/cgroup"] = "0::/other\n"
        XCTAssertEqual(read("/sys/fs/cgroup/other/memory.events.local", "high 9\n"), [])
        files[Self.system] = stall(some: "10.00", full: "8.00")
        XCTAssertEqual(read("/sys/fs/cgroup/other/memory.events.local", "high 10\n"), [.critical])
    }

    func testAnUnreadableAmountOfMemoryDoesNotHideAStall() {
        for text in [nil, "", "MemTotal: 16000 kB\n", "MemAvailable: 9 kB\n", "MemTotal: x kB\nMemAvailable: 9 kB\n", "MemTotal: 0 kB\nMemAvailable: 0 kB\n"] {
            observe()
            files["/proc/meminfo"] = text
            XCTAssertEqual(read(stall(some: "20.00", full: "0.00")), [.warning], text ?? "missing")
        }
    }

    func testMalformedStallsChangeNothing() {
        for text in [nil, "", "\n\n", "some", "some avg10", "some avg10=", "some avg10=x", "some avg10=nan full", "some avg10=inf", "some avg10=-20.00", "some avg10=100.01", "some avg60=90.00", "full avg10=90.00", "none avg10=90.00", "\u{0}\u{1}"] {
            observe()
            files[Self.app] = nil
            XCTAssertEqual(read(text), [], text ?? "missing")
        }
    }

    func testAMalformedFileDoesNotEndAShortage() {
        files[Self.app] = nil
        XCTAssertEqual(read(stall(some: "20.00", full: "0.00")), [.warning])
        for _ in 0 ..< 20 { XCTAssertEqual(read("some avg10=x"), [.warning]) }
        XCTAssertEqual(read(stall(some: "20.00", full: "0.00")), [.warning])
    }

    func testTheRootGroupHoldsTheStallsOfEveryProgram() {
        files["/proc/self/cgroup"] = "0::/\n"
        files["/proc/meminfo"] = "MemTotal: 16000 kB\nMemAvailable: 15000 kB\n"
        XCTAssertEqual(read("/sys/fs/cgroup/memory.pressure", stall(some: "90.00", full: "90.00")), [])
    }

    func testTheGroupOfTheAppIsFoundOnlyInsideTheControlGroups() {
        for (group, path) in [("0::/\n", "/sys/fs/cgroup/memory.pressure"), ("12:cpu:/old\n0::/a b/c:d\n", "/sys/fs/cgroup/a b/c:d/memory.pressure")] {
            observe()
            files["/proc/self/cgroup"] = group
            XCTAssertEqual(read(path, stall(some: "20.00", full: "0.00")), [.warning], group)
        }
        for (group, path) in [("0::/../../etc\n", "/sys/fs/cgroup/../../etc/memory.pressure"), ("0::etc\n", "/sys/fs/cgroupetc/memory.pressure"), ("4:memory:/old\n", "/sys/fs/cgroup/old/memory.pressure"), ("", "/sys/fs/cgroup/memory.pressure")] {
            observe()
            files["/proc/self/cgroup"] = group
            XCTAssertEqual(read(path, stall(some: "20.00", full: "0.00")), [], group)
        }
    }

    func testPortalWarningsHaveALevel() {
        for (value, expected) in [(0, []), (49, []), (50, [.warning]), (100, [.warning]), (254, [.warning]), (255, [.critical])] as [(UInt8, [PlatformMemoryPressureLevel])] {
            observe()
            bus.warn?(value)
            XCTAssertEqual(reported(), expected, "\(value)")
        }
    }

    func testRepeatedPortalWarningsAreOneShortage() {
        for _ in 0 ..< 50 {
            now += 15
            bus.warn?(100)
            XCTAssertEqual(reported(), [.warning])
        }
        now += 15
        bus.warn?(255)
        XCTAssertEqual(reported(), [.warning, .critical])
        now += 60
        bus.warn?(50)
        XCTAssertEqual(reported(), [.warning, .critical, .warning])
    }

    func testThePortalAndTheFilesReportTheSameShortageOnce() {
        bus.warn?(100)
        for _ in 0 ..< 20 { XCTAssertEqual(read(stall(some: "20.00", full: "0.00")), [.warning]) }
        bus.warn?(100)
        XCTAssertEqual(reported(), [.warning])
    }

    func testWithoutAPortalTheFilesAreRead() {
        observe(withPortal: false)
        XCTAssertEqual(read(stall(some: "20.00", full: "20.00")), [.critical])
    }

    func testCancellingStopsListening() {
        let warn = bus.warn, poll = self.poll
        observation?.cancel()
        XCTAssertNil(bus.warn)
        XCTAssertNil(self.poll)
        warn?(255)
        reads = []
        files[Self.system] = stall(some: "20.00", full: "20.00")
        poll?()
        XCTAssertEqual(reads, [])
        XCTAssertEqual(reported(), [])
    }

    #if os(Linux)
    func testTheFilesOfThisComputerAreReadable() {
        let read = expectation(description: "read")
        let observation = LinuxMemoryPressure(bus: nil, readFile: { try? FileHandle(forReadingAtPath: $0)?.readToEnd() }, clock: { PlatformClock.now }, timer: { _, action in
            DispatchQueue.global().async { action(); read.fulfill() }
            return PlatformBlockObservation {}
        }, trigger: { _ in nil }).observe(on: queue) { _ in }
        wait(for: [read], timeout: 1)
        observation.cancel()
    }
    #endif

    func testATriggerReadsTheFilesAndTheTimerOnlyRunsWhileShort() {
        var fire: (() -> Void)?, ticks = 0
        var timer: (() -> Void)?
        files[Self.system] = stall(some: "20.00", full: "0.00")
        let memory = LinuxMemoryPressure(bus: nil, readFile: { [unowned self] in self.files[$0].map { Data($0.utf8) } }, clock: { [unowned self] in self.now },
                                         timer: { _, action in ticks += 1; timer = action; return PlatformBlockObservation { timer = nil } },
                                         trigger: { fire = $0; return PlatformBlockObservation { fire = nil } })
        var seen: [PlatformMemoryPressureLevel] = []
        let watch = memory.observe(on: queue) { seen.append($0) }
        XCTAssertEqual(queue.sync { seen }, [.warning])
        XCTAssertNotNil(timer)
        files[Self.system] = stall(some: "0.00", full: "0.00")
        now += 10
        timer?()
        XCTAssertNil(timer)
        XCTAssertNotNil(fire)
        files[Self.system] = stall(some: "20.00", full: "20.00")
        fire?()
        XCTAssertEqual(queue.sync { seen }, [.warning, .critical])
        XCTAssertNotNil(timer)
        watch.cancel()
        XCTAssertNil(fire)
        XCTAssertNil(timer)
        XCTAssertGreaterThan(ticks, 0)
    }

    #if os(Linux)
    func testTheStallTriggerFailsQuietlyAndDoesNotLeakDescriptors() throws {
        XCTAssertNil(LinuxPressureTrigger(path: "/nonexistent/memory.pressure", fire: {}))
        XCTAssertNil(LinuxPressureTrigger(path: "/proc/self/status", fire: {}))
        let before = try FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd").count
        guard let trigger = LinuxPressureTrigger(path: "/proc/pressure/memory", fire: {}) else { throw XCTSkip("no PSI here") }
        trigger.cancel()
        let end = Date().addingTimeInterval(2)
        while try FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd").count > before, Date() < end { usleep(10_000) }
        XCTAssertLessThanOrEqual(try FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd").count, before)
    }
    #endif
}
