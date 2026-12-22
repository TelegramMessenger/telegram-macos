import Foundation
import LiveCaptionsContract

public enum CaptionRecognizerError: Error, Equatable {
    case loadFailed(String)
}

public protocol CaptionStreamDecoder: AnyObject {
    func pushRaw(_ samples: [Float]) -> Data
    func finishRaw() -> Data
}

public protocol CaptionStreamModels: AnyObject {
    var languages: [String] { get }
    func openDecoder(languages: [String]) -> CaptionStreamDecoder?
}

public final class CaptionStreams {
    public typealias Loader = (_ recognizer: [UInt8], _ voiceDetector: [UInt8], _ threads: Int) throws -> CaptionStreamModels

    private final class Stream {
        let decoder: CaptionStreamDecoder
        let queue: DispatchQueue

        init(decoder: CaptionStreamDecoder, queue: DispatchQueue) {
            self.decoder = decoder
            self.queue = queue
        }
    }

    private let loader: Loader
    private let lock = NSLock()
    private var models: CaptionStreamModels?
    private var streams: [Int64: Stream] = [:]

    public init(loader: @escaping Loader) {
        self.loader = loader
    }

    public func load(recognizer: [UInt8], voiceDetector: [UInt8], threads: Int32, reply: (String?, [String]) -> Void) {
        guard (1 ... LiveCaptionsXPCInterface.maximumModelBytes).contains(recognizer.count), (1 ... LiveCaptionsXPCInterface.maximumVoiceDetectorBytes).contains(voiceDetector.count) else {
            reply("the model file can't be read", [])
            return
        }
        do {
            let loaded = try loader(recognizer, voiceDetector, Int(min(max(threads, 1), LiveCaptionsXPCInterface.maximumThreads)))
            lock.lock()
            streams.removeAll()
            models = loaded
            lock.unlock()
            reply(nil, loaded.languages)
        } catch let CaptionRecognizerError.loadFailed(reason) {
            reply(reason.isEmpty ? "the model didn't load" : "the model didn't load: \(reason)", [])
        } catch {
            reply("the model didn't load", [])
        }
    }

    public func open(_ stream: Int64, languages: String, reply: (Bool) -> Void) {
        reply(openStream(stream, languages: languages))
    }

    private func openStream(_ stream: Int64, languages: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let models, languages.utf8.count <= LiveCaptionsXPCInterface.maximumLanguagesLength, streams[stream] != nil || streams.count < LiveCaptionsXPCInterface.maximumStreams else {
            return false
        }
        let codes = languages.split(separator: ",").map(String.init).filter { models.languages.contains($0) }
        guard !codes.isEmpty, let decoder = models.openDecoder(languages: codes) else {
            return false
        }
        streams[stream] = Stream(decoder: decoder, queue: DispatchQueue(label: "LiveCaptionsService.stream.\(stream)", qos: .userInitiated))
        return true
    }

    public func append(_ stream: Int64, samples: Data, deliver: @escaping (Data) -> Void) {
        lock.lock()
        let current = streams[stream]
        lock.unlock()
        guard let current, let decoded = LiveCaptionsXPCInterface.decode(samples), !decoded.isEmpty else {
            return
        }
        current.queue.async {
            deliver(current.decoder.pushRaw(decoded))
        }
    }

    public func decodeOrdered(_ stream: Int64, samples: Data, reply: @escaping (Data?) -> Void) {
        lock.lock()
        let current = streams[stream]
        lock.unlock()
        guard let current, let decoded = LiveCaptionsXPCInterface.decode(samples), !decoded.isEmpty else {
            reply(nil)
            return
        }
        current.queue.async {
            reply(current.decoder.pushRaw(decoded))
        }
    }

    public func finishOrdered(_ stream: Int64, reply: @escaping (Data?) -> Void) {
        lock.lock()
        let current = streams.removeValue(forKey: stream)
        lock.unlock()
        guard let current else {
            reply(nil)
            return
        }
        current.queue.async {
            reply(current.decoder.finishRaw())
        }
    }

    public func close(_ stream: Int64, deliver: @escaping (Data) -> Void, reply: @escaping () -> Void) {
        lock.lock()
        let current = streams.removeValue(forKey: stream)
        lock.unlock()
        guard let current else {
            reply()
            return
        }
        current.queue.async { [weak self] in
            if self != nil { deliver(current.decoder.finishRaw()) }
            reply()
        }
    }

    public func closeAll() {
        lock.lock()
        streams.removeAll()
        models = nil
        lock.unlock()
    }
}
