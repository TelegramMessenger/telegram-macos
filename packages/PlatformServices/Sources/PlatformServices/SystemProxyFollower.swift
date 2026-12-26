import Dispatch
import Foundation

public enum SystemProxyRoute: Hashable, Sendable {
    case waiting
    case direct
    case socks5(SystemProxyEndpoint)
    case http(SystemProxyEndpoint)
}

public struct SystemProxyStatus: Hashable, Sendable {
    public let isEnabled: Bool
    public let answer: SystemProxyResolution?
    public let route: SystemProxyRoute

    public init(isEnabled: Bool, answer: SystemProxyResolution?, route: SystemProxyRoute) {
        (self.isEnabled, self.answer, self.route) = (isEnabled, answer, route)
    }
}

public final class SystemProxyFollower {
    public typealias Schedule = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation

    public struct Limits: Sendable {
        public var firstAnswer: TimeInterval = 5
        public var retries: [TimeInterval] = [5, 10, 20, 40, 80, 160, 300]
        public var openQuestions = 3
        public var settling: TimeInterval = 0.5

        public init() {}
    }

    public static let settingKey = "usesSystemProxy"

    private let service: PlatformSystemProxy, network: PlatformNetwork, url: URL
    private let settings: UserDefaults, limits: Limits, queue: DispatchQueue, schedule: Schedule
    private var observers: [UUID: (SystemProxyStatus) -> Void] = [:], switchObservers: [UUID: (Bool) -> Void] = [:]
    private var status: SystemProxyStatus {
        didSet {
            if status != oldValue { observers.values.forEach { $0(status) } }
            if status.isEnabled != oldValue.isEnabled { switchObservers.values.forEach { $0(status.isEnabled) } }
        }
    }
    private var proxyInUse: SystemProxyRoute?
    private var openQuestions: Set<UInt64> = [], lastQuestion: UInt64 = 0, asksAgain = false, failures = 0
    private var hasWayOut = false, address: Data?
    private var networkChanges, settingsChanges, firstAnswerLimit, settling, retry: PlatformObservation?

    public init(service: PlatformSystemProxy, network: PlatformNetwork, url: URL, settings: UserDefaults = .settings, limits: Limits = Limits(),
                queue: DispatchQueue = DispatchQueue(label: "org.telegram.SystemProxyFollower", qos: .userInitiated), schedule: Schedule? = nil) {
        (self.service, self.network, self.url, self.settings, self.limits, self.queue) = (service, network, url, settings, limits, queue)
        self.schedule = schedule ?? { delay, action in
            let work = DispatchWorkItem(block: action)
            queue.asyncAfter(deadline: .now() + delay, execute: work)
            return PlatformBlockObservation { work.cancel() }
        }
        let isEnabled = Self.isEnabled(in: settings)
        status = SystemProxyStatus(isEnabled: isEnabled, answer: nil, route: isEnabled ? .waiting : .direct)
    }

    deinit { [networkChanges, settingsChanges, firstAnswerLimit, settling, retry].forEach { $0?.cancel() } }

    static func route(for answer: SystemProxyResolution, using proxy: SystemProxyRoute?) -> SystemProxyRoute {
        switch answer {
        case .direct: return .direct
        case .socks5(let endpoint): return .socks5(endpoint)
        case .http(let endpoint): return .http(endpoint)
        case .unavailable: return proxy ?? .direct
        }
    }

    public static func isEnabled(in settings: UserDefaults) -> Bool { settings.object(forKey: settingKey) as? Bool ?? true }

    public func setEnabled(_ isEnabled: Bool) {
        queue.async { [weak self] in self?.switchTo(isEnabled) }
    }

    public func observe(_ handler: @escaping (SystemProxyStatus) -> Void) -> PlatformObservation {
        let id = UUID()
        queue.async { [weak self] in self?.add(handler, id) }
        return PlatformBlockObservation { [weak self, queue] in queue.async { [weak self] in self?.remove(id) } }
    }

    public func observeSwitch(_ handler: @escaping (Bool) -> Void) -> PlatformObservation {
        let id = UUID()
        queue.async { [weak self] in
            guard let self else { return }
            switchObservers[id] = handler
            handler(status.isEnabled)
        }
        return PlatformBlockObservation { [weak self, queue] in queue.async { [weak self] in self?.switchObservers[id] = nil } }
    }

    private func add(_ handler: @escaping (SystemProxyStatus) -> Void, _ id: UUID) {
        let isFirst = observers.isEmpty
        observers[id] = handler
        handler(status)
        if isFirst && status.isEnabled { start() }
    }

    private func remove(_ id: UUID) {
        guard observers.removeValue(forKey: id) != nil, observers.isEmpty, status.isEnabled else { return }
        stop()
        status = resting(isEnabled: true)
    }

    private func switchTo(_ isEnabled: Bool) {
        guard isEnabled != status.isEnabled else { return }
        settings.set(isEnabled, forKey: Self.settingKey)
        if !isEnabled {
            stop()
            proxyInUse = nil
        }
        status = resting(isEnabled: isEnabled)
        if isEnabled && !observers.isEmpty { start() }
    }

    private func resting(isEnabled: Bool) -> SystemProxyStatus {
        SystemProxyStatus(isEnabled: isEnabled, answer: nil, route: isEnabled ? proxyInUse ?? .waiting : .direct)
    }

    private func start() {
        (hasWayOut, address, failures) = (false, nil, 0)
        limitTheWait()
        settingsChanges = service.observeSettings { [weak self, queue] in queue.async { [weak self] in self?.settingsChanged() } }
        networkChanges = network.observePath(on: queue) { [weak self] in self?.follow($0) }
    }

    private func limitTheWait() {
        guard status.route == .waiting, firstAnswerLimit == nil else { return }
        firstAnswerLimit = schedule(limits.firstAnswer) { [weak self] in self?.stopWaiting() }
    }

    private func stop() {
        for changes in [networkChanges, settingsChanges] { changes?.cancel() }
        (networkChanges, settingsChanges) = (nil, nil)
        dropQuestions()
    }

    private func dropQuestions() {
        for timer in [firstAnswerLimit, settling, retry] { timer?.cancel() }
        (firstAnswerLimit, settling, retry) = (nil, nil, nil)
        lastQuestion += 1
        asksAgain = false
    }

    private func follow(_ path: PlatformNetworkPath) {
        guard status.isEnabled, !observers.isEmpty else { return }
        let isAnother = path.address != nil && path.address != address, isBack = path.hasWayOut && !hasWayOut
        (hasWayOut, address) = (path.hasWayOut, path.address ?? address)
        guard hasWayOut else { return dropQuestions() }
        guard isBack || isAnother else { return }
        askAnew()
    }

    private func settingsChanged() {
        guard status.isEnabled, !observers.isEmpty, hasWayOut, settling == nil else { return }
        settling = schedule(limits.settling) { [weak self] in self?.askAnew() }
    }

    private func askAnew() {
        settling?.cancel()
        settling = nil
        failures = 0
        ask()
    }

    private func ask() {
        retry?.cancel()
        retry = nil
        limitTheWait()
        guard openQuestions.count < limits.openQuestions else {
            asksAgain = true
            return
        }
        asksAgain = false
        lastQuestion += 1
        let question = lastQuestion
        openQuestions.insert(question)
        service.resolve(for: url) { [weak self, queue] answer in queue.async { [weak self] in self?.take(answer, to: question) } }
    }

    private func take(_ answer: SystemProxyResolution, to question: UInt64) {
        guard openQuestions.remove(question) != nil else { return }
        if asksAgain { return ask() }
        guard question == lastQuestion else { return }
        firstAnswerLimit?.cancel()
        firstAnswerLimit = nil
        status = SystemProxyStatus(isEnabled: true, answer: answer, route: Self.route(for: answer, using: proxyInUse))
        proxyInUse = status.route == .direct ? nil : status.route
        guard answer == .unavailable, let longest = limits.retries.last else { return }
        let delay = failures < limits.retries.count ? limits.retries[failures] : longest
        failures += 1
        retry = schedule(delay) { [weak self] in self?.ask() }
    }

    private func stopWaiting() {
        firstAnswerLimit = nil
        status = SystemProxyStatus(isEnabled: true, answer: nil, route: Self.route(for: .unavailable, using: proxyInUse))
    }
}
