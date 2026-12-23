import Foundation
import IsolatedXPC
import LottieRenderCore
import PlatformServices

let serviceName = CommandLine.arguments[1]
let animationPath = CommandLine.arguments[2]
var failures = 0

func check(_ condition: Bool, _ message: String) {
    print((condition ? "PASS " : "FAIL ") + message)
    if !condition { failures += 1 }
}

func value<T>(_ start: (@escaping (Result<T, IsolatedServiceError>) -> Void) -> Void) -> T? {
    let arrived = DispatchSemaphore(value: 0), lock = NSLock()
    var value: T?
    start { result in
        lock.withLock { value = try? result.get() }
        arrived.signal()
    }
    _ = arrived.wait(timeout: .now() + 20)
    return lock.withLock { value }
}

func checkStatus(_ status: [String: Any]) {
    check(status["dropped"] as? Bool == true, "the service reports the bootstrap port dropped")
    check(status["special_null"] as? Bool == true, "TASK_BOOTSTRAP_PORT is null")
    check(status["global_null"] as? Bool == true, "the bootstrap_port global is null")
    check(status["remaining"] as? Int == 0 && status["object_known"] as? Bool == true, "no send right in the space names the old bootstrap port")
    check(status["xpc_after"] as? Int == 1, "xpc_connection_create_mach_service(launchservicesd) is invalid after the drop")
    let before = status["xpc_before"] as? Int ?? 0
    check(before == 2 || before == 3, "the same xpc lookup reached launchservicesd before the drop (\(before))")
    let lookups = status["lookups"] as? [String: [Int]] ?? [:]
    for name in ["com.apple.pasteboard.1", "com.apple.coreservices.launchservicesd", "com.apple.windowserver.active", "com.apple.dock.server", "com.apple.tccd", "com.apple.CARenderServer"] {
        let pair = lookups[name] ?? []
        check(pair.count == 2 && pair[0] == 0 && pair[1] != 0, "bootstrap_look_up(\(name)) before=\(pair.first ?? -1) after=\(pair.last ?? -1)")
    }
}

func checkFrames(_ client: LottieIsolatedClient) {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: animationPath)), let animation = value({ client.open(data, completion: $0) }) else {
        return check(false, "the animation opened")
    }
    let frames = (Int32(0) ..< 30).compactMap { index in
        LottieFrameBatch(frame: index, count: 1, step: 1, width: 128, height: 128, bytesPerRow: 512).flatMap { batch in
            value { client.render(animation, batch, completion: $0) }?.frames.first
        }
    }
    check(frames.count == 30 && frames.contains { $0.contains { $0 != 0 } }, "rendered \(frames.count)/30 frames from a real .tgs after the drop")
}

let transport = IsolatedTransport(helper: .lottieRender, backend: XPCIsolatedBackend { _ in NSXPCConnection(serviceName: serviceName) })
let client = LottieIsolatedClient { transport }
let report = value(client.bootstrapStatus)
if let report, let status = try? JSONSerialization.jsonObject(with: report) as? [String: Any] {
    print("status " + String(decoding: report, as: UTF8.self))
    checkStatus(status)
    checkFrames(client)
} else {
    check(false, "the service answered")
}
print(failures == 0 ? "RESULT PASS" : "RESULT FAIL \(failures)")
exit(failures == 0 ? 0 : 1)
