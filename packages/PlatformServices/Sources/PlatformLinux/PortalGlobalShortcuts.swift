import Foundation
import PlatformServices

public struct PortalShortcut: Equatable {
    public let id: String
    public let description: String
    public let preferredTrigger: String?

    public init?(id: String, description: String, preferredTrigger: String?) {
        guard !id.isEmpty, ![id, description, preferredTrigger ?? ""].contains(where: { $0.contains("\0") }) else { return nil }
        self.id = id
        self.description = description
        self.preferredTrigger = preferredTrigger
    }
}

public struct PortalBoundShortcut: Equatable {
    public let id: String
    public let triggerDescription: String?

    public init(id: String, triggerDescription: String?) {
        self.id = id
        self.triggerDescription = triggerDescription
    }

    var trigger: String? {
        let visible = String(String.UnicodeScalarView((triggerDescription ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        let text = visible.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : String(text.unicodeScalars.prefix(100))
    }
}

public struct PortalShortcutResponse: Equatable {
    public let code: UInt32
    public let session: String?
    public let shortcuts: [PortalBoundShortcut]?

    public init(code: UInt32, session: String? = nil, shortcuts: [PortalBoundShortcut]? = nil) {
        self.code = code
        self.session = session
        self.shortcuts = shortcuts
    }
}

public enum PortalShortcutSignal: Equatable {
    case activated(session: String, id: String)
    case deactivated(session: String, id: String)
    case changed(session: String, shortcuts: [PortalBoundShortcut])
    case closed(session: String)
    case serviceLost
}

public protocol PortalGlobalShortcutsBus: AnyObject {
    var uniqueName: String { get }
    func createSession(token: String, sessionToken: String, reply: @escaping (_ handle: String?) -> Void)
    func bind(session: String, shortcut: PortalShortcut, parent: String, token: String, reply: @escaping (_ handle: String?) -> Void)
    func onResponse(handle: String, _ handler: @escaping (PortalShortcutResponse) -> Void) -> PlatformObservation
    func onSignal(_ handler: @escaping (PortalShortcutSignal) -> Void) -> PlatformObservation
    func close(request: String)
    func close(session: String)
}

public enum PortalShortcutError: Error, Equatable {
    case unsupported
    case denied
    case unavailable
}

public enum PortalShortcutEvent: Equatable {
    case bound(trigger: String?)
    case pressed
    case released(isCancelled: Bool)
    case failed(PortalShortcutError)
}

public final class PortalGlobalShortcuts {
    public typealias Schedule = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation

    public static let timeout: TimeInterval = 30
    public static let restartDelay: TimeInterval = 1
    public static let restarts = 3

    private let bus: PortalGlobalShortcutsBus
    private let sessionEvents: DesktopSessionEvents
    private let schedule: Schedule
    private let deliver: (@escaping () -> Void) -> Void

    public init(bus: PortalGlobalShortcutsBus, sessionEvents: DesktopSessionEvents, schedule: @escaping Schedule = PortalLocation.scheduleOnBackgroundQueue, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.bus = bus
        self.sessionEvents = sessionEvents
        self.schedule = schedule
        self.deliver = deliver
    }

    public func bind(_ shortcut: PortalShortcut, parent: PortalParentWindow? = nil, handler: @escaping (PortalShortcutEvent) -> Void) -> PlatformObservation {
        let binding = PortalShortcutBinding(bus: bus, schedule: schedule, deliver: deliver, sessionEvents: sessionEvents, shortcut: shortcut, parent: parent?.portalIdentifier ?? "", handler: handler)
        binding.start()
        return PlatformBlockObservation { binding.cancel() }
    }
}

private final class PortalShortcutBinding {
    private enum Phase {
        case creating, binding, bound
    }

    private struct Attempt {
        let session: String
        var phase = Phase.creating
        var request: String
        var timer: PlatformObservation?
        var observations: [PlatformObservation] = []
    }

    private let bus: PortalGlobalShortcutsBus
    private let schedule: PortalGlobalShortcuts.Schedule
    private let deliver: (@escaping () -> Void) -> Void
    private let sessionEvents: DesktopSessionEvents
    private let shortcut: PortalShortcut
    private let parent: String
    private let lock = NSLock()
    private var handler: ((PortalShortcutEvent) -> Void)?
    private var events: [(PortalShortcutEvent, UInt64?)] = []
    private var inputAtPressDelivery: UInt64?
    private var attempt: Attempt?
    private var isFinished = false
    private var heldInputSession: UInt64?
    private var interrupted: Bool { heldInputSession != sessionEvents.activeInputSession }
    private var remainingRestarts = PortalGlobalShortcuts.restarts
    private var restart: PlatformObservation?
    private var interruptions: [PlatformObservation] = []

    init(bus: PortalGlobalShortcutsBus, schedule: @escaping PortalGlobalShortcuts.Schedule, deliver: @escaping (@escaping () -> Void) -> Void, sessionEvents: DesktopSessionEvents, shortcut: PortalShortcut, parent: String, handler: @escaping (PortalShortcutEvent) -> Void) {
        self.bus = bus
        self.schedule = schedule
        self.deliver = deliver
        self.sessionEvents = sessionEvents
        self.shortcut = shortcut
        self.parent = parent
        self.handler = handler
    }

    func start() {
        interruptions = [.willSleep, .screensDidSleep, .sessionDidResignActive].map {
            sessionEvents.observe($0) { [weak self] in
                self?.emit { if $0.interrupted { $0.release(isCancelled: true) } }
            }
        }
        open()
    }

    func cancel() {
        lock.withLock {
            handler = nil
            events = []
        }
        finish(nil)
    }

    private func open() {
        let token = PortalFileChooserRequest.makeToken(), sessionToken = PortalFileChooserRequest.makeToken()
        let request = PortalFileChooserRequest.handlePath(sender: bus.uniqueName, token: token)
        let session = PortalFileChooserRequest.handlePath(sender: bus.uniqueName, token: sessionToken).replacingOccurrences(of: "/desktop/request/", with: "/desktop/session/")
        let isOpen: Bool = lock.withLock {
            guard !isFinished else { return false }
            attempt = Attempt(session: session, request: request)
            return true
        }
        guard isOpen else { return }
        keep(bus.onSignal { [weak self] in self?.receive($0, session: session) }, session: session)
        call(.creating, session: session, request: request) { reply in
            bus.createSession(token: token, sessionToken: sessionToken, reply: reply)
        }
    }

    private func call(_ phase: Phase, session: String, request: String, _ send: (@escaping (String?) -> Void) -> Void) {
        keep(bus.onResponse(handle: request) { [weak self] in self?.answered($0, session: session, phase: phase) }, session: session)
        let timer = schedule(PortalGlobalShortcuts.timeout) { [weak self] in
            self?.fail(.unavailable, session: session, phase: phase)
        }
        let isOpen: Bool = lock.withLock {
            guard attempt?.session == session, attempt?.phase == phase else { return false }
            attempt?.timer = timer
            return true
        }
        guard isOpen else { return timer.cancel() }
        send { [weak self, bus] handle in
            guard let self = self, self.isWaiting(session: session, phase: phase) else {
                if self?.isOpen(session: session) != true {
                    bus.close(request: request)
                    bus.close(session: session)
                }
                return
            }
            guard handle == request else {
                return self.fail(handle == nil && phase == .creating ? .unsupported : .unavailable, session: session, phase: phase)
            }
            if phase == .binding { self.stopTimer(session: session, phase: phase) }
        }
    }

    private func answered(_ response: PortalShortcutResponse, session: String, phase: Phase) {
        guard response.code == 0 else {
            return fail(response.code == 1 ? .denied : .unavailable, session: session, phase: phase)
        }
        switch phase {
        case .creating: created(response, session: session)
        case .binding: bound(response, session: session)
        case .bound: break
        }
    }

    private func created(_ response: PortalShortcutResponse, session: String) {
        guard response.session == session else { return fail(.unavailable, session: session, phase: .creating) }
        let token = PortalFileChooserRequest.makeToken()
        let request = PortalFileChooserRequest.handlePath(sender: bus.uniqueName, token: token)
        guard advance(from: .creating, to: .binding, session: session, request: request) else { return }
        call(.binding, session: session, request: request) { reply in
            bus.bind(session: session, shortcut: shortcut, parent: parent, token: token, reply: reply)
        }
    }

    private func bound(_ response: PortalShortcutResponse, session: String) {
        let own = response.shortcuts?.filter { $0.id == shortcut.id }
        guard let own = own, own.count <= 1 else { return fail(.unavailable, session: session, phase: .binding) }
        guard let result = own.first else { return fail(.denied, session: session, phase: .binding) }
        advance(from: .binding, to: .bound, session: session, request: "", event: .bound(trigger: result.trigger))
    }

    @discardableResult
    private func advance(from phase: Phase, to next: Phase, session: String, request: String, event: PortalShortcutEvent? = nil) -> Bool {
        var timer: PlatformObservation?
        var isCurrent = false
        emit {
            guard $0.attempt?.session == session, $0.attempt?.phase == phase else { return }
            isCurrent = true
            timer = $0.attempt?.timer
            $0.attempt?.timer = nil
            $0.attempt?.phase = next
            $0.attempt?.request = request
            if let event = event { $0.events.append((event, nil)) }
        }
        timer?.cancel()
        return isCurrent
    }

    private func receive(_ signal: PortalShortcutSignal, session: String) {
        switch signal {
        case .activated(session, shortcut.id):
            emit {
                guard $0.isBound(session), let input = $0.sessionEvents.activeInputSession, $0.heldInputSession != input else { return }
                $0.release(isCancelled: true)
                $0.heldInputSession = input
                $0.events.append((.pressed, input))
            }
        case .deactivated(session, shortcut.id):
            emit { if $0.isBound(session) { $0.release(isCancelled: $0.interrupted) } }
        case let .changed(session: changed, shortcuts) where changed == session:
            let own = shortcuts.filter { $0.id == shortcut.id }
            guard own.count == 1 else { return }
            emit {
                guard $0.isBound(session) else { return }
                $0.release(isCancelled: true)
                $0.events.append((.bound(trigger: own[0].trigger), nil))
            }
        case .closed(session): fail(.unavailable, session: session)
        case .serviceLost: lose(session: session)
        default: break
        }
    }

    private func lose(session: String) {
        var ended: Attempt?
        emit {
            guard $0.isBound(session), $0.remainingRestarts > 0 else { return }
            $0.remainingRestarts -= 1
            $0.release(isCancelled: true)
            ended = $0.attempt
            $0.attempt = nil
        }
        guard let ended = ended else { return fail(.unavailable, session: session) }
        ended.observations.forEach { $0.cancel() }
        let restart = schedule(PortalGlobalShortcuts.restartDelay) { [weak self] in self?.open() }
        let isOpen: Bool = lock.withLock {
            if !isFinished { self.restart = restart }
            return !isFinished
        }
        if !isOpen { restart.cancel() }
    }

    private func fail(_ error: PortalShortcutError, session: String, phase: Phase? = nil) {
        finish(error) { $0.attempt?.session == session && (phase == nil || $0.attempt?.phase == phase) }
    }

    private func finish(_ error: PortalShortcutError?, when isCurrent: (PortalShortcutBinding) -> Bool = { _ in true }) {
        var ended: Attempt?
        var observations: [PlatformObservation] = []
        emit {
            guard !$0.isFinished, isCurrent($0) else { return }
            $0.isFinished = true
            $0.release(isCancelled: true)
            if let error = error { $0.events.append((.failed(error), nil)) }
            ended = $0.attempt
            observations = $0.interruptions + [$0.restart, ended?.timer].compactMap { $0 } + (ended?.observations ?? [])
            ($0.attempt, $0.restart, $0.interruptions) = (nil, nil, [])
        }
        observations.forEach { $0.cancel() }
        guard let ended = ended else { return }
        if ended.phase != .bound { bus.close(request: ended.request) }
        bus.close(session: ended.session)
    }

    private func release(isCancelled: Bool) {
        guard let input = heldInputSession else { return }
        heldInputSession = nil
        events.append((.released(isCancelled: isCancelled), input))
    }

    private func isBound(_ session: String) -> Bool {
        attempt?.session == session && attempt?.phase == .bound
    }

    private func isOpen(session: String) -> Bool {
        lock.withLock { attempt?.session == session }
    }

    private func isWaiting(session: String, phase: Phase) -> Bool {
        lock.withLock { attempt?.session == session && attempt?.phase == phase }
    }

    private func stopTimer(session: String, phase: Phase) {
        let timer: PlatformObservation? = lock.withLock {
            guard attempt?.session == session, attempt?.phase == phase else { return nil }
            defer { attempt?.timer = nil }
            return attempt?.timer
        }
        timer?.cancel()
    }

    private func keep(_ observation: PlatformObservation, session: String) {
        let isOpen: Bool = lock.withLock {
            guard attempt?.session == session else { return false }
            attempt?.observations.append(observation)
            return true
        }
        if !isOpen { observation.cancel() }
    }

    private func emit(_ change: (PortalShortcutBinding) -> Void) {
        let count: Int = lock.withLock {
            let previous = events.count
            change(self)
            if handler == nil { events = [] }
            return max(0, events.count - previous)
        }
        for _ in 0 ..< count { deliver { [self] in deliverNext() } }
    }

    private func deliverNext() {
        let next: (handler: ((PortalShortcutEvent) -> Void)?, event: PortalShortcutEvent)? = lock.withLock {
            guard !events.isEmpty else { return nil }
            defer { if isFinished && events.isEmpty { handler = nil } }
            let (event, input) = events.removeFirst()
            if event == .pressed { inputAtPressDelivery = sessionEvents.activeInputSession }
            guard input == nil || input == inputAtPressDelivery else { return nil }
            return (handler, event)
        }
        if let next = next { next.handler?(next.event) }
    }
}
