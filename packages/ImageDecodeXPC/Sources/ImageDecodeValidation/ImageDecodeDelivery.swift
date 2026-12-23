import Foundation

public final class ImageDecodeDelivery<Service> {
    private let queue: DispatchQueue?
    private var service: Service?
    private var next: UInt64 = 0
    private var pending: [UInt64: () -> Void] = [:]

    public init(_ service: Service, inProcess: Bool) {
        self.service = service
        queue = inProcess ? DispatchQueue(label: "org.telegram.ImageDecode.inProcess", qos: .userInitiated, autoreleaseFrequency: .workItem) : nil
    }

    public func send(_ call: @escaping (Service) -> Void) {
        if let queue {
            queue.async { self.service.map(call) }
        } else {
            service.map(call)
        }
    }

    public func invalidate() {
        send { _ in
            self.service = nil
            self.pending.removeAll()
        }
    }

    public func decode(_ sequence: UInt64, rejected: @escaping () -> Void, _ decode: @escaping (Service) -> Void) {
        send { service in
            if !self.insert(sequence, { decode(service) }) { rejected() }
        }
    }

    public func skip(_ sequence: UInt64, reply: @escaping () -> Void) {
        send { _ in
            _ = self.insert(sequence, {})
            reply()
        }
    }

    private func insert(_ sequence: UInt64, _ work: @escaping () -> Void) -> Bool {
        guard sequence >= next, sequence - next < UInt64(ImageDecodeLimits.maximumPending), pending[sequence] == nil else { return false }
        pending[sequence] = work
        while let run = pending.removeValue(forKey: next) {
            next &+= 1
            run()
        }
        return true
    }
}
