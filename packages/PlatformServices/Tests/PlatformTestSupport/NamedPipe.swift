import Foundation

public enum NamedPipe {
    public static func blocks(in folder: URL, for seconds: Double = 3, _ call: @escaping (String) -> Void) -> Bool {
        #if os(Windows)
        return false
        #else
        let path = folder.appendingPathComponent(UUID().uuidString).path
        guard mkfifo(path, 0o600) == 0 else { return false }
        defer { unlink(path) }
        let returned = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            call(path)
            returned.signal()
        }
        guard returned.wait(timeout: .now() + seconds) == .timedOut else { return false }
        close(open(path, O_WRONLY | O_NONBLOCK))
        _ = returned.wait(timeout: .now() + 10)
        return true
        #endif
    }
}
