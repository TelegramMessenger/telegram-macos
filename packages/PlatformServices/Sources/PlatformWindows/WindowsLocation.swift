import Foundation
import PlatformServices

public enum WindowsLocationAccess: Int32, Sendable {
    case unspecified = 0, allowed = 1, denied = 2
}

public enum WindowsCapabilityAccess: Int32, Sendable {
    case deniedBySystem = 0, notDeclaredByApp = 1, deniedByUser = 2, userPromptRequired = 3, allowed = 4
}

public struct WindowsLocationQuery: Equatable, Sendable {
    public let desiredAccuracyInMeters: UInt32
    public let maximumAge: TimeInterval
    public let timeout: TimeInterval
}

public struct WindowsLocationReading: Equatable, Sendable {
    public static let ticksPerSecond = 10_000_000.0
    public static let secondsFrom1601To1970 = 11_644_473_600.0

    public let latitude: Double
    public let longitude: Double
    public let accuracy: Double
    public let altitude: Double?
    public let altitudeAccuracy: Double?
    public let heading: Double?
    public let speed: Double?
    public let universalTime: Int64

    public init(latitude: Double, longitude: Double, accuracy: Double, altitude: Double? = nil, altitudeAccuracy: Double? = nil, heading: Double? = nil, speed: Double? = nil, universalTime: Int64) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.altitude = altitude
        self.altitudeAccuracy = altitudeAccuracy
        self.heading = heading
        self.speed = speed
        self.universalTime = universalTime
    }

    func fix(receivedAt received: Date) -> PlatformLocationFix? {
        let hasAltitude = altitudeAccuracy.map { $0.isFinite && $0 >= 0 } ?? false
        let measured = Date(timeIntervalSince1970: Double(universalTime) / Self.ticksPerSecond - Self.secondsFrom1601To1970)
        return PlatformLocationFix(latitude: latitude, longitude: longitude, accuracy: accuracy, altitude: hasAltitude ? altitude : nil,
                                   altitudeAccuracy: hasAltitude ? altitudeAccuracy : nil, course: heading, speed: speed,
                                   date: universalTime > 0 ? min(measured, received) : received)
    }
}

public enum WindowsLocationReply: Equatable, Sendable {
    case reading(WindowsLocationReading)
    case failed(code: UInt32)
}

public protocol WindowsLocationHost: AnyObject {
    func requestAccess(reply: @escaping (_ status: Int32) -> Void)
    func capabilityAccess() -> Int32?
    func requestReading(_ query: WindowsLocationQuery, reply: @escaping (WindowsLocationReply) -> Void) -> PlatformObservation
}

public final class WindowsLocation: PlatformLocation {
    public typealias Schedule = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation

    public static let timeout: TimeInterval = 30
    public static let maximumAge: TimeInterval = 60
    public static let accessDenied: UInt32 = 0x8007_0005

    private let host: WindowsLocationHost
    private let schedule: Schedule
    private let onMain: (@escaping () -> Void) -> Void

    public init(host: WindowsLocationHost, schedule: @escaping Schedule = WindowsLocation.scheduleOnBackgroundQueue, onMain: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.host = host
        self.schedule = schedule
        self.onMain = onMain
    }

    public static func scheduleOnBackgroundQueue(_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation {
        let work = DispatchWorkItem(block: action)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
        return PlatformBlockObservation { work.cancel() }
    }

    public func requestFix(accuracy: PlatformLocationAccuracy, completion: @escaping (Result<PlatformLocationFix, PlatformLocationError>) -> Void) -> PlatformObservation {
        let query = WindowsLocationQuery(desiredAccuracyInMeters: Self.meters(accuracy), maximumAge: Self.maximumAge, timeout: Self.timeout)
        let request = WindowsLocationRequest(host: host, query: query, schedule: schedule, onMain: onMain, completion: completion)
        onMain { request.start() }
        return PlatformBlockObservation { request.cancel() }
    }

    private static func meters(_ accuracy: PlatformLocationAccuracy) -> UInt32 {
        switch accuracy {
        case .neighborhood: return 3_000
        case .street: return 100
        }
    }
}

final class WindowsPendingRequest<Value>: PlatformObservation {
    private let onMain: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var completion: ((Value) -> Void)?
    private var observations: [PlatformObservation]? = []

    init(onMain: @escaping (@escaping () -> Void) -> Void, completion: @escaping (Value) -> Void) {
        self.onMain = onMain
        self.completion = completion
    }

    deinit {
        cancel()
    }

    var isActive: Bool {
        lock.withLock { observations != nil }
    }

    @discardableResult
    func keep(_ observation: PlatformObservation) -> Bool {
        let active: Bool = lock.withLock {
            observations?.append(observation)
            return observations != nil
        }
        if !active {
            observation.cancel()
        }
        return active
    }

    func cancel() {
        _ = end()
        _ = takeCompletion()
    }

    func finish(_ value: Value) {
        guard end() else { return }
        onMain { [weak self] in
            self?.takeCompletion()?(value)
        }
    }

    private func takeCompletion() -> ((Value) -> Void)? {
        lock.withLock {
            defer { completion = nil }
            return completion
        }
    }

    private func end() -> Bool {
        let ended: [PlatformObservation]? = lock.withLock {
            defer { observations = nil }
            return observations
        }
        guard let ended else { return false }
        ended.forEach { $0.cancel() }
        return true
    }
}

private final class WindowsLocationRequest {
    typealias Completion = (Result<PlatformLocationFix, PlatformLocationError>) -> Void

    private let host: WindowsLocationHost
    private let query: WindowsLocationQuery
    private let schedule: WindowsLocation.Schedule
    private let pending: WindowsPendingRequest<Result<PlatformLocationFix, PlatformLocationError>>
    private let lock = NSLock()
    private var accessAnswered = false

    init(host: WindowsLocationHost, query: WindowsLocationQuery, schedule: @escaping WindowsLocation.Schedule, onMain: @escaping (@escaping () -> Void) -> Void, completion: @escaping Completion) {
        self.host = host
        self.query = query
        self.schedule = schedule
        self.pending = WindowsPendingRequest(onMain: onMain, completion: completion)
    }

    func start() {
        guard pending.isActive else { return }
        host.requestAccess { [weak self] in self?.answered($0) }
    }

    func cancel() {
        pending.cancel()
    }

    private func answered(_ status: Int32) {
        let isFirst: Bool = lock.withLock {
            guard !accessAnswered else { return false }
            accessAnswered = true
            return true
        }
        guard isFirst, pending.isActive else { return }
        switch WindowsLocationAccess(rawValue: status) {
        case .allowed:
            guard pending.keep(schedule(query.timeout) { [weak pending] in pending?.finish(.failure(.unavailable)) }) else { return }
            pending.keep(host.requestReading(query) { [weak self] in self?.received($0) })
        case .denied: pending.finish(.failure(refusal()))
        case .unspecified, nil: pending.finish(.failure(.unavailable))
        }
    }

    private func received(_ reply: WindowsLocationReply) {
        switch reply {
        case let .reading(reading): pending.finish(reading.fix(receivedAt: Date()).map(Result.success) ?? .failure(.unavailable))
        case .failed(code: WindowsLocation.accessDenied): pending.finish(.failure(refusal()))
        case .failed: pending.finish(.failure(.unavailable))
        }
    }

    private func refusal() -> PlatformLocationError {
        host.capabilityAccess() == WindowsCapabilityAccess.deniedBySystem.rawValue ? .restricted : .denied
    }
}
