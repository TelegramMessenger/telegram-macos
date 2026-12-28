import Foundation
import IsolatedProcess
import IsolatedProcessNative
import IsolatedServiceChecks
import IsolatedServiceProbes
import PlatformServices
import XCTest

#if !os(macOS)
final class IsolatedProcessTests: XCTestCase {
    private static let build = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #if os(Windows)
    private static let program = IsolatedFixture.name + ".exe"
    private static let directory = try! IsolatedHelperFolder.make([IsolatedFixture.name: IsolatedFixture.name])

    override class func tearDown() { IsolatedHelperFolder.remove(directory) }
    #else
    private static let program = IsolatedFixture.name
    private static let directory = build
    private static let pretender: String = {
        let ready = "\\000\\000\\000\\040TGIS\\000\\001\\002\\000" + String(repeating: "\\000", count: 7) + "\\001" + String(repeating: "\\000", count: 16)
        return "#!/bin/sh\nprintf '\(ready)' >&3\nexec sleep 30\n"
    }()
    #endif
    private var scratch = URL(fileURLWithPath: "")

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("isolated-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    private func checks(cpuSeconds: Int32? = nil) -> IsolatedBackendChecks {
        IsolatedBackendChecks(ProcessIsolatedBackend(directory: Self.directory, cpuSeconds: cpuSeconds), blamesCrashes: true, blamesUnmarkedThreads: false)
    }

    private func refusal() -> IsolatedBackendChecks.Outcome? {
        let refused = IsolatedBackendChecks(ProcessIsolatedBackend(directory: scratch), startupTime: 0.5)
        return refused.outcome(refused.makeService())
    }

    private func assertReleased(from before: (handles: Int32, children: Int), line: UInt = #line) {
        let limit = Date(timeIntervalSinceNow: 15)
        while (isolated_probe_handles() > before.handles || Self.children().count > before.children), Date() < limit { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertLessThanOrEqual(isolated_probe_handles(), before.handles, "descriptors", line: line)
        XCTAssertLessThanOrEqual(Self.children().count, before.children, "children \(Self.children())", line: line)
    }

    private static func children() -> [String] {
        let tasks = (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? []
        return tasks.flatMap { ((try? String(contentsOfFile: "/proc/self/task/\($0)/children", encoding: .utf8)) ?? "").split(separator: " ").map(String.init) }
    }

    #if os(Linux)
    private func ending(of script: String, connects: Bool = true, act: (IsolatedProgram) -> Void = { _ in }) throws -> IsolatedProgram.Ending? {
        let path = scratch.appendingPathComponent("program").path
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
        let ended = expectation(description: "ended")
        ended.isInverted = !connects
        var ending: IsolatedProgram.Ending?
        let program = IsolatedProgram(path: path, connect: { _, _ in connects }, onEnd: {
            ending = $0
            ended.fulfill()
        })
        XCTAssertEqual(program != nil, connects)
        program.map(act)
        wait(for: [ended], timeout: connects ? 10 : 0.5)
        XCTAssertNotEqual(program?.isRunning, true)
        return ending
    }

    func testAProgramReportsHowItEnded() throws {
        let before = (handles: isolated_probe_handles(), children: Self.children().count)
        XCTAssertEqual(try ending(of: "exit 7"), .exited(7))
        XCTAssertEqual(try ending(of: "kill -TERM $$"), .killed(signal: 15))
        XCTAssertEqual(try ending(of: "exec sleep 30") { program in
            XCTAssertTrue(program.isRunning)
            XCTAssertGreaterThan(program.processIdentifier, 0)
            XCTAssertFalse(program.isContained)
            program.terminate()
        }, .killed(signal: 9))
        XCTAssertNil(try ending(of: "exec sleep 30", connects: false))
        XCTAssertNil(IsolatedProgram(path: scratch.appendingPathComponent("missing").path, connect: { _, _ in true }, onEnd: { _ in XCTFail("never started") }))
        assertReleased(from: before)
    }

    func testAHelperKilledFromOutsideBlamesNoRequest() throws {
        for number in [SIGKILL, SIGSEGV, SIGABRT, SIGBUS] {
            let checks = self.checks(), service = IsolatedTransport(helper: IsolatedFixture.concurrentHelper, backend: ProcessIsolatedBackend(directory: Self.directory))
            let helper = try XCTUnwrap(checks.value(service, IsolatedFixture.processID)), ended = expectation(description: "signal \(number)")
            var error: IsolatedServiceError?
            service.submit(IsolatedFixture.spin, payload: Data([1]), timeout: 20) { result in
                if case let .failure(failure) = result { error = failure }
                ended.fulfill()
            }
            Thread.sleep(forTimeInterval: 0.3)
            XCTAssertEqual(kill(pid_t(helper), number), 0)
            wait(for: [ended], timeout: 10)
            XCTAssertEqual(error, .connectionLost, "signal \(number)")
        }
    }
    #endif

    private func warmedUp() -> (handles: Int32, children: Int) {
        let checks = self.checks()
        XCTAssertEqual(checks.outcome(checks.makeService { $0.idleTime = 0.01 }), .success(Data([1])))
        Thread.sleep(forTimeInterval: 0.3)
        return (isolated_probe_handles(), Self.children().count)
    }

    private func blamingService() -> IsolatedService {
        var limits = IsolatedLimits()
        limits.startupTime = 10
        return IsolatedTransport(helper: IsolatedFixture.concurrentHelper, backend: ProcessIsolatedBackend(directory: Self.directory), limits: limits)
    }

    func testAnAbortAFaultAndAStackOverflowBlameTheRunningRequest() {
        let service = blamingService(), checks = self.checks()
        for operation in [IsolatedFixture.crash, IsolatedFixture.fault, IsolatedFixture.overflow] {
            XCTAssertEqual(checks.outcome(service, operation), .failure(.crashed), "operation \(operation.rawValue)")
            XCTAssertEqual(checks.outcome(service), .success(Data([1])), "after operation \(operation.rawValue)")
        }
    }

    func testAHelperEndedByTheSystemBlamesNoRequest() {
        let service = blamingService(), ended = expectation(description: "ended")
        XCTAssertEqual(checks().outcome(service), .success(Data([1])))
        var error: IsolatedServiceError?
        service.submit(IsolatedFixture.spin, payload: Data([1]), timeout: 20) { result in
            if case let .failure(failure) = result { error = failure }
            ended.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertGreaterThan(isolated_probe_end_helper(IsolatedFixture.name), 0)
        wait(for: [ended], timeout: 10)
        XCTAssertEqual(error, .connectionLost)
    }

    func testACrashOnAThreadThatCarriesARequestBlamesOnlyThatRequest() {
        let service = blamingService()
        XCTAssertEqual(checks().outcome(service), .success(Data([1])))
        let ended = expectation(description: "ended")
        ended.expectedFulfillmentCount = 2
        var errors: [IsolatedOperationID: IsolatedServiceError] = [:]
        let lock = NSLock()
        for operation in [IsolatedFixture.pause, IsolatedFixture.carriedCrash] {
            service.submit(operation, payload: Data("3000".utf8), timeout: 20) { result in
                if case let .failure(error) = result { lock.withLock { errors[operation] = error } }
                ended.fulfill()
            }
        }
        wait(for: [ended], timeout: 10)
        XCTAssertEqual(lock.withLock { errors }, [IsolatedFixture.pause: .connectionLost, IsolatedFixture.carriedCrash: .crashed])
    }

    func testAThreadLeftBehindByAnAnsweredRequestBlamesNoOtherRequest() {
        let service = blamingService()
        let checks = self.checks()
        guard case .success? = checks.outcome(service, IsolatedFixture.lateCrash) else { return XCTFail("the first request is answered") }
        XCTAssertEqual(checks.outcome(service, IsolatedFixture.pause, Data("3000".utf8)), .failure(.connectionLost))
    }

    func testTheSharedChecksPassAndReleaseEveryHelper() {
        let before = warmedUp()
        XCTAssertEqual(checks().runAll(), [])
        assertReleased(from: before)
    }

    func testAHelperSurvivesTheTicksOfLibdispatchAfterChannelsEnd() {
        let before = warmedUp()
        let ending = checks()
        ending.channelsThatEnd()
        XCTAssertEqual(ending.failures, [])
        assertReleased(from: before)
    }

    func testRepliesAroundTheSizeOfOneTransferArriveWhole() throws {
        let service = checks().makeService()
        let part = 256 << 10
        for count in [1, part - 37, part - 36, part - 35, part, part + 1, 2 * part - 36, 2 * part, IsolatedFixture.largeReplyBytes] {
            let payload = Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
            XCTAssertEqual(try service.submitAndWait(IsolatedFixture.large, payload: payload, timeout: 10), payload, "\(count)")
        }
    }

    func testTheHelperReachesNoFileNetworkOrProcess() throws {
        let secret = scratch.appendingPathComponent("private.txt")
        try Data("private".utf8).write(to: secret)
        let checks = self.checks(), service = checks.makeService(), port = isolated_probe_listen()
        XCTAssertGreaterThan(port, 0)
        XCTAssertEqual(isolated_probe_file(secret.path), 0)
        XCTAssertEqual(isolated_probe_network(UInt16(port)), 0)
        XCTAssertEqual(isolated_probe_process(), 0)
        XCTAssertEqual(isolated_probe_signal(getpid()), 0)
        for path in [secret.path, Self.build.path, "/etc/passwd"] {
            XCTAssertNotEqual(try XCTUnwrap(checks.value(service, IsolatedFixture.file, path)), 0, path)
        }
        XCTAssertNotEqual(try XCTUnwrap(checks.value(service, IsolatedFixture.network, String(port))), 0)
        XCTAssertNotEqual(try XCTUnwrap(checks.value(service, IsolatedFixture.process)), 0)
        XCTAssertNotEqual(try XCTUnwrap(checks.value(service, IsolatedFixture.signal, String(getpid()))), 0)
        XCTAssertEqual(checks.value(service, IsolatedFixture.descriptors), 0)
        XCTAssertEqual(checks.outcome(service), .success(Data([1])))
    }

    func testMemoryAndProcessorTimeAreLimited() {
        let checks = self.checks(cpuSeconds: 1), service = checks.makeService()
        XCTAssertEqual(checks.value(service, IsolatedFixture.memory, String(64 << 20)), 0)
        XCTAssertNotEqual(checks.value(service, IsolatedFixture.memory, String(2 << 30)), 0)
        let started = Date()
        XCTAssertEqual(checks.outcome(service, IsolatedFixture.spin), .failure(.connectionLost))
        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
        XCTAssertEqual(checks.outcome(service), .success(Data([1])))
    }

    #if os(Windows)
    func testTheHelperReachesNoScreenRegistryProfileOrOtherHelper() throws {
        let checks = self.checks(), service = checks.makeService(), other = checks.makeService()
        XCTAssertEqual(isolated_probe_windows("registry"), 0)
        XCTAssertEqual(checks.outcome(other), .success(Data([1])))
        let neighbour = try XCTUnwrap(checks.value(other, IsolatedFixture.processID))
        XCTAssertEqual(isolated_probe_windows("open:\(neighbour)"), 0)
        for name in ["screen", "registry", "open:\(neighbour)", "open:\(isolated_probe_identity())"] {
            XCTAssertNotEqual(try XCTUnwrap(checks.value(service, IsolatedFixture.windows, name)), 0, name)
        }
        XCTAssertEqual(isolated_probe_is_running(neighbour), 1)
        let packages = try XCTUnwrap(ProcessInfo.processInfo.environment.first { $0.key.uppercased() == "LOCALAPPDATA" }?.value) + "\\Packages"
        let own = "telegram.isolatedhelper.\(isolated_probe_identity())."
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: packages).filter { $0.lowercased().hasPrefix(own) }, [])
    }

    func testTheHelperReadsOnlyTheFilesAndFoldersItNames() throws {
        let files = FileManager.default, checks = self.checks(), accessDenied: Int32 = 5
        let shared = ["IsolatedFixture.dat", "IsolatedFixture.folder/data.dat", "IsolatedFixture.folder/inner/data.dat"]
        let closed = ["other.dat", "other.folder/data.dat", "IsolatedFixture.folder/link/data.dat"]
        let paths = (shared + closed).map(Self.directory.appendingPathComponent)
        for path in paths.dropLast() {
            try files.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("data".utf8).write(to: path)
        }
        let link = Self.directory.appendingPathComponent("IsolatedFixture.folder/link"), junction = Process()
        junction.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\cmd.exe")
        junction.arguments = ["/c", "mklink", "/J"] + [link, Self.directory.appendingPathComponent("other.folder")].map { $0.path.replacingOccurrences(of: "/", with: "\\") }
        junction.standardOutput = FileHandle.nullDevice
        try junction.run()
        junction.waitUntilExit()
        XCTAssertTrue(files.fileExists(atPath: paths[5].path))
        defer { ([link] + ["IsolatedFixture.dat", "IsolatedFixture.folder", "other.dat", "other.folder", "before", "update"].map(Self.directory.appendingPathComponent)).forEach { try? files.removeItem(at: $0) } }
        XCTAssertEqual(paths.map { checks.value(checks.makeService(), IsolatedFixture.file, $0.path) }, paths.map { _ in accessDenied })
        let service = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Self.directory)).isolatedService(IsolatedFixture.readingHelper)
        XCTAssertEqual(paths.map { checks.value(service, IsolatedFixture.file, $0.path) }, [0, 0, 0, accessDenied, accessDenied, accessDenied])
        try Data("data".utf8).write(to: Self.directory.appendingPathComponent("IsolatedFixture.folder/late.dat"))
        XCTAssertEqual(checks.value(service, IsolatedFixture.file, Self.directory.appendingPathComponent("IsolatedFixture.folder/late.dat").path), 0)
        let root = "\\\\?\\" + Self.directory.path.replacingOccurrences(of: "/", with: "\\") + "\\", inner = String(repeating: "\\" + String(repeating: "a", count: 200), count: 4) + "\\"
        let longest = inner + String(repeating: "a", count: 1023 - (root + "update" + inner).utf16.count)
        try files.createDirectory(atPath: root + "before" + inner, withIntermediateDirectories: true)
        isolated_process_share_file(root + "before")
        for (folder, source, target, result) in [("before", paths[3].path, root + "before" + longest, accessDenied), ("update", root + "before", root + "update", 0)] {
            try files.moveItem(atPath: source, toPath: target)
            isolated_process_share_file(root + folder)
            XCTAssertEqual(checks.value(service, IsolatedFixture.file, root + folder + longest), result, "a moved file keeps its rights until its folder is searched, and that happens once")
        }
    }

    func testTheHelperFindsItsOwnBundle() {
        let checks = self.checks()
        XCTAssertEqual(checks.value(checks.makeService(), IsolatedFixture.bundle), 0)
    }

    func testSharedMemoryIsLimited() {
        let checks = self.checks(), service = checks.makeService()
        XCTAssertEqual(checks.outcome(service, IsolatedFixture.windows, Data("sections".utf8)), .failure(.connectionLost))
        XCTAssertEqual(checks.outcome(service), .success(Data([1])))
    }
    #endif

    func testAHelperIsInstalledWhenItsProgramIsInTheFolder() throws {
        let service = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: scratch)).isolatedService(IsolatedFixture.helper), program = scratch.appendingPathComponent(Self.program)
        XCTAssertFalse(service.isInstalled)
        #if os(Windows)
        try FileManager.default.copyItem(at: Self.directory.appendingPathComponent(Self.program), to: program)
        #else
        try Data("program".utf8).write(to: program)
        XCTAssertFalse(service.isInstalled)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        #endif
        XCTAssertTrue(service.isInstalled)
    }

    func testAHelperWithoutIsolationOrThatCannotStartIsRefused() throws {
        let before = warmedUp()
        let program = scratch.appendingPathComponent(Self.program)
        #if os(Windows)
        for name in try FileManager.default.contentsOfDirectory(atPath: Self.directory.path) {
            try FileManager.default.copyItem(at: Self.directory.appendingPathComponent(name), to: scratch.appendingPathComponent(name))
        }
        let programs = [nil, "not a program"]
        #else
        let programs = [Self.pretender, "#!/bin/sh\nexit 1\n", "#!/bin/sh\nexec 3>&-\nexec sleep 30\n", "not a program", nil]
        #endif
        for contents in programs {
            for _ in 0 ..< 500 where FileManager.default.fileExists(atPath: program.path) && (try? FileManager.default.removeItem(at: program)) == nil { Thread.sleep(forTimeInterval: 0.02) }
            if let contents { XCTAssertTrue(FileManager.default.createFile(atPath: program.path, contents: Data(contents.utf8), attributes: [.posixPermissions: 0o755])) }
            XCTAssertEqual(refusal(), .failure(.unavailable), contents ?? "missing")
        }
        assertReleased(from: before)
    }

    func testAStallAndACrashReleaseTheHelper() {
        let before = warmedUp()
        for operation in [IsolatedFixture.stall, IsolatedFixture.crash] {
            let checks = self.checks(), service = checks.makeService()
            XCTAssertEqual(checks.outcome(service, operation), .failure(operation == IsolatedFixture.crash ? .connectionLost : .timeLimitExceeded))
            assertReleased(from: before)
            XCTAssertEqual(checks.outcome(service), .success(Data([1])))
        }
        assertReleased(from: before)
    }

    #if os(Linux)
    func testAFilterOfTheAppDoesNotCountAsIsolation() throws {
        XCTAssertEqual(isolated_probe_filter(), 0)
        let program = scratch.appendingPathComponent(Self.program)
        try Data(Self.pretender.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        XCTAssertEqual(refusal(), .failure(.unavailable))
        let checks = self.checks()
        XCTAssertEqual(checks.outcome(checks.makeService()), .success(Data([1])))
    }

    func testTheProcessStatusIsReadPastALongListOfGroups() throws {
        let status = scratch.appendingPathComponent("status"), names = ["Threads:", "NoNewPrivs:", "Seccomp:", "Seccomp_filters:", "Missing:"]
        for count in [0, 1000, 65536] {
            let groups = (0..<count).map { "\(1_500_000_000 + $0) " }.joined()
            try Data("Name:\tTelegram\nGroups:\t\(groups)\nThreads:\t1\nNoNewPrivs:\t1\nSeccomp:\t2\nSeccomp_filters:\t3\n".utf8).write(to: status)
            XCTAssertEqual(names.map { isolated_process_status_value(status.path, $0) }, [1, 1, 2, 3, -1], "\(count) groups")
        }
        XCTAssertEqual(isolated_process_status_value(scratch.appendingPathComponent("missing").path, "Threads:"), -1)
    }

    func testTheInstalledPlatformParsesInTheSandbox() {
        let previous = Platform.current
        defer { Platform.install(previous) }
        ProcessIsolatedBackend.install()
        XCTAssertEqual(checks().value(Platform.current.isolatedService(IsolatedFixture.helper), IsolatedFixture.file, "/etc/passwd"), EPERM)
    }
    #elseif os(Windows)
    func testTheInstalledPlatformParsesOnlyInTheSandbox() throws {
        let previous = Platform.current, secret = scratch.appendingPathComponent("private.txt"), accessDenied: Int32 = 5
        defer { Platform.install(previous) }
        try Data("private".utf8).write(to: secret)
        ProcessIsolatedBackend.install(directory: Self.directory)
        XCTAssertEqual(checks().value(Platform.current.isolatedService(IsolatedFixture.helper), IsolatedFixture.file, secret.path), accessDenied)
        ProcessIsolatedBackend.install()
        XCTAssertTrue(FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent(Self.program).path))
        XCTAssertEqual(checks().outcome(Platform.current.isolatedService(IsolatedFixture.helper)), .failure(.unavailable))
    }
    #endif

    func testTheInstalledPlatformKeepsTheInputOfTheProgram() {
        let previous = Platform.current, input = Platform.headless().input
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(input: input))
        ProcessIsolatedBackend.install(directory: Self.directory)
        XCTAssertTrue(Platform.current.input === input)
    }

    func testTheHelperEndsWithTheApp() throws {
        let app = Process(), output = Pipe()
        app.executableURL = Self.directory.appendingPathComponent(Self.program)
        app.arguments = [Self.directory.path]
        app.standardOutput = output
        try app.run()
        let helper = try XCTUnwrap(Int32(String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertGreaterThan(helper, 0)
        XCTAssertEqual(isolated_probe_is_running(helper), 1)
        #if os(Windows)
        app.terminate()
        #else
        kill(app.processIdentifier, SIGKILL)
        #endif
        app.waitUntilExit()
        let limit = Date(timeIntervalSinceNow: 15)
        while isolated_probe_is_running(helper) == 1, Date() < limit { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(isolated_probe_is_running(helper), 0)
    }
}
#endif
