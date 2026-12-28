import Foundation
import IsolatedProcessNative
import PlatformServices

#if !os(macOS)
public final class ProcessIsolatedBackend: IsolatedBackend {
    private let cpuSeconds: Int32?

    #if os(Android)
    private let helpers: Set<String>?

    public init(helpers: Set<String>? = nil) { self.helpers = helpers; cpuSeconds = nil }

    private func program(_ helper: IsolatedHelper) -> String? {
        helpers?.contains(helper.name) == false ? nil : helper.name
    }
    #else
    private let directory: URL

    public init(directory: URL, cpuSeconds: Int32? = nil) {
        self.directory = directory
        self.cpuSeconds = cpuSeconds
    }

    public static func install(directory: URL? = nil, services: (IsolatedBackend) -> PlatformServicing = { Platform.headless(isolatedHelpers: $0, input: Platform.current.input, fonts: Platform.current.fonts) }) {
        Platform.install(services(ProcessIsolatedBackend(directory: directory ?? IsolatedHelper.programs)))
    }

    private func program(_ helper: IsolatedHelper) -> String? { helper.program(in: directory) }
    #endif

    public func has(_ helper: IsolatedHelper) -> Bool { program(helper) != nil }

    public func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        guard let program = program(helper) else { throw IsolatedServiceError.unavailable }
        #if os(Windows)
        for file in helper.files(in: directory) { isolated_process_share_file(file.path) }
        #endif
        let link = ProcessIsolatedLink(cpuSeconds: cpuSeconds ?? Int32(helper.maximumTimeLimit.rounded(.up)) * Int32(helper.maximumConcurrentRequests) * 2 + 5, blamesCrashes: helper.blamesCrashes, events: events)
        DispatchQueue(label: "org.telegram.IsolatedProcess.\(helper.name)", qos: .userInitiated).async { link.run(program) }
        return link
    }
}

extension isolated_process {
    static let transferBytes = 256 << 10

    func write(head: [UInt8] = [], _ frame: Data) -> Bool {
        var part = head, rest = frame[...]
        while !part.isEmpty || !rest.isEmpty {
            let next = rest.prefix(Self.transferBytes - part.count)
            part.append(contentsOf: next)
            rest = rest.dropFirst(next.count)
            guard isolated_process_write(self, part, Int64(part.count)) == 0 else { return false }
            part.removeAll(keepingCapacity: true)
        }
        return true
    }
}

private final class ProcessIsolatedLink: IsolatedConnection {
    private let cpuSeconds: Int32
    private let blamesCrashes: Bool
    private let writer = DispatchQueue(label: "org.telegram.IsolatedProcess.writer", qos: .userInitiated)
    private let lock = NSLock()
    private var events: ((IsolatedConnectionEvent) -> Void)?
    private var process: isolated_process?
    private var cpuLimit = Int64.max

    init(cpuSeconds: Int32, blamesCrashes: Bool, events: @escaping (IsolatedConnectionEvent) -> Void) {
        self.cpuSeconds = cpuSeconds
        self.blamesCrashes = blamesCrashes
        self.events = events
        writer.suspend()
    }

    func run(_ program: String) {
        guard lock.withLock({ self.events != nil }) else { return writer.resume() }
        let process = isolated_process_launch(program, cpuSeconds)
        var culprit: UInt64 = 0
        if process.failure == 0 {
            let isWanted = lock.withLock { () -> Bool in
                self.process = process
                return self.events != nil
            }
            let watchdog = DispatchSource.makeTimerSource(queue: writer)
            watchdog.setEventHandler { [self] in if isolated_process_is_over_cpu(process, cpuLimit) != 0 { stop() } }
            watchdog.schedule(deadline: .now() + 1, repeating: 1)
            watchdog.resume()
            writer.resume()
            if isWanted { relay(process) }
            watchdog.cancel()
            stop()
            isolated_process_wait(process)
            if blamesCrashes { culprit = isolated_process_culprit(process) }
            writer.sync { lock.withLock { self.process = nil } }
            isolated_process_close(process)
        } else {
            writer.resume()
        }
        let events = lock.withLock { () -> ((IsolatedConnectionEvent) -> Void)? in
            defer { self.events = nil }
            return self.events
        }
        events?(culprit == 0 ? .closed : .crashed([culprit]))
    }

    private func relay(_ process: isolated_process) {
        var buffer = [UInt8](repeating: 0, count: isolated_process.transferBytes), isContained = false
        while true {
            let count = Int(isolated_process_read(process, &buffer, Int64(buffer.count)))
            guard count > 0 else { return }
            if !isContained { isContained = isolated_process_is_contained(process) != 0 }
            guard isContained, let events = lock.withLock({ self.events }) else { return }
            events(.received(Data(buffer[..<count])))
        }
    }

    func send(_ frame: Data) {
        writer.async { [self] in
            guard let process = lock.withLock({ self.process }) else { return }
            cpuLimit = isolated_process_allow_cpu(process, cpuSeconds)
            if !process.write(frame) { stop() }
        }
    }

    func terminate() {
        lock.withLock { events = nil }
        stop()
    }

    private func stop() { lock.withLock { process.map(isolated_process_kill) } }
}
#endif
