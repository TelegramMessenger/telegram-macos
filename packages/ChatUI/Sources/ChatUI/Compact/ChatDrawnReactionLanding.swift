import Foundation
import Postbox
import TelegramCore

final class ChatDrawnReactionLanding {
    struct Key: Hashable {
        let messageId: MessageId
        let value: MessageReaction.Reaction
    }

    struct Candidate: Equatable {
        let key: Key
        let stableId: AnyHashable
    }

    struct Interactive: Equatable {
        let rect: NSRect?
        let isLarge: Bool
    }

    struct Landing {
        let key: Key
        let stableId: AnyHashable
        let interactive: Interactive
    }

    enum Location: Equatable {
        case ready(NSRect)
        case waiting
        case unavailable
    }

    struct Environment {
        var take: (Key) -> Interactive?
        var isSelected: (Landing) -> Bool
        var locate: (Landing) -> Location
        var fly: (Landing, NSRect, NSRect, @escaping () -> Void) -> (() -> Void)?
        var land: (Landing, Bool) -> Void
        var nextFrame: (@escaping () -> Void) -> Void
    }

    private final class Flight {
        let landing: Landing
        var cancel: (() -> Void)?

        init(landing: Landing) {
            self.landing = landing
        }
    }

    static let attemptLimit = 8

    private let environment: Environment
    private var waiting: [Key: (landing: Landing, attempts: Int)] = [:]
    private var flights: [Key: Flight] = [:]
    private var scheduled = false

    init(environment: Environment) {
        self.environment = environment
    }

    deinit {
        cancel()
    }

    var isIdle: Bool {
        waiting.isEmpty && flights.isEmpty
    }

    static func newlySelected(previous: [MessageReaction], next: [MessageReaction]) -> [MessageReaction.Reaction] {
        next.filter { $0.isSelected }.filter { reaction in
            if reaction.value == .stars {
                return !previous.contains { $0.value == .stars && $0.count == reaction.count }
            }
            return !previous.contains { $0.value == reaction.value && $0.isSelected }
        }.map { $0.value }
    }

    func note(_ candidates: [Candidate]) {
        validateFlights()
        for candidate in candidates {
            let active = waiting[candidate.key] != nil || flights[candidate.key] != nil
            guard let interactive = environment.take(candidate.key), !active else { continue }
            waiting[candidate.key] = (Landing(key: candidate.key, stableId: candidate.stableId, interactive: interactive), 0)
        }
        schedule()
    }

    func cancel() {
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
