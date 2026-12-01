import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Darwin
import Foundation
import os

public enum DictationTapKind: String, CaseIterable, Sendable {
    case key
    case flags
    case hid

    var tracksShortcuts: Bool {
        self != .hid
    }
}

public enum DictationTapEvent: Equatable, Sendable {
    case listening
    case needsAccessibility
    case listenerFailed(DictationTapKind)
    case hidUnavailable
    case recreated(DictationTapKind)
    case stopped
}

public struct DictationTapSnapshot: Equatable, Sendable {
    public var bindings: [ShortcutBinding]
    public var cancel: ShortcutBinding?
    public var takesCancel: Bool
    public var recorderActive: Bool
    public var listenerRunning: Bool

    public init(bindings: [ShortcutBinding] = [], cancel: ShortcutBinding? = nil, takesCancel: Bool = false, recorderActive: Bool = false, listenerRunning: Bool = false) {
        self.bindings = bindings
        self.cancel = cancel
        self.takesCancel = takesCancel
        self.recorderActive = recorderActive
        self.listenerRunning = listenerRunning
    }
}

public final class DictationTrustFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    public init(_ value: Bool = false) {
        self.value = value
    }

    public var isTrusted: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

public struct DictationTapEnvironment {
    public var now: () -> UInt64
    public var flagsState: (CGEventSourceStateID) -> UInt64
    public var keyState: (CGEventSourceStateID, UInt16) -> Bool
    public var post: (CGEvent) -> Void
    public var isTrusted: () -> Bool
    public var processPath: (pid_t) -> String?
    public var helperDirectory: String?

    public init(now: @escaping () -> UInt64, flagsState: @escaping (CGEventSourceStateID) -> UInt64, keyState: @escaping (CGEventSourceStateID, UInt16) -> Bool, post: @escaping (CGEvent) -> Void, isTrusted: @escaping () -> Bool, processPath: @escaping (pid_t) -> String?, helperDirectory: String?) {
        self.now = now
        self.flagsState = flagsState
        self.keyState = keyState
        self.post = post
        self.isTrusted = isTrusted
        self.processPath = processPath
        self.helperDirectory = helperDirectory
    }

    public static func live(helperDirectory: String?, trust: DictationTrustFlag) -> DictationTapEnvironment {
        DictationTapEnvironment(
            now: DictationClock.now,
            flagsState: { CGEventSource.flagsState($0).rawValue },
            keyState: { CGEventSource.keyState($0, key: $1) },
            post: { $0.post(tap: .cghidEventTap) },
            isTrusted: { trust.isTrusted },
            processPath: DictationEventTap.processPath,
            helperDirectory: helperDirectory
        )
    }

    public var physicalKeyboard: DictationPhysicalKeyboard {
        let flagsState = flagsState
        let keyState = keyState
        return DictationPhysicalKeyboard(
            flags: { flagsState(.combinedSessionState) },
            keyDown: { keyState(.combinedSessionState, $0) && keyState(.hidSystemState, $0) }
        )
    }
}

final class DictationSwallowMemo {
    private let presses = OSAllocatedUnfairLock(initialState: [UInt16: Bool]())

    func decide(code: UInt16, down: Bool, flags: UInt64, snapshot: DictationTapSnapshot) -> Bool {
        presses.withLock { presses in
            guard down else {
                return presses.removeValue(forKey: code) ?? false
            }
            if let stored = presses[code] {
                return stored
            }
            let swallow = snapshot.listenerRunning
                && (snapshot.bindings.contains { $0.matchesKeyPress(code: code, flags: flags) }
                    || (snapshot.takesCancel && snapshot.cancel?.matchesKeyPress(code: code, flags: flags) == true))
            presses[code] = swallow
            return swallow
        }
    }

    func clear() {
        presses.withLock { $0.removeAll() }
    }
}

public final class DictationEventTap {
    public static let marker: Int64 = 0x0056_4f49_4345
    public static let testMarker: Int64 = 0x0054_4553_544b
    public static let testEventsAllowed = OSAllocatedUnfairLock(initialState: false)
    public static let chordBreakerKeyCode: UInt16 = 0x44
    public static let healthInterval: CFTimeInterval = 5
    public static let trustPollInterval: CFTimeInterval = 1

    final class Context {
        weak var tap: DictationEventTap?
        weak var generation: Generation?
        let kind: DictationTapKind

        init(kind: DictationTapKind) {
            self.kind = kind
        }
    }

    final class Generation {
        let contexts: [DictationTapKind: Context]
        var stopped = false
        var runLoop: CFRunLoop?
        var ports: [DictationTapKind: CFMachPort] = [:]
        var sources: [DictationTapKind: CFRunLoopSource] = [:]
        var failing = Set<DictationTapKind>()
        var healthTimer: CFRunLoopTimer?
        var trustTimer: CFRunLoopTimer?
        var activity: NSObjectProtocol?

        init(tap: DictationEventTap) {
            var contexts: [DictationTapKind: Context] = [:]
            for kind in DictationTapKind.allCases {
                contexts[kind] = Context(kind: kind)
            }
            self.contexts = contexts
            for context in contexts.values {
                context.tap = tap
                context.generation = self
            }
        }
    }

    private static let callback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }
        let context = Unmanaged<Context>.fromOpaque(userInfo).takeUnretainedValue()
        guard let tap = context.tap else {
            return Unmanaged.passUnretained(event)
        }
        return autoreleasepool {
            tap.handle(kind: context.kind, type: type, event: event, generation: context.generation)
        }
    }

    public let environment: DictationTapEnvironment
    public var onEvent: ((DictationTapEvent) -> Void)?
    let memo = DictationSwallowMemo()
    private let enqueue: (DictationInput, UInt64) -> Void
    private let state = OSAllocatedUnfairLock(initialState: DictationTapSnapshot())
    private let revision = OSAllocatedUnfairLock(initialState: UInt64(0))
    private let agents = OSAllocatedUnfairLock(initialState: [pid_t: Bool]())
    private let control = NSLock()
    private var current: Generation?

    public init(environment: DictationTapEnvironment, enqueue: @escaping (DictationInput, UInt64) -> Void) {
        self.environment = environment
        self.enqueue = enqueue
    }

    public var snapshot: DictationTapSnapshot {
        state.withLock { $0 }
    }

    public func update(_ change: (inout DictationTapSnapshot) -> Void) {
        state.withLock { change(&$0) }
    }

    public var inputRevision: UInt64 {
        revision.withLock { $0 }
    }

    public static var secureEventInputEnabled: Bool {
        IsSecureEventInputEnabled()
    }

    public static func processPath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else {
            return nil
        }
        return String(cString: buffer)
    }

    public static func chordBreakerEvents(flags: UInt64) -> [CGEvent] {
        [true, false].compactMap { down in
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(chordBreakerKeyCode), keyDown: down) else {
                return nil
            }
            event.flags = CGEventFlags(rawValue: flags)
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            return event
        }
    }

    func handle(kind: DictationTapKind, type: CGEventType, event: CGEvent, generation: Generation? = nil) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let generation {
                reenableAll(generation)
            }
            if kind.tracksShortcuts {
                memo.clear()
                enqueue(.tapDisabled, environment.now())
            }
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.marker {
            let breaker = kind == .key && (type == .keyDown || type == .keyUp) && Self.keyCode(event) == Self.chordBreakerKeyCode
            return breaker ? nil : pass
        }
        let testEvent = event.getIntegerValueField(.eventSourceUserData) == Self.testMarker
        if testEvent, !Self.testEventsAllowed.withLock({ $0 }) {
            return pass
        }
        if !testEvent, isAgentEvent(event) {
            return pass
        }
        let snapshot = snapshot
        if snapshot.recorderActive {
            memo.clear()
            return pass
        }
        let flags = event.flags.rawValue
        switch kind {
        case .hid:
            let code = Self.keyCode(event)
            guard type == .keyDown, Self.isChordEvidence(code: code, flags: flags, bindings: snapshot.bindings) else {
                return pass
            }
            enqueue(.physicalKeyDown(code: code), DictationClock.hidInstant(raw: event.timestamp, now: environment.now()).at)
            return pass
        case .flags:
            switch type {
            case .flagsChanged:
                enqueue(.flags(flags), event.timestamp)
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                bumpRevision()
                enqueue(.mouseDown, event.timestamp)
            default:
                break
            }
            return pass
        case .key:
            guard type == .keyDown || type == .keyUp else {
                return pass
            }
            let code = Self.keyCode(event)
            let down = type == .keyDown
            enqueue(.key(code: code, down: down, flags: flags), event.timestamp)
            let swallow = memo.decide(code: code, down: down, flags: flags, snapshot: snapshot)
            if down && !swallow {
                bumpRevision()
            }
            return swallow ? nil : pass
        }
    }

    static func keyCode(_ event: CGEvent) -> UInt16 {
        UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
    }

    static func isChordEvidence(code: UInt16, flags: UInt64, bindings: [ShortcutBinding]) -> Bool {
        code != ShortcutKeys.escape
            && !bindings.contains { $0.modifiers.fn && code == DictationGesture.globeKeyCode && $0.keyCode != code }
            && !bindings.contains { $0.matchesKeyPress(code: code, flags: flags) }
    }

    private func bumpRevision() {
        revision.withLock { $0 &+= 1 }
    }

    public func noteAppActivation() {
        bumpRevision()
    }

    private func isAgentEvent(_ event: CGEvent) -> Bool {
        guard let directory = environment.helperDirectory else {
            return false
        }
        let pid = pid_t(truncatingIfNeeded: event.getIntegerValueField(.eventSourceUnixProcessID))
        guard pid > 0 else {
            return false
        }
        if let known = agents.withLock({ $0[pid] }) {
            return known
        }
        let inside = environment.processPath(pid).map { $0.hasPrefix(directory.hasSuffix("/") ? directory : directory + "/") } ?? false
        agents.withLock { cache in
            if cache.count > 256 {
                cache.removeAll()
            }
            cache[pid] = inside
        }
        return inside
    }

    public var isStarted: Bool {
        control.withLock { current != nil }
    }

    public func start() {
        control.lock()
        guard current == nil else {
            control.unlock()
            return
        }
        let generation = Generation(tap: self)
        current = generation
        control.unlock()
        update { $0.listenerRunning = true }
        let thread = Thread { [weak self] in
            self?.run(generation)
        }
        thread.name = "Dictator dictation taps"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    public func stop() {
        update { $0.listenerRunning = false }
        memo.clear()
        control.lock()
        let generation = current
        current = nil
        generation?.stopped = true
        let running = generation?.runLoop
        control.unlock()
        guard let running else {
            return
        }
        CFRunLoopPerformBlock(running, CFRunLoopMode.commonModes.rawValue) {
            CFRunLoopStop(CFRunLoopGetCurrent())
        }
        CFRunLoopWakeUp(running)
    }

    private func emit(_ event: DictationTapEvent, from generation: Generation) {
        let live = control.withLock { current === generation || (current == nil && event == .stopped) }
        if live {
            onEvent?(event)
        }
    }

    private func run(_ generation: Generation) {
        control.lock()
        if generation.stopped {
            control.unlock()
            return
        }
        let runLoop = CFRunLoopGetCurrent()
        generation.runLoop = runLoop
        control.unlock()
        installTaps(generation)
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + Self.healthInterval, Self.healthInterval, 0, 0) { [weak self, weak generation] _ in
            guard let generation else {
                return
            }
            autoreleasepool { self?.checkHealth(generation) }
        }
        CFRunLoopTimerSetTolerance(timer, Self.healthInterval / 5)
        generation.healthTimer = timer
        CFRunLoopAddTimer(runLoop, timer, .commonModes)
        CFRunLoopRun()
        teardown(generation)
        control.withLock { generation.runLoop = nil }
    }

    private func installTaps(_ generation: Generation) {
        let key = attach(.key, generation)
        let flags = attach(.flags, generation)
        if key && flags {
            memo.clear()
            if !attach(.hid, generation) {
                generation.failing.insert(.hid)
                emit(.hidUnavailable, from: generation)
            }
            beginActivity(generation)
            emit(.listening, from: generation)
            return
        }
        for kind in DictationTapKind.allCases {
            detach(kind, generation)
        }
        if environment.isTrusted() {
            generation.failing.formUnion([.key, .flags])
            emit(.listenerFailed(key ? .flags : .key), from: generation)
        } else {
            emit(.needsAccessibility, from: generation)
            scheduleTrustPoll(generation)
        }
    }

    private func scheduleTrustPoll(_ generation: Generation) {
        guard generation.trustTimer == nil, let runLoop = generation.runLoop else {
            return
        }
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + Self.trustPollInterval, Self.trustPollInterval, 0, 0) { [weak self, weak generation] _ in
            autoreleasepool {
                guard let self, let generation, self.environment.isTrusted() else {
                    return
                }
                if let timer = generation.trustTimer {
                    CFRunLoopTimerInvalidate(timer)
                }
                generation.trustTimer = nil
                self.installTaps(generation)
            }
        }
        generation.trustTimer = timer
        CFRunLoopAddTimer(runLoop, timer, .commonModes)
    }

    private func mask(_ types: [CGEventType]) -> CGEventMask {
        types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
    }

    @discardableResult
    private func attach(_ kind: DictationTapKind, _ generation: Generation) -> Bool {
        guard let runLoop = generation.runLoop, let context = generation.contexts[kind] else {
            return false
        }
        let location: CGEventTapLocation
        let options: CGEventTapOptions
        let events: CGEventMask
        switch kind {
        case .key:
            location = .cgAnnotatedSessionEventTap
            options = .defaultTap
            events = mask([.keyDown, .keyUp])
        case .flags:
            location = .cgAnnotatedSessionEventTap
            options = .listenOnly
            events = mask([.flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown])
        case .hid:
            location = .cghidEventTap
            options = .listenOnly
            events = mask([.keyDown])
        }
        guard let port = CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: options, eventsOfInterest: events, callback: Self.callback, userInfo: Unmanaged.passUnretained(context).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            return false
        }
        CFRunLoopAddSource(runLoop, source, .commonModes)
        generation.ports[kind] = port
        generation.sources[kind] = source
        return true
    }

    @discardableResult
    private func detach(_ kind: DictationTapKind, _ generation: Generation) -> Bool {
        guard let port = generation.ports.removeValue(forKey: kind) else {
            return false
        }
        CGEvent.tapEnable(tap: port, enable: false)
        if let source = generation.sources.removeValue(forKey: kind), let runLoop = generation.runLoop {
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
        }
        CFMachPortInvalidate(port)
        return true
    }

    private func reenableAll(_ generation: Generation) {
        for port in generation.ports.values {
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }

    func checkHealth(_ generation: Generation) {
        guard generation.trustTimer == nil, generation.ports[.key] != nil || generation.ports[.flags] != nil || !generation.failing.isEmpty else {
            return
        }
        guard environment.isTrusted() else {
            let attached = generation.ports[.key] != nil || generation.ports[.flags] != nil
            for kind in DictationTapKind.allCases {
                detach(kind, generation)
            }
            generation.failing.removeAll()
            endActivity(generation)
            if attached {
                memo.clear()
                enqueue(.tapDisabled, environment.now())
            }
            emit(.needsAccessibility, from: generation)
            scheduleTrustPoll(generation)
            return
        }
        var interrupted = false
        for kind in DictationTapKind.allCases {
            let recreate: Bool
            if let port = generation.ports[kind] {
                if !CFMachPortIsValid(port) {
                    recreate = true
                } else if !CGEvent.tapIsEnabled(tap: port) {
                    CGEvent.tapEnable(tap: port, enable: true)
                    interrupted = interrupted || kind.tracksShortcuts
                    recreate = !CGEvent.tapIsEnabled(tap: port)
                } else {
                    recreate = false
                }
            } else {
                recreate = true
            }
            guard recreate else {
                continue
            }
            let wasAttached = detach(kind, generation)
            if attach(kind, generation) {
                if wasAttached || generation.failing.contains(kind) {
                    emit(.recreated(kind), from: generation)
                }
                generation.failing.remove(kind)
            } else if !generation.failing.contains(kind) {
                generation.failing.insert(kind)
                emit(kind.tracksShortcuts ? .listenerFailed(kind) : .hidUnavailable, from: generation)
            }
            interrupted = interrupted || (wasAttached && kind.tracksShortcuts)
        }
        if generation.ports[.key] != nil && generation.ports[.flags] != nil {
            beginActivity(generation)
        }
        if interrupted {
            memo.clear()
            enqueue(.tapDisabled, environment.now())
        }
    }

    private func beginActivity(_ generation: Generation) {
        guard generation.activity == nil else {
            return
        }
        generation.activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Dictator listens for its dictation shortcut")
    }

    private func endActivity(_ generation: Generation) {
        if let activity = generation.activity {
            ProcessInfo.processInfo.endActivity(activity)
        }
        generation.activity = nil
    }

    private func teardown(_ generation: Generation) {
        for kind in DictationTapKind.allCases {
            detach(kind, generation)
        }
        generation.failing.removeAll()
        if let timer = generation.healthTimer {
            CFRunLoopTimerInvalidate(timer)
        }
        if let timer = generation.trustTimer {
            CFRunLoopTimerInvalidate(timer)
        }
        generation.healthTimer = nil
        generation.trustTimer = nil
        endActivity(generation)
        emit(.stopped, from: generation)
    }
}

public final class DictationShortcutListener {
    public static let stalePollInterval = 50 * DictationClock.millisecond

    public let queue = DispatchQueue(label: "org.telegram.agent-harness.dictation.gesture", qos: .userInteractive)
    public let environment: DictationTapEnvironment
    public private(set) var tap: DictationEventTap!
    private var gesture: DictationGesture
    private let onAction: (DictationGestureAction, UInt64) -> Void
    private var scheduledChordBreak: UInt64?
    private var pollScheduled = false

    public init(configuration: DictationGesture.Configuration, environment: DictationTapEnvironment, triggerHeld: Bool = false, onAction: @escaping (DictationGestureAction, UInt64) -> Void) {
        self.environment = environment
        self.onAction = onAction
        self.gesture = DictationGesture(configuration: configuration, triggerHeld: triggerHeld, physical: environment.physicalKeyboard)
        let queue = queue
        tap = DictationEventTap(environment: environment) { [weak self] input, at in
            queue.async {
                self?.receive(input, at: at)
            }
        }
        publish()
    }

    public func start() {
        tap.start()
    }

    public func stop() {
        tap.stop()
        queue.async { [weak self] in
            guard let self, let action = self.gesture.suspend(at: self.environment.now()) else {
                return
            }
            self.onAction(action, self.environment.now())
        }
    }

    public func apply(_ configuration: DictationGesture.Configuration) {
        queue.async { [weak self] in
            self?.gesture.apply(configuration)
            self?.publish()
        }
    }

    public func setRecorderActive(_ active: Bool) {
        tap.update { $0.recorderActive = active }
        queue.async { [weak self] in
            guard let self else {
                return
            }
            let now = self.environment.now()
            if active {
                if let action = self.gesture.suspend(at: now) {
                    self.onAction(action, now)
                }
            } else {
                let flags = self.environment.flagsState(.hidSystemState)
                let keyDown = self.gesture.configuration.binding.keyCode.map { self.environment.keyState(.hidSystemState, $0) } ?? false
                self.gesture.waitForRelease(at: now, flags: flags, bindingKeyDown: keyDown)
            }
            self.publish()
        }
    }

    public func lock() {
        queue.async { [weak self] in
            guard let self, self.gesture.lock() else {
                return
            }
            self.onAction(.start, self.environment.now())
            self.publish()
        }
    }

    public func stopRecording() {
        queue.async { [weak self] in
            guard let self, self.gesture.stopRecording() else {
                return
            }
            self.publish()
            self.scheduleStaleKeyPoll()
        }
    }

    public func inject(_ inputs: [DictationInput], at: UInt64) {
        queue.async { [weak self] in
            for input in inputs {
                self?.receive(input, at: at)
            }
        }
    }

    func receive(_ input: DictationInput, at: UInt64) {
        dispatchPrecondition(condition: .onQueue(queue))
        if let action = gesture.process(input, at: at) {
            onAction(action, at)
        }
        publish()
        scheduleChordBreak()
        scheduleStaleKeyPoll()
    }

    private func publish() {
        let configuration = gesture.configuration
        let takesCancel = configuration.mode.toggle && gesture.isRecording
        tap?.update { snapshot in
            snapshot.bindings = [configuration.binding]
            snapshot.cancel = configuration.cancel
            snapshot.takesCancel = takesCancel
        }
    }

    private func scheduleChordBreak() {
        guard let due = gesture.chordBreakDeadline, due != scheduledChordBreak else {
            return
        }
        scheduledChordBreak = due
        queue.asyncAfter(deadline: DictationClock.dispatchTime(due)) { [weak self] in
            self?.fireChordBreak()
        }
    }

    private func fireChordBreak() {
        scheduledChordBreak = nil
        guard gesture.takeChordBreak(at: environment.now()) else {
            scheduleChordBreak()
            return
        }
        let flags = environment.flagsState(.hidSystemState)
        guard gesture.chordBreakApplies(physicalFlags: flags) else {
            return
        }
        for event in DictationEventTap.chordBreakerEvents(flags: flags) {
            environment.post(event)
        }
    }

    private func scheduleStaleKeyPoll() {
        guard gesture.needsStaleKeyPoll, !pollScheduled else {
            return
        }
        pollScheduled = true
        queue.asyncAfter(deadline: DictationClock.dispatchTime(environment.now() + Self.stalePollInterval)) { [weak self] in
            self?.pollStaleKeys()
        }
    }

    private func pollStaleKeys() {
        pollScheduled = false
        let environment = environment
        let physical = environment.physicalKeyboard
        gesture.recoverStaleKeys(now: environment.now, flags: physical.flags, keyDown: physical.keyDown)
        publish()
        scheduleStaleKeyPoll()
    }
}
