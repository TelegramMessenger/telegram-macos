import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import IsolatedServiceProbes
import PlatformServices

@_cdecl("isolated_helper_main")
public func runHelper() { ProcessIsolatedHelper.run(IsolatedFixture.concurrentHelper, work: IsolatedFixture.run) }

@_cdecl("Java_org_telegram_lab_isolated_Checks_run")
public func runChecks() {
    let report = IsolatedAndroidReport()
    report.run()
    try? report.text.write(toFile: report.setting("TG_RESULT_FILE"), atomically: true, encoding: .utf8)
}

private final class IsolatedAndroidReport {
    private(set) var text = ""
    private var failed = 0
    private let backend = ProcessIsolatedBackend()

    func setting(_ name: String) -> String { ProcessInfo.processInfo.environment[name] ?? "" }

    private func check(_ isTrue: Bool, _ message: String) {
        text += (isTrue ? "PASS " : "FAIL ") + message + "\n"
        if !isTrue { failed += 1 }
    }

    private func waitUntil(_ isTrue: () -> Bool) -> Bool {
        let limit = Date(timeIntervalSinceNow: 5)
        while !isTrue(), Date() < limit { Thread.sleep(forTimeInterval: 0.02) }
        return isTrue()
    }

    func run() {
        let checks = IsolatedBackendChecks(backend)
        _ = checks.outcome(checks.makeService { $0.idleTime = 0.01 })
        Thread.sleep(forTimeInterval: 0.5)
        let handles = isolated_probe_handles()
        let failures = checks.runAll()
        check(failures.isEmpty, "shared backend checks \(failures)")
        separation(checks)
        death(checks)
        limits(checks)
        unbind(checks)
        refusals()
        check(waitUntil { isolated_probe_handles() <= handles }, "every descriptor is closed (\(handles) before, \(isolated_probe_handles()) after)")
        text += failed == 0 ? "RESULT PASS\n" : "RESULT FAIL \(failed)\n"
    }

    private func separation(_ checks: IsolatedBackendChecks) {
        let service = checks.makeService(), file = setting("TG_PRIVATE_FILE"), port = UInt16(setting("TG_PORT")) ?? 0
        let app = isolated_probe_identity(), helper = checks.value(service, IsolatedFixture.identity) ?? 0
        check(helper != app && (90000...99999).contains(helper % 100_000), "the helper has its own isolated UID (\(helper), the app has \(app))")
        check(isolated_probe_file(file) == 0, "the app reads its private file")
        let denied = checks.value(service, IsolatedFixture.file, file)
        check([EACCES, EPERM, ENOENT].contains(denied), "the helper cannot read it (\(denied ?? -1))")
        check(isolated_probe_network(port) == 0, "the app connects to a local port")
        let refused = checks.value(service, IsolatedFixture.network, String(port))
        check(refused == EACCES || refused == EPERM, "the helper cannot connect to it (\(refused ?? -1))")
        check(checks.value(service, IsolatedFixture.memory, String(64 << 20)) == 0, "the helper may use 64 MiB")
        let excess = checks.value(service, IsolatedFixture.memory, String(2 << 30))
        check(excess != 0, "the helper may not use 2 GiB (\(String(describing: excess)))")
        check(checks.outcome(service) == .success(Data([1])), "a valid reply")
    }

    private func death(_ checks: IsolatedBackendChecks) {
        let service = checks.makeService()
        let user = checks.value(service, IsolatedFixture.identity), process = checks.value(service, IsolatedFixture.processID) ?? 0
        check(isolated_probe_is_running(process) == 1, "the helper runs as process \(process)")
        let started = Date()
        check(checks.outcome(service, IsolatedFixture.crash) == .failure(.connectionLost), "a service death fails the running request")
        let next = checks.value(service, IsolatedFixture.identity), rebound = checks.value(service, IsolatedFixture.processID)
        check(next != nil && next != user && rebound != process, "the next request has a new service (UID \(user ?? 0) -> \(next ?? 0)) after \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
        check(waitUntil { isolated_probe_is_running(process) == 0 }, "the dead helper is gone")
    }

    private func limits(_ checks: IsolatedBackendChecks) {
        let service = checks.makeService {
            $0.maximumRequests = 2
            $0.maximumBytes = 4096
        }
        let spin = service.submit(IsolatedFixture.spin, payload: Data([1]), timeout: 20) { _ in }
        check(checks.outcome(service, .echo, Data(count: 4096)) == .failure(.overloaded), "too many outstanding bytes are refused")
        let waiting = service.submit(.echo, payload: Data([1]), timeout: 20) { _ in }
        check(checks.outcome(service) == .failure(.overloaded), "too many outstanding requests are refused")
        waiting.cancel()
        spin.cancel()
        check(checks.outcome(service) == .success(Data([1])), "the budget is free after a cancel")
    }

    private func unbind(_ checks: IsolatedBackendChecks) {
        var service: IsolatedService? = checks.makeService()
        let process = service.flatMap { checks.value($0, IsolatedFixture.processID) } ?? 0, lock = NSLock()
        var results: [IsolatedBackendChecks.Outcome] = []
        service?.submit(IsolatedFixture.spin, payload: Data([1]), timeout: 20) { result in lock.withLock { results.append(result) } }
        Thread.sleep(forTimeInterval: 0.2)
        check(process > 0 && isolated_probe_is_running(process) == 1, "a busy helper runs before the unbind")
        service = nil
        check(waitUntil { isolated_probe_is_running(process) == 0 }, "the unbind ends it")
        check(waitUntil { lock.withLock { !results.isEmpty } } && results.count == 1, "its request completes once \(results)")
    }

    private func refusals() {
        for name in ["UndeclaredHelper", "NotIsolatedHelper", "ExportedHelper", "DisabledHelper", "NoLibraryHelper"] {
            let checks = IsolatedBackendChecks(backend)
            let service = IsolatedTransport(helper: IsolatedHelper(name: name, operations: [.echo]), backend: backend)
            let outcome = checks.outcome(service)
            check(outcome == .failure(.unavailable), "\(name) is refused (\(String(describing: outcome)))")
        }
    }
}
