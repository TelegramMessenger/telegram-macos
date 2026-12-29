import Foundation
import TelegramCore

public protocol AnalyticsValue {
    var json: JSON { get }
}

extension AnalyticsValue where Self: RawRepresentable, RawValue == String {
    public var json: JSON { .string(rawValue) }
}

extension String: AnalyticsValue {
    public var json: JSON { .string(self) }
}

extension Bool: AnalyticsValue {
    public var json: JSON { .bool(self) }
}

extension Int: AnalyticsValue {
    public var json: JSON { .number(Double(self)) }
}

public struct AnalyticsEvent {
    public let name: AnalyticsEventName, params: [String: JSON]

    init(_ name: AnalyticsEventName, _ values: [String: (any AnalyticsValue)?] = [:]) {
        self.name = name
        params = values.compactMapValues { $0?.json }
    }
}

public final class Analytics {
    public typealias Sink = (_ type: String, _ data: JSON) -> Void

    public static let shared = Analytics()
    public let screens: AnalyticsScreenTracker

    let policy = AnalyticsCollectionPolicy()
    private var sink: Sink?
    private var appLogContext: AppLogEventContext?
    private var logger: ((String) -> Void)?
    private var sessionId = UUID().uuidString
    private var seq = 0
    private var currentLayout: AnalyticsValues.Layout = .regular
    private let clock: () -> TimeInterval

    public init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
        self.screens = AnalyticsScreenTracker(clock: clock)
        self.screens.analytics = self
        policy.didRevoke = { [weak self] in
            self?.appLogContext?.invalidate()
            self?.appLogContext = nil
            self?.screens.reset()
            self?.startSession()
        }
    }

    public var now: TimeInterval {
        return clock()
    }

    public var log: ((String) -> Void)? {
        get { policy.sync { logger } }
        set { policy.sync { logger = newValue } }
    }

    public func setEngine(_ engine: TelegramEngine?) {
        if let engine = engine {
            setSink({ [weak self] type, data in
                guard let self = self else { return }
                if self.appLogContext == nil {
                    self.appLogContext = engine.accountData.createAppLogEventContext()
                }
                if let context = self.appLogContext {
                    engine.accountData.addAppLogEvent(type: type, data: data, context: context)
                }
            }, owner: engine.account)
        } else {
            setSink(nil, owner: nil)
        }
    }

    public var isEnabled: Bool {
        get { policy.isEnabled }
        set { policy.isEnabled = newValue }
    }

    func setSink(_ sink: Sink?, owner: AnyObject?) {
        policy.sync {
            self.sink = sink
            policy.setOwner(sink == nil ? nil : owner)
        }
    }

    public func setExcluded(_ excluded: Bool, owner: AnyObject) {
        policy.setExcluded(excluded, owner: ObjectIdentifier(owner))
    }

    public func setLayout(_ layout: AnalyticsValues.Layout) {
        policy.sync { currentLayout = layout }
    }

    public func startSession() {
        policy.sync {
            sessionId = UUID().uuidString
            seq = 0
        }
    }

    public func send(_ event: @autoclosure () -> AnalyticsEvent, scope: AnalyticsScope? = nil) {
        policy.sync {
            guard policy.accepts(scope) else { return }
            let event = event()
            sendRaw(type: event.name.rawValue, data: .dictionary(event.params), scope: scope)
        }
    }

    public func sendRaw(type: String, data: @autoclosure () -> JSON, scope: AnalyticsScope? = nil) {
        policy.sync {
            guard policy.accepts(scope), let sink = sink, case let .dictionary(params) = data() else { return }
            guard policy.accepts(scope), !Self.containsExcludedContext(params), Self.validate(type: type, params: params).isEmpty else { return }
            var values = params
            for (key, value) in AnalyticsCommon.params() {
                values[key] = value
            }
            values["session_id"] = .string(sessionId)
            values["seq"] = .number(Double(seq))
            values["layout"] = .string(currentLayout.rawValue)
            guard Self.validate(type: type, params: values).isEmpty else { return }
            #if DEBUG
            logger?("\(type) \(JSON.dictionary(values).string ?? "")")
            #endif
            guard policy.accepts(scope) else { return }
            seq += 1
            sink(type, .dictionary(values))
        }
    }

    private static func containsExcludedContext(_ params: [String: JSON]) -> Bool {
        if params["peer_type"] == .string(AnalyticsValues.PeerType.secretChat.rawValue) {
            return true
        }
        for key in ["screen", "source"] {
            if case let .string(value)? = params[key], let screen = AnalyticsScreen(rawValue: value), screen.isAnalyticsExcluded {
                return true
            }
        }
        return false
    }

    public static func validate(type: String, params: [String: JSON]) -> [String] {
        return AnalyticsValidation.validate(type: type, params: params)
    }
}

public final class AnalyticsScreenTracker {
    struct Visible {
        let screen: AnalyticsScreen
        let start: TimeInterval
        let scope: AnalyticsScope
    }

    weak var analytics: Analytics?
    private let clock: () -> TimeInterval
    var visible: [ObjectIdentifier: Visible] = [:]
    var order: [ObjectIdentifier] = []
    var presenting = Set<ObjectIdentifier>()
    var contexts: [ObjectIdentifier: AnalyticsContext] = [:]

    init(clock: @escaping () -> TimeInterval) {
        self.clock = clock
    }

    var current: AnalyticsScreen? {
        return analytics?.policy.sync {
            order.last.flatMap { visible[$0]?.screen }
        }
    }

    public func didDeinit(_ id: ObjectIdentifier) {
        hide(id)
    }

    public func show(_ id: ObjectIdentifier, screen: AnalyticsScreen, peerType: AnalyticsValues.PeerType? = nil, scope: AnalyticsScope? = nil, context: AnalyticsContext? = nil) {
        guard let analytics = analytics else { return }
        analytics.policy.sync {
            let context = context ?? contexts[id] ?? (scope == nil && analytics.policy.hasExclusions ? analytics.excludedContext() : nil)
            contexts[id] = context
            presenting.insert(id)
            let excluded = context.map { $0.isExcluded || $0.policy !== analytics.policy } ?? false
            analytics.policy.setExcluded(excluded || screen.isAnalyticsExcluded || peerType == .secretChat, owner: id)
            let scope = context == nil ? scope : context?.scope
            guard analytics.policy.accepts(scope), let scope = scope else { return }
            if let existing = visible[id] {
                if existing.screen == screen && existing.scope === scope {
                    return
                }
                hide(id)
                contexts[id] = context
                presenting.insert(id)
            }
            let source = order.last.flatMap { visible[$0]?.screen }
            let start = clock()
            guard analytics.policy.accepts(scope), start.isFinite else { return }
            visible[id] = Visible(screen: screen, start: start, scope: scope)
            order.append(id)
            analytics.send(AnalyticsEvents.screenShow(screen: screen, source: source, peerType: peerType), scope: scope)
        }
    }

    public func hide(_ id: ObjectIdentifier) {
        guard let analytics = analytics else { return }
        analytics.policy.sync {
            if let entry = visible.removeValue(forKey: id) {
                order.removeAll(where: { $0 == id })
                if let duration = AnalyticsValidation.elapsedMilliseconds(since: entry.start, now: clock()) {
                    analytics.send(AnalyticsEvents.screenHide(screen: entry.screen, durationMs: duration), scope: entry.scope)
                }
            }
            contexts.removeValue(forKey: id)
            presenting.remove(id)
            analytics.policy.setExcluded(false, owner: id)
        }
    }

    public func showStandalone(_ screen: AnalyticsScreen, owner: AnyObject, scope: AnalyticsScope? = nil, context: AnalyticsContext? = nil) {
        show(ObjectIdentifier(owner), screen: screen, scope: scope, context: context)
    }

    public func hideStandalone(owner: AnyObject) {
        hide(ObjectIdentifier(owner))
    }

    public func reset() {
        analytics?.policy.sync {
            visible.removeAll()
            order.removeAll()
            for (id, context) in contexts where context.isExcluded {
                analytics?.policy.setExcluded(true, owner: id)
            }
        }
    }
}

extension AnalyticsScreen {
    var isAnalyticsExcluded: Bool {
        switch self {
        case .createSecretChat, .peerInfoEncryptionKey:
            return true
        default:
            return false
        }
    }
}

public extension AnalyticsValues.PeerType {
    init(peer: EngineRawPeer, accountPeerId: EnginePeer.Id? = nil) {
        if let accountPeerId = accountPeerId, peer.id == accountPeerId {
            self = .savedMessages
        } else if peer is TelegramSecretChat {
            self = .secretChat
        } else if let user = peer as? TelegramUser {
            self = user.botInfo != nil ? .bot : .user
        } else if let channel = peer as? TelegramChannel {
            if channel.flags.contains(.isForum) {
                self = .forum
            } else if case .group = channel.info {
                self = .group
            } else {
                self = .channel
            }
        } else {
            self = .group
        }
    }
}
