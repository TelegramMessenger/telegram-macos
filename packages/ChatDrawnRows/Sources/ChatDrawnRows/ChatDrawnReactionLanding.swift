import Foundation
import Postbox
import TelegramCore

public final class ChatDrawnReactionLanding {
    public struct Key: Hashable {
        public let messageId: MessageId
        public let value: MessageReaction.Reaction

        public init(messageId: MessageId, value: MessageReaction.Reaction) {
            self.messageId = messageId
            self.value = value
        }
    }

    public struct Candidate: Equatable {
        public let key: Key
        public let stableId: AnyHashable

        public init(key: Key, stableId: AnyHashable) {
            self.key = key
            self.stableId = stableId
        }
    }

    public struct Interactive: Equatable {
        public let rect: NSRect?
        public let isLarge: Bool

        public init(rect: NSRect?, isLarge: Bool) {
            self.rect = rect
            self.isLarge = isLarge
        }
    }

    public struct Landing {
        public let key: Key
        public let stableId: AnyHashable
        public let interactive: Interactive
    }

    public enum Location: Equatable {
        case ready(NSRect)
        case waiting
        case unavailable
    }

    public struct Environment {
        public var take: (Key) -> Interactive?
        public var isSelected: (Landing) -> Bool
        public var locate: (Landing) -> Location
        public var fly: (Landing, NSRect, NSRect, @escaping () -> Void) -> (() -> Void)?
        public var land: (Landing, Bool) -> Void
        public var nextFrame: (@escaping () -> Void) -> Void

        public init(
            take: @escaping (Key) -> Interactive?,
            isSelected: @escaping (Landing) -> Bool,
            locate: @escaping (Landing) -> Location,
            fly: @escaping (Landing, NSRect, NSRect, @escaping () -> Void) -> (() -> Void)?,
            land: @escaping (Landing, Bool) -> Void,
            nextFrame: @escaping (@escaping () -> Void) -> Void
        ) {
            self.take = take
            self.isSelected = isSelected
            self.locate = locate
            self.fly = fly
            self.land = land
            self.nextFrame = nextFrame
        }
    }

    private final class Flight {
        let landing: Landing
        var cancel: (() -> Void)?

        init(landing: Landing) {
            self.landing = landing
        }
    }

    public static let attemptLimit = 8

    private let environment: Environment
    private var waiting: [Key: (landing: Landing, attempts: Int)] = [:]
    private var flights: [Key: Flight] = [:]
    private var scheduled = false

    public init(environment: Environment) {
        self.environment = environment
    }

    deinit {
        cancel()
    }

    public var isIdle: Bool {
        waiting.isEmpty && flights.isEmpty
    }

    public static func newlySelected(previous: [MessageReaction], next: [MessageReaction]) -> [MessageReaction.Reaction] {
        next.filter { $0.isSelected }.filter { reaction in
            if reaction.value == .stars {
                return !previous.contains { $0.value == .stars && $0.count == reaction.count }
            }
            return !previous.contains { $0.value == reaction.value && $0.isSelected }
        }.map { $0.value }
    }

    public func note(_ candidates: [Candidate]) {
        validateFlights()
        for candidate in candidates {
            let active = waiting[candidate.key] != nil || flights[candidate.key] != nil
            guard let interactive = environment.take(candidate.key), !active else { continue }
            waiting[candidate.key] = (Landing(key: candidate.key, stableId: candidate.stableId, interactive: interactive), 0)
        }
        schedule()
    }

    public func cancel() {
        waiting.removeAll()
        let active = Array(flights.values)
        flights.removeAll()
        active.forEach { $0.cancel?() }
    }

    private func validateFlights() {
        for (key, flight) in flights where !environment.isSelected(flight.landing) {
            flights[key] = nil
            flight.cancel?()
        }
    }

    private func schedule() {
        guard !scheduled, !waiting.isEmpty else { return }
        scheduled = true
        environment.nextFrame { [weak self] in
            self?.tick()
        }
    }

    private func tick() {
        scheduled = false
        for (key, entry) in waiting {
            let landing = entry.landing
            guard environment.isSelected(landing) else {
                waiting[key] = nil
                continue
            }
            switch environment.locate(landing) {
            case let .ready(target):
                waiting[key] = nil
                launch(landing, target: target)
            case .waiting where entry.attempts + 1 < Self.attemptLimit:
                waiting[key] = (landing, entry.attempts + 1)
            case .waiting, .unavailable:
                waiting[key] = nil
            }
        }
        schedule()
    }

    private func launch(_ landing: Landing, target: NSRect) {
        guard let source = landing.interactive.rect else {
            environment.land(landing, false)
            return
        }
        let flight = Flight(landing: landing)
        flights[landing.key] = flight
        let cancel = environment.fly(landing, source, target) { [weak self, weak flight] in
            guard let self, let flight, self.flights[landing.key] === flight else { return }
            self.flights[landing.key] = nil
            if self.environment.isSelected(landing) {
                self.environment.land(landing, true)
            }
        }
        guard flights[landing.key] === flight else { return }
        if let cancel {
            flight.cancel = cancel
        } else {
            flights[landing.key] = nil
            environment.land(landing, false)
        }
    }
}
