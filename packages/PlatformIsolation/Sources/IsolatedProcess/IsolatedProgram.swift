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
#elseif os(Linux)
import Foundation
import IsolatedProcessNative

public final class IsolatedProgram {
    public enum Ending: Equatable {
        case exited(Int32)
        case killed(signal: Int32)
    }

    public private(set) var processIdentifier: Int32 = 0
    private let lock = NSLock()
    private var process: isolated_process?
    private var isConnected = false

    public init?(path: String, connect: (_ input: Int32, _ output: Int32) -> Bool, onEnd: @escaping (Ending) -> Void) {
        let launched = DispatchSemaphore(value: 0), decided = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            let process = isolated_process_launch(path, .max)
            guard process.failure == 0 else {
                launched.signal()
                return
            }
            self.process = process
            launched.signal()
            decided.wait()
            if !isConnected { isolated_process_kill(process) }
            var signal: Int32 = 0
            let status = isolated_process_end_status(process, &signal)
            lock.withLock {
                self.process = nil
                isolated_process_close(process)
            }
            if isConnected { onEnd(signal == 0 ? .exited(status) : .killed(signal: signal)) }
        }
        thread.name = "org.telegram.IsolatedProgram"
        thread.start()
        launched.wait()
        guard let process else { return nil }
        processIdentifier = Int32(process.process)
        isConnected = connect(Int32(process.input), Int32(process.output))
        decided.signal()
        if !isConnected { return nil }
    }

    public var isRunning: Bool { lock.withLock { process != nil } }

    public var isContained: Bool { lock.withLock { process.map { isolated_process_is_contained($0) != 0 } ?? false } }

    public func terminate() { lock.withLock { process.map(isolated_process_kill) } }

    public static func enter() -> (input: Int32, output: Int32)? {
        let process = isolated_process_enter()
        return process.failure == 0 ? (Int32(process.input), Int32(process.output)) : nil
    }

    public static func exit(_ status: Int32) -> Never { isolated_process_exit(status) }
}
#endif
