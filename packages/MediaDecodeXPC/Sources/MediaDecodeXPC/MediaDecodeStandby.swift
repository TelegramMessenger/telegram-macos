import Foundation
import IOSurface

final class MediaDecodeStandby {
    let makeConnection: () -> NSXPCConnection?
    private let queue: DispatchQueue
    private var connection: NSXPCConnection?
    private var board: IOSurface?
    private var callbacks: [(Bool) -> Void] = []
    private var timeoutWork: DispatchWorkItem?
    private(set) var isReady = false
    var timeoutWakeups = 0

    init(queue: DispatchQueue, makeConnection: @escaping () -> NSXPCConnection?) {
        self.queue = queue
        self.makeConnection = makeConnection
    }

    deinit {
        timeoutWork?.cancel()
        connection?.invalidationHandler = nil
        connection?.interruptionHandler = nil
        connection?.invalidate()
        callbacks.forEach { $0(false) }
    }

    func prepare(timeout: TimeInterval, completion: @escaping (Bool) -> Void = { _ in }) {
        if isReady { completion(true); return }
        guard callbacks.count < MediaDecodeLimits.maximumStreams else { completion(false); return }
        callbacks.append(completion)
        guard connection == nil else { return }
        guard let connection = makeConnection(), let board = MediaDecodeLimits.makeBoard() else { finish(false); return }
        self.connection = connection
        self.board = board
        connection.remoteObjectInterface = MediaDecodeLimits.interface()
        let failed: () -> Void = { [weak self, weak connection] in
            self?.queue.async { [weak self, weak connection] in
                guard let self, let connection, self.connection === connection else { return }
                self.finish(false)
            }
        }
        connection.invalidationHandler = failed
        connection.interruptionHandler = failed
        connection.resume()
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in failed() } as? MediaDecodeServiceXPC
        proxy?.ping { [weak self, weak connection] accepted in
            self?.queue.async { [weak self, weak connection] in
                guard let self, let connection, self.connection === connection else { return }
                self.finish(accepted)
            }
        }
        timeoutWork?.cancel()
        let item = DispatchWorkItem { [weak self, weak connection] in
            guard let self else { return }
            self.timeoutWork = nil
            self.timeoutWakeups += 1
            guard let connection, self.connection === connection, !self.isReady else { return }
            self.finish(false)
        }
        timeoutWork = item
        queue.asyncAfter(deadline: .now() + timeout, execute: item)
    }

    func take() -> (NSXPCConnection, IOSurface)? {
        guard isReady, let connection, let board else { return nil }
        connection.invalidationHandler = nil
        connection.interruptionHandler = nil
        self.connection = nil
        self.board = nil
        isReady = false
        return (connection, board)
    }

    private func finish(_ accepted: Bool) {
        timeoutWork?.cancel()
        timeoutWork = nil
        isReady = accepted
        if !accepted {
            connection?.invalidationHandler = nil
            connection?.interruptionHandler = nil
            connection?.invalidate()
            connection = nil
            board = nil
        }
        let callbacks = self.callbacks
        self.callbacks.removeAll()
        callbacks.forEach { $0(accepted) }
    }
}
