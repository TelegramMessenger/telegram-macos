import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PlatformServices

public struct PortalNetworkStatus: Equatable {
    public static let localOnly: UInt32 = 1

    public let isAvailable: Bool
    public let isMetered: Bool
    public let connectivity: UInt32

    public init(isAvailable: Bool, isMetered: Bool, connectivity: UInt32) {
        self.isAvailable = isAvailable
        self.isMetered = isMetered
        self.connectivity = connectivity
    }

    func path(from address: Data?) -> PlatformNetworkPath {
        PlatformNetworkPath(isConnected: isAvailable && connectivity != Self.localOnly, isMetered: isMetered, address: address)
    }
}

public protocol PortalNetworkBus: AnyObject {
    func readNetworkStatus(_ reply: @escaping (PortalNetworkStatus?) -> Void)
    func onNetworkChange(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class PortalNetwork: PlatformNetwork {
    private let bus: PortalNetworkBus
    private let address: () -> Data?
    private let pauses: [TimeInterval]
    private let schedule: (DispatchQueue, TimeInterval, @escaping () -> Void) -> Void

    public init(bus: PortalNetworkBus, address: @escaping () -> Data? = { nil }, pauses: [TimeInterval] = [0.1, 0.2, 0.4, 0.8, 1.6, 3.2],
                schedule: @escaping (DispatchQueue, TimeInterval, @escaping () -> Void) -> Void = { $0.asyncAfter(deadline: .now() + $1, execute: $2) }) {
        (self.bus, self.address, self.pauses, self.schedule) = (bus, address, pauses, schedule)
    }

    public func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        let watch = PlatformWatch(queue: queue, handler: handler), rounds = Rounds()
        let read: () -> Void = { [weak watch, bus, address] in
            watch?.refresh { reply in bus.readNetworkStatus { reply($0?.path(from: address()) ?? .unknown) } }
        }
        let changes = bus.onNetworkChange { [pauses, schedule] in
            guard let round = rounds.begin() else { return }
            Self.ask(again: pauses[...], in: round, of: rounds, on: queue, schedule: schedule, read)
        }
        watch.follow(PlatformBlockObservation {
            rounds.cancel()
            changes.cancel()
        })
        read()
        return watch
    }

    private static func ask(again pauses: ArraySlice<TimeInterval>, in round: Int, of rounds: Rounds, on queue: DispatchQueue,
                            schedule: @escaping (DispatchQueue, TimeInterval, @escaping () -> Void) -> Void, _ read: @escaping () -> Void) {
        guard rounds.isLast(round) else { return }
        read()
        guard let pause = pauses.first else { return }
        schedule(queue, pause) { ask(again: pauses.dropFirst(), in: round, of: rounds, on: queue, schedule: schedule, read) }
    }

    private final class Rounds {
        private let lock = NSLock()
        private var last: Int? = 0

        func begin() -> Int? { lock.withLock { last? += 1; return last } }
        func cancel() { lock.withLock { last = nil } }
        func isLast(_ round: Int) -> Bool { lock.withLock { round == last } }
    }
}

#if canImport(FoundationNetworking)
public extension PortalNetwork {
    func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? { PlatformSession.make(configuration, handlers: handlers) }
}
#endif
