import Foundation
import MediaDecodeValidation

final class MediaDecodeStandby<Connection, Board> {
    private let queue: DispatchQueue
    private var makeConnection: () -> Connection?
    private let start: (Connection, @escaping (Bool) -> Void) -> Board?
    private let detach: (Connection, Bool) -> Void
    private var held: (Connection, Board)?
    private var generation: UInt64 = 0
    private var callbacks: [(Bool) -> Void] = []
    private var timeoutWork: DispatchWorkItem?
    private(set) var timeoutWakeups = 0
    var isReady: Bool { held != nil && callbacks.isEmpty }

    init(queue: DispatchQueue, makeConnection: @escaping () -> Connection?,
         start: @escaping (Connection, @escaping (Bool) -> Void) -> Board?, detach: @escaping (Connection, Bool) -> Void) {
        self.queue = queue
        self.makeConnection = makeConnection
        self.start = start
        self.detach = detach
    }

    deinit { finish(false) }

    func prepare(timeout: TimeInterval, completion: @escaping (Bool) -> Void = { _ in }) {
        if isReady { completion(true); return }
        guard callbacks.count < MediaDecodeLimits.maximumStreams else { completion(false); return }
        callbacks.append(completion)
        guard callbacks.count == 1 else { return }
        let generation = self.generation
        let reply: (Bool) -> Void = { [weak self] accepted in
            self?.queue.async { [weak self] in
                guard let self, self.generation == generation else { return }
                self.finish(accepted)
            }
        }
        guard let connection = makeConnection(), let board = start(connection, reply) else { finish(false); return }
        held = (connection, board)
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.timeoutWakeups += 1
            guard self.generation == generation, !self.isReady else { return }
            self.finish(false)
        }
        timeoutWork = item
        queue.asyncAfter(deadline: .now() + timeout, execute: item)
    }

    func take(replacing active: inout () -> Connection?) -> (Connection, Board)? {
        guard isReady, let held else { return nil }
        swap(&makeConnection, &active)
        release(invalidate: false)
        return held
    }

    private func release(invalidate: Bool) {
        generation &+= 1
        if let held { detach(held.0, invalidate) }
        held = nil
    }

    private func finish(_ accepted: Bool) {
        timeoutWork?.cancel()
        timeoutWork = nil
        if !accepted { release(invalidate: true) }
        let callbacks = self.callbacks
        self.callbacks.removeAll()
        callbacks.forEach { $0(accepted) }
    }
}
