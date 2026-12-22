import Foundation
import PlatformServices

public struct PortalLocationUpdate: Equatable {
    public let latitude: Double?
    public let longitude: Double?
    public let altitude: Double?
    public let accuracy: Double?
    public let speed: Double?
    public let heading: Double?
    public let seconds: UInt64?
    public let microseconds: UInt64?

    public init(latitude: Double?, longitude: Double?, altitude: Double? = nil, accuracy: Double?, speed: Double? = nil, heading: Double? = nil, seconds: UInt64? = nil, microseconds: UInt64? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.accuracy = accuracy
        self.speed = speed
        self.heading = heading
        self.seconds = seconds
        self.microseconds = microseconds
    }

    func fix(receivedAt received: Date) -> PlatformLocationFix? {
        guard let latitude = latitude, let longitude = longitude, let accuracy = accuracy else { return nil }
        let known = altitude.flatMap { $0 == -Double.greatestFiniteMagnitude ? nil : $0 }
        let date = seconds.map { Date(timeIntervalSince1970: Double($0) + Double(min(microseconds ?? 0, 999_999)) / 1_000_000) }
        return PlatformLocationFix(latitude: latitude, longitude: longitude, accuracy: accuracy, altitude: known, course: heading, speed: speed,
                                   date: date.map { min($0, received) } ?? received)
    }
}

public protocol PortalLocationBus: AnyObject {
    var uniqueName: String { get }
    func createSession(token: String, accuracy: UInt32, reply: @escaping (_ session: String?) -> Void)
    func start(session: String, token: String, reply: @escaping (_ handle: String?) -> Void)
    func onResponse(handle: String, _ handler: @escaping (_ code: UInt32) -> Void) -> PlatformObservation
    func onLocation(session: String, _ handler: @escaping (PortalLocationUpdate) -> Void) -> PlatformObservation
    func onSessionClosed(session: String, _ handler: @escaping () -> Void) -> PlatformObservation
    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation
    func close(session: String)
}

public final class PortalLocation: PlatformLocation {
    public typealias Schedule = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation

    public static let timeout: TimeInterval = 30

    private let bus: PortalLocationBus
    private let schedule: Schedule
    private let deliver: (@escaping () -> Void) -> Void

    public init(bus: PortalLocationBus, schedule: @escaping Schedule = PortalLocation.scheduleOnBackgroundQueue, deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.bus = bus
        self.schedule = schedule
        self.deliver = deliver
    }

    public static func scheduleOnBackgroundQueue(_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation {
        let work = DispatchWorkItem(block: action)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
        return PlatformBlockObservation { work.cancel() }
    }

    public func requestFix(accuracy: PlatformLocationAccuracy, completion: @escaping (Result<PlatformLocationFix, PlatformLocationError>) -> Void) -> PlatformObservation {
        let request = PortalLocationRequest(bus: bus, schedule: schedule, deliver: deliver, completion: completion)
        request.start(accuracy: accuracy)
        return PlatformBlockObservation { request.cancel() }
    }
}

private final class PortalLocationRequest {
    private enum Call {
        case createSession
        case start
    }

    private let bus: PortalLocationBus
    private let schedule: PortalLocation.Schedule
    private let deliver: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var completion: ((Result<PlatformLocationFix, PlatformLocationError>) -> Void)?
    private var isFinished = false
    private var observations: [PlatformObservation] = []
    private var session: String?
    private var response: (handle: String, observation: PlatformObservation)?
    private var pendingCall: (kind: Call, timer: PlatformObservation?)?

    init(bus: PortalLocationBus, schedule: @escaping PortalLocation.Schedule, deliver: @escaping (@escaping () -> Void) -> Void, completion: @escaping (Result<PlatformLocationFix, PlatformLocationError>) -> Void) {
        self.bus = bus
        self.schedule = schedule
        self.deliver = deliver
        self.completion = completion
    }

    func start(accuracy: PlatformLocationAccuracy) {
        keep(bus.onServiceLoss { [weak self] in self?.finish(.failure(.unavailable)) })
        guard beginCall(.createSession) else { return }
        bus.createSession(token: Self.makeToken(), accuracy: Self.level(accuracy)) { [weak self, weak bus] handle in
            if let self {
                self.opened(handle)
            } else if let handle {
                bus?.close(session: handle)
            }
        }
    }

    func cancel() {
        lock.withLock { completion = nil }
        end()
    }

    private func opened(_ handle: String?) {
        completeCall(.createSession)
        guard let handle = handle else { return finish(.failure(.disabled)) }
        let isOpen: Bool = lock.withLock {
            if !isFinished { session = handle }
            return !isFinished
        }
        guard isOpen else { return bus.close(session: handle) }
        keep(bus.onSessionClosed(session: handle) { [weak self] in self?.finish(.failure(.unavailable)) })
        keep(bus.onLocation(session: handle) { [weak self] update in
            if let fix = update.fix(receivedAt: Date()) { self?.finish(.success(fix)) }
        })
        let token = Self.makeToken()
        listen(PortalFileChooserRequest.handlePath(sender: bus.uniqueName, token: token))
        guard beginCall(.start) else { return }
        bus.start(session: handle, token: token) { [weak self] in self?.started($0) }
    }

    private func started(_ handle: String?) {
        completeCall(.start)
        guard let handle = handle else { return finish(.failure(.unavailable)) }
        if lock.withLock({ !isFinished && response?.handle != handle }) { listen(handle) }
    }

    private func beginCall(_ call: Call) -> Bool {
        let isOpen = lock.withLock {
            guard !isFinished else { return false }
            pendingCall = (call, nil)
            return true
        }
        guard isOpen else { return false }
        let timer = schedule(PortalLocation.timeout) { [weak self] in
            self?.finish(.failure(.unavailable), whileWaitingFor: call)
        }
        let isWaiting = lock.withLock {
            guard pendingCall?.kind == call else { return false }
            pendingCall?.timer = timer
            return true
        }
        if !isWaiting { timer.cancel() }
        return isWaiting
    }

    private func completeCall(_ call: Call) {
        let timer: PlatformObservation? = lock.withLock {
            guard pendingCall?.kind == call else { return nil }
            defer { pendingCall = nil }
            return pendingCall?.timer
        }
        timer?.cancel()
    }

    private func listen(_ handle: String) {
        let observation = bus.onResponse(handle: handle) { [weak self] in self?.answered($0) }
        let unused: PlatformObservation? = lock.withLock {
            guard !isFinished else { return observation }
            defer { response = (handle, observation) }
            return response?.observation
        }
        unused?.cancel()
    }

    private func answered(_ code: UInt32) {
        completeCall(.start)
        switch code {
        case 0: keep(schedule(PortalLocation.timeout) { [weak self] in self?.finish(.failure(.unavailable)) })
        case 1: finish(.failure(.denied))
        default: finish(.failure(.unavailable))
        }
    }

    private func keep(_ observation: PlatformObservation) {
        let isOpen: Bool = lock.withLock {
            if !isFinished { observations.append(observation) }
            return !isFinished
        }
        if !isOpen { observation.cancel() }
    }

    private func finish(_ result: Result<PlatformLocationFix, PlatformLocationError>, whileWaitingFor call: Call? = nil) {
        guard end(whileWaitingFor: call) else { return }
        deliver { [self] in
            let completion: ((Result<PlatformLocationFix, PlatformLocationError>) -> Void)? = lock.withLock {
                defer { self.completion = nil }
                return self.completion
            }
            completion?(result)
        }
    }

    @discardableResult
    private func end(whileWaitingFor call: Call? = nil) -> Bool {
        lock.lock()
        guard !isFinished, call == nil || pendingCall?.kind == call else {
            lock.unlock()
            return false
        }
        isFinished = true
        let ended = observations + [response?.observation, pendingCall?.timer].compactMap { $0 }, open = session
        observations = []
        response = nil
        pendingCall = nil
        session = nil
        lock.unlock()
        ended.forEach { $0.cancel() }
        if let open = open { bus.close(session: open) }
        return true
    }

    private static func level(_ accuracy: PlatformLocationAccuracy) -> UInt32 {
        switch accuracy {
        case .neighborhood: return 3
        case .street: return 4
        }
    }

    private static func makeToken() -> String {
        "tg" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }
}
