import Foundation
@testable import CodeHighlightXPC

let serviceName = CommandLine.arguments[1]
var failures: [String] = []

func check(_ condition: Bool, _ message: String) {
    print((condition ? "PASS " : "FAIL ") + message)
    if !condition { failures.append(message) }
}

func connect() -> NSXPCConnection {
    let connection = NSXPCConnection(serviceName: serviceName)
    connection.remoteObjectInterface = CodeHighlightLimits.interface()
    connection.resume()
    return connection
}

func status(_ connection: NSXPCConnection) -> [String: Any] {
    let semaphore = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var data: Data?
    let proxy = connection.remoteObjectProxyWithErrorHandler { _ in semaphore.signal() } as? CodeHighlightServiceXPC
    proxy?.bootstrapStatus? { value in
        lock.lock()
        data = value
        lock.unlock()
        semaphore.signal()
    }
    _ = semaphore.wait(timeout: .now() + 10)
    lock.lock()
    defer { lock.unlock() }
    guard let data = data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    print("status " + String(decoding: data, as: UTF8.self))
    return object
}

func checkStatus(_ status: [String: Any], label: String) {
    check(status["dropped"] as? Bool == true, "\(label): service reports bootstrap dropped")
    check(status["special_null"] as? Bool == true, "\(label): TASK_BOOTSTRAP_PORT is null")
    check(status["global_null"] as? Bool == true, "\(label): bootstrap_port global is null")
    check(status["remaining"] as? Int == 0 && status["object_known"] as? Bool == true, "\(label): no send right in the space names the old bootstrap port")
    check(status["xpc_after"] as? Int == 1, "\(label): xpc_connection_create_mach_service(launchservicesd) is invalid after the drop")
    let before = status["xpc_before"] as? Int ?? 0
    check(before == 2 || before == 3, "\(label): the same xpc lookup reached launchservicesd before the drop (\(before))")
    let lookups = status["lookups"] as? [String: [Int]] ?? [:]
    for name in ["com.apple.pasteboard.1", "com.apple.coreservices.launchservicesd", "com.apple.windowserver.active", "com.apple.dock.server", "com.apple.tccd", "com.apple.CARenderServer"] {
        let pair = lookups[name] ?? []
        check(pair.count == 2 && pair[0] == 0 && pair[1] != 0, "\(label): bootstrap_look_up(\(name)) before=\(pair.first ?? -1) after=\(pair.last ?? -1)")
    }
}

func highlight(_ client: CodeHighlightClient, code: String, language: String) -> [CodeHighlightSpan]? {
    let semaphore = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var spans: [CodeHighlightSpan]?
    client.highlight(code: code, language: language) { value in
        lock.lock()
        spans = value
        lock.unlock()
        semaphore.signal()
    }
    _ = semaphore.wait(timeout: .now() + 10)
    lock.lock()
    defer { lock.unlock() }
    return spans
}

func pid(_ status: [String: Any]) -> Int { status["pid"] as? Int ?? -1 }

func alive(_ pid: Int) -> Bool { pid > 0 && kill(pid_t(pid), 0) == 0 }

let samples: [(String, String)] = [
    ("swift", "import Foundation\nlet value = [1, 2, 3].map { $0 * 2 }\nprint(\"value: \\(value)\")\n"),
    ("python", "def fib(n):\n    return n if n < 2 else fib(n - 1) + fib(n - 2)\nprint(fib(10))\n"),
    ("javascript", "const add = (a, b) => a + b; // sum\nconsole.log(`${add(1, 2)}`);\n"),
]

DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 90) {
    print("RESULT FAIL harness timed out")
    exit(2)
}

DispatchQueue.global(qos: .userInitiated).async {
    CodeHighlightClient.log = { line in print("client " + line) }
    let first = connect()
    let firstStatus = status(first)
    if firstStatus.isEmpty {
        print("RESULT FAIL the service did not answer")
        exit(1)
    }
    checkStatus(firstStatus, label: "first connection")
    let client = CodeHighlightClient(cachesResults: false, makeConnection: { NSXPCConnection(serviceName: serviceName) })
    for (language, code) in samples {
        let spans = highlight(client, code: code, language: language)
        check((spans?.count ?? 0) > 3, "after drop: highlighted \(language) into \(spans?.count ?? -1) spans")
    }
    first.invalidate()
    usleep(300_000)
    let second = connect()
    let secondStatus = status(second)
    check(pid(secondStatus) == pid(firstStatus) && pid(firstStatus) > 0, "second connection accepted by the same process \(pid(secondStatus)) after the first closed")
    checkStatus(secondStatus, label: "second connection")
    let again = highlight(client, code: samples[0].1 + "// again\n", language: "swift")
    check((again?.count ?? 0) > 3, "second connection: highlighted swift into \(again?.count ?? -1) spans")
    second.invalidate()
    client.idleTimeout = 0.2
    _ = highlight(client, code: "let idle = true\n", language: "swift")
    var exited = false
    for _ in 0 ..< 60 {
        usleep(100_000)
        if !alive(pid(firstStatus)) { exited = true; break }
    }
    check(exited, "service \(pid(firstStatus)) exited after its last connection closed")
    let third = connect()
    let thirdStatus = status(third)
    check(pid(thirdStatus) > 0 && pid(thirdStatus) != pid(firstStatus), "a relaunched service \(pid(thirdStatus)) accepted a new connection")
    checkStatus(thirdStatus, label: "relaunched service")
    let fresh = CodeHighlightClient(cachesResults: false, makeConnection: { NSXPCConnection(serviceName: serviceName) })
    let relaunched = highlight(fresh, code: samples[1].1, language: "python")
    check((relaunched?.count ?? 0) > 3, "relaunched service: highlighted python into \(relaunched?.count ?? -1) spans")
    third.invalidate()
    print(failures.isEmpty ? "RESULT PASS" : "RESULT FAIL \(failures.count)")
    exit(failures.isEmpty ? 0 : 1)
}
dispatchMain()
