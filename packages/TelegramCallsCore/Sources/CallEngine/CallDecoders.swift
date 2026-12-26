import CallParts
import CCallEngine
import Foundation
import PlatformServices

final class CallDecoders {
    static let shared = CallDecoders()

    private struct Line {
        let media: CallMedia
        let channel: IsolatedChannel
        var asked: TimeInterval?
    }

    private static let patience: TimeInterval = 2, startPatience: TimeInterval = 10
    private let lock = NSLock()
    private var lines: [CallEngineID: Line] = [:]
    private var answered: [CallMedia: UInt64] = [:]

    func read(_ id: CallEngineID) {
        var message = CallEngineDecoderMessage()
        while call_engine_next_decoder_message(id, &message) {
            var bytes = [UInt8](repeating: 0, count: message.byteCount)
            bytes.removeLast(message.byteCount - call_engine_decoder_message_bytes(id, &bytes, message.byteCount))
            switch message.step {
            case .open: open(id, message.kind == .audio ? .audio : .video, Data(bytes))
            case .ask: ask(id, Data(bytes))
            case .close: close(id)
            }
        }
    }

    private func open(_ id: CallEngineID, _ media: CallMedia, _ opening: Data) {
        let channel = media.channels.open(media.rawValue, opening, onMessage: { [self] _ in lock.withLock { lines[id]?.channel }?.close() }, onEnd: { call_engine_decoder_ended(id) })
        lock.withLock { lines[id] = Line(media: media, channel: channel) }
    }

    private func ask(_ id: CallEngineID, _ question: Data) {
        let channel = lock.withLock { () -> IsolatedChannel? in
            lines[id]?.asked = ProcessInfo.processInfo.systemUptime
            return lines[id]?.channel
        }
        channel?.call(1, question) { [self] answer in
            guard let answer else { return }
            lock.withLock {
                guard let line = lines[id] else { return }
                lines[id]?.asked = nil
                answered[line.media] = max(answered[line.media] ?? 0, line.channel.generation)
            }
            call_engine_decoder_answer(id, [UInt8](answer), answer.count)
        }
    }

    private func close(_ id: CallEngineID) {
        guard let (line, isStarting) = lock.withLock({ lines[id].map { ($0, $0.channel.generation > answered[$0.media] ?? 0) } }) else { return }
        guard let asked = line.asked, line.channel.isOpen else { return finish(id) }
        let patience = isStarting ? Self.startPatience : Self.patience
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + max(0, asked + patience - ProcessInfo.processInfo.systemUptime)) { [self] in finish(id) }
    }

    private func finish(_ id: CallEngineID) {
        guard let line = lock.withLock({ lines.removeValue(forKey: id) }) else { return }
        if line.asked != nil, line.channel.isOpen { line.media.channels.giveUpHelper(of: line.channel) }
        line.channel.close()
    }
}
