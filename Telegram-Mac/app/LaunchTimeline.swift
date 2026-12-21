#if DEBUG
import Cocoa
import TelegramCore
import SwiftSignalKit
import ApiCredentials

enum LaunchTimeline {
    static let markNotification = Notification.Name("LaunchTimeline.mark")

    @inline(__always)
    static func start() {
        #if DEBUG
        LaunchTimelineRecorder.shared.start()
        #endif
    }

    @inline(__always)
    static func mark(_ name: StaticString) {
        #if DEBUG
        LaunchTimelineRecorder.shared.mark("\(name)")
        #endif
    }

    static func observeNetwork(_ status: Signal<ConnectionStatus, NoError>) {
        #if DEBUG
        LaunchTimelineRecorder.shared.observeNetwork(status)
        #endif
    }

    @inline(__always)
    static func observe(window: NSWindow) {
        #if DEBUG
        LaunchTimelineRecorder.shared.observe(window: window)
        #endif
    }
}

#if DEBUG
final class LaunchTimelineRecorder {
    static var loggerReady = false
    static let shared = LaunchTimelineRecorder()

    private struct Entry {
        let name: String
        let ms: Double
        let main: Bool
    }

    private let lock = NSLock()
    private let processStart: Double
    private var entries: [Entry] = []
    private var finished = false
    private var rowsShown = false
    private var windowVisible = false
    private var frameObserver: CFRunLoopObserver?
    private weak var window: NSWindow?
    private var tokens: [NSObjectProtocol] = []

    private init() {
        self.processStart = LaunchTimelineRecorder.processStartTime() ?? LaunchTimelineRecorder.now()
    }

    static func now() -> Double {
        var tv = timeval()
        gettimeofday(&tv, nil)
        return Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000
    }

    static func processStartTime() -> Double? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else {
            return nil
        }
        let start = info.kp_proc.p_un.__p_starttime
        return Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
    }

    func start() {
        mark("main.entry")
        tokens.append(NotificationCenter.default.addObserver(forName: LaunchTimeline.markNotification, object: nil, queue: nil, using: { [weak self] notification in
            guard let self, let name = notification.object as? String else {
                return
            }
            self.mark(name)
            if name == "chatList.firstRows" {
                DispatchQueue.main.async {
                    self.rowsShown = true
                    self.scheduleFrameMark()
                }
            }
        }))
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
            self?.finish(reason: "timeout")
        }
    }

    private var networkDisposable: Disposable?

    func observeNetwork(_ status: Signal<ConnectionStatus, NoError>) {
        networkDisposable = status.start(next: { [weak self] value in
            Logger.shared.log("LaunchNetwork", "\(value)")
            switch value {
            case .waitingForNetwork:
                self?.mark("network.waitingForNetwork")
            case .connecting:
                self?.mark("network.connecting")
            case .updating:
                self?.mark("network.updating")
            case .online:
                self?.mark("network.online")
            }
        })
    }

    func observe(window: NSWindow) {
        self.window = window
        tokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main, using: { [weak self, weak window] _ in
            guard let self, let window, window.occlusionState.contains(.visible), !self.windowVisible else {
                return
            }
            self.windowVisible = true
            self.mark("window.visible")
            self.scheduleFrameMark()
        }))
        tokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main, using: { [weak self] _ in
            self?.mark("window.key")
        }))
    }

    func mark(_ name: String) {
        let ms = (LaunchTimelineRecorder.now() - processStart) * 1000
        let main = Thread.isMainThread
        lock.lock()
        defer { lock.unlock() }
        guard !finished, !entries.contains(where: { $0.name == name }) else {
            return
        }
        entries.append(Entry(name: name, ms: ms, main: main))
    }

    private func scheduleFrameMark() {
        guard rowsShown, windowVisible, frameObserver == nil else {
            return
        }
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max, { [weak self] _, _ in
            guard let self, let window = self.window, window.alphaValue > 0 else {
                return
            }
            self.mark("frame.committed")
            self.finish(reason: "frame")
        })
        frameObserver = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func finish(reason: String) {
        if let observer = frameObserver {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            frameObserver = nil
        }
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let entries = self.entries.sorted(by: { $0.ms < $1.ms })
        lock.unlock()
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
        }
        tokens.removeAll()

        var lines: [String] = []
        for entry in entries {
            lines.append(String(format: "%@ %.1f %@", entry.name, entry.ms, entry.main ? "main" : "bg"))
        }
        if LaunchTimelineRecorder.loggerReady {
            for line in lines {
                Logger.shared.log("LaunchTimeline", line)
            }
        }
        guard let container = ApiEnvironment.containerURL else {
            return
        }
        let header = "launch \(Date()) pid \(getpid()) start \(String(format: "%.3f", processStart)) end \(reason)\n"
        let text = header + lines.map { "  " + $0 }.joined(separator: "\n") + "\n"
        let url = container.appendingPathComponent("launch-timeline.log")
        DispatchQueue.global(qos: .utility).async {
            guard let data = text.data(using: .utf8) else {
                return
            }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                handle.closeFile()
            } else {
                try? data.write(to: url)
            }
        }
    }
}
#endif
#endif
