import Foundation
import IOSurface
import LottieRenderXPC

let serviceName = CommandLine.arguments[1]
let animationPath = CommandLine.arguments[2]
var failures: [String] = []

func check(_ condition: Bool, _ message: String) {
    print((condition ? "PASS " : "FAIL ") + message)
    if !condition { failures.append(message) }
}

func connect() -> NSXPCConnection {
    let connection = NSXPCConnection(serviceName: serviceName)
    connection.remoteObjectInterface = LottieRenderXPCInterface.service()
    connection.resume()
    return connection
}

func call<T>(_ connection: NSXPCConnection, _ body: (LottieRenderServiceXPC, @escaping (T) -> Void) -> Void) -> T? {
    let semaphore = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var value: T?
    guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in semaphore.signal() }) as? LottieRenderServiceXPC else { return nil }
    body(proxy) { result in
        lock.lock()
        value = result
        lock.unlock()
        semaphore.signal()
    }
    _ = semaphore.wait(timeout: .now() + 10)
    lock.lock()
    defer { lock.unlock() }
    return value
}

func status(_ connection: NSXPCConnection) -> [String: Any] {
    let data: Data? = call(connection) { service, reply in
        if let bootstrapStatus = service.bootstrapStatus { bootstrapStatus(reply) } else { reply(Data()) }
    }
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

func render(_ data: Data, label: String) -> Int32? {
    let pool = LottieRenderPool(connections: 2, makeConnection: { NSXPCConnection(serviceName: serviceName) })
    guard let renderer = pool.makeRenderer(data: data) else {
        check(false, "\(label): renderer opened")
        return nil
    }
    let width: Int32 = 128
    let height: Int32 = 128
    let bytesPerRow = width * 4
    var rendered = 0
    var painted = 0
    for frame in Int32(0) ..< 30 {
        var buffer = Data(count: Int(height * bytesPerRow))
        var ok = false
        for _ in 0 ..< 200 {
            ok = buffer.withUnsafeMutableBytes { bytes in
                renderer.renderFrameIfPossible(with: frame, into: bytes.baseAddress!.assumingMemoryBound(to: UInt8.self), width: width, height: height, bytesPerRow: bytesPerRow)
            }
            if ok { break }
            usleep(5_000)
        }
        if ok {
            rendered += 1
            if buffer.contains(where: { $0 != 0 }) { painted += 1 }
        }
    }
    check(rendered == 30 && painted > 0, "\(label): rendered \(rendered)/30 frames from a real .tgs, \(painted) with visible pixels")
    return nil
}

DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 90) {
    print("RESULT FAIL harness timed out")
    exit(2)
}

DispatchQueue.global(qos: .userInitiated).async {
    let data = try! Data(contentsOf: URL(fileURLWithPath: animationPath))
    let first = connect()
    let sandboxed: Bool? = call(first) { service, reply in service.ping(reply: reply) }
    check(sandboxed == true, "first connection: service is sandboxed")
    let firstStatus = status(first)
    if firstStatus.isEmpty {
        print("RESULT FAIL the service did not answer")
        exit(1)
    }
    checkStatus(firstStatus, label: "first connection")
    _ = render(data, label: "after drop")
    first.invalidate()
    usleep(300_000)
    let second = connect()
    let sandboxedAgain: Bool? = call(second) { service, reply in service.ping(reply: reply) }
    check(sandboxedAgain == true, "second connection accepted after the first closed")
    let secondStatus = status(second)
    check((secondStatus["pid"] as? Int) == (firstStatus["pid"] as? Int), "second connection reached the same service process \(secondStatus["pid"] ?? "nil")")
    checkStatus(secondStatus, label: "second connection")
    _ = render(data, label: "second connection")
    second.invalidate()
    print(failures.isEmpty ? "RESULT PASS" : "RESULT FAIL \(failures.count)")
    exit(failures.isEmpty ? 0 : 1)
}
dispatchMain()
