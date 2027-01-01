import Foundation
import PlatformServices
import TelegramRust

final class AudioPlayerRendererBufferContext: PlatformPCMSource {
    private let lock = NSLock()
    private let clock: PlatformMediaClock
    private let updatedRate: () -> Void
    private var state = TelegramPCMState()
    private var storage: [UInt8] = []
    private var overflow = Data()
    var notifyLowWater: (() -> Void)?

    init(clock: PlatformMediaClock, rate: Double, volume: Float, updatedRate: @escaping () -> Void) {
        self.clock = clock
        self.updatedRate = updatedRate
        let capacity = send(TelegramPCMEventSetup, value: rate, volume: volume).count
        storage = [UInt8](repeating: 0, count: capacity)
    }

    private func send(_ event: TelegramPCMEvent, count: Int = 0, limit: Int = 0, sample: Int64 = 0,
                      value: Double = 0, volume: Float = 0, yes: Bool = false, also: Bool = false) -> TelegramPCMOrder {
        var call = TelegramPCMCall(event: event, state: state, count: count, limit: limit, sample: sample,
                                   value: value, volume: Double(volume), overflow: overflow.count,
                                   flags: (yes ? 1 : 0) | (also ? 2 : 0))
        var order = TelegramPCMOrder()
        let result = telegram_player_step(0, &call, MemoryLayout<TelegramPCMCall>.size, &order, MemoryLayout<TelegramPCMOrder>.size)
        precondition(result == TELEGRAM_RUST_DONE)
        state = order.state
        return order
    }

    @discardableResult
    func step(_ event: TelegramPCMEvent, value: Double = 0, yes: Bool = false, also: Bool = false,
              sample: Int64 = 0, bytes: Data? = nil) -> TelegramPCMOrder {
        var changed = false
        let order = lock.withLock {
            let order = send(event, count: bytes?.count ?? 0, sample: sample, value: value, yes: yes, also: also)
            if order.action == TelegramPCMActionCopy || event == TelegramPCMEventEnqueue {
                let input = bytes ?? overflow
                storage.replaceSubrange(order.offset ..< order.offset + order.first, with: input.prefix(order.first))
                if order.first < order.count {
                    storage.replaceSubrange(0 ..< order.count - order.first, with: input.dropFirst(order.first).prefix(order.count - order.first))
                }
                if bytes == nil {
                    overflow.removeFirst(order.count)
                } else if order.count < input.count {
                    overflow.append(input.dropFirst(order.count))
                }
            }
            switch order.clock {
            case TelegramPCMClockPause:
                clock.setRate(0)
            case TelegramPCMClockResume:
                if clock.rate != order.rate { changed = clock.setRate(order.rate) }
            case TelegramPCMClockResetPaused, TelegramPCMClockReset:
                overflow = Data()
                if order.clock == TelegramPCMClockResetPaused && clock.rate != 0 { clock.setRate(0) }
                clock.setTime(value)
            default:
                break
            }
            return order
        }
        if changed { updatedRate() }
        return order
    }

    func render(into bytes: inout [UInt8], count: Int) -> Int {
        let order = lock.withLock {
            var out = send(TelegramPCMEventRender, count: max(0, count), limit: bytes.count)
            if out.action == TelegramPCMActionTime {
                out = send(TelegramPCMEventRender, count: max(0, count), limit: bytes.count, value: clock.seconds, yes: true)
            }
            if out.clock == TelegramPCMClockAnchor { clock.setRate(out.rate, anchoredAt: out.time) }
            if out.clock == TelegramPCMClockCorrect { clock.setTime(out.time) }
            if out.count > 0 {
                bytes.replaceSubrange(0 ..< out.first, with: storage[out.offset ..< out.offset + out.first])
                if out.first < out.count { bytes.replaceSubrange(out.first ..< out.count, with: storage.prefix(out.count - out.first)) }
            }
            if out.stalled != 0 { clock.setRate(0, anchoredAt: out.hold) }
            return out
        }
        for i in order.count ..< max(order.count, min(count, bytes.count)) { bytes[i] = 0 }
        if order.low != 0 { notifyLowWater?() }
        if order.clock == TelegramPCMClockAnchor || order.clock == TelegramPCMClockCorrect { updatedRate() }
        return order.count
    }

    func prime(_ tap: (any MediaPlayerAudioTap)?) {
        guard let tap, tap.tapIsActive else { return }
        let activation = Int64(tap.tapActivation)
        let (order, storage, overflow) = lock.withLock { (send(TelegramPCMEventPrime, sample: activation), self.storage, self.overflow) }
        guard order.action == TelegramPCMActionPrime else { return }
        if order.count > 0 {
            var data = Data(storage[order.offset ..< order.offset + order.first])
            data.append(contentsOf: storage.prefix(order.count - order.first))
            tap.feedAudioTap(data, sampleIndex: order.sample, restart: true)
        }
        if !overflow.isEmpty { tap.feedAudioTap(overflow, sampleIndex: order.end, restart: order.count == 0) }
    }
}
