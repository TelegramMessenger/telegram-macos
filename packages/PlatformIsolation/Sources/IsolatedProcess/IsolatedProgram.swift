#if os(Windows)
import Foundation
import IsolatedProcessNative
import WinSDK

public final class IsolatedProgram {
    public let processIdentifier: Int32
    private let lock = NSLock()
    private var process: isolated_process?

    public init?(path: String, files: [String] = [], showsWindow: Bool = false, connect: (_ input: HANDLE, _ output: HANDLE) -> Bool, onEnd: @escaping (_ status: UInt32) -> Void) {
        for file in files { isolated_process_share_file(file) }
        var process = showsWindow ? isolated_process_launch_window(path, .max) : isolated_process_launch(path, .max)
        guard process.failure == 0, let input = Self.handle(process.input), let output = Self.handle(process.output) else { return nil }
        let isConnected = connect(input, output)
        CloseHandle(input)
        CloseHandle(output)
        process.input = 0
        process.output = 0
        let program = Self.handle(process.process)
        processIdentifier = Int32(bitPattern: GetProcessId(program))
        guard isConnected else {
            isolated_process_kill(process)
            isolated_process_close(process)
            return nil
        }
        self.process = process
        DispatchQueue(label: "org.telegram.IsolatedProgram").async { [self] in
            isolated_process_wait(process)
            var status: DWORD = 0
            GetExitCodeProcess(program, &status)
            lock.withLock {
                self.process = nil
                isolated_process_close(process)
            }
            onEnd(status)
        }
    }

    public var isRunning: Bool { lock.withLock { process != nil } }

    public func terminate() { lock.withLock { process.map(isolated_process_kill) } }

    public static func enter() -> (input: HANDLE, output: HANDLE, showsWindow: Bool)? {
        let process = isolated_process_enter()
        guard process.failure == 0, let input = handle(process.input), let output = handle(process.output) else { return nil }
        return (input, output, process.shows_window != 0)
    }

    public static func exit(_ status: Int32) -> Never { isolated_process_exit(status) }

    private static func handle(_ value: Int64) -> HANDLE? { HANDLE(bitPattern: Int(value)) }
}
#endif
