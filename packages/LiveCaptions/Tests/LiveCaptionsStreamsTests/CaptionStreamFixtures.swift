import Dispatch
import Foundation
import LiveCaptionsStreams

final class CaptionTestDecoder: CaptionStreamDecoder {
    enum Replies { case counts, transcript }
    let started = DispatchSemaphore(value: 0)
    var hold: DispatchSemaphore?
    var output: Data?
    private(set) var received: [[Float]] = []
    private let replies: Replies

    init(_ replies: Replies) { self.replies = replies }

    func pushRaw(_ samples: [Float]) -> Data {
        started.signal()
        hold?.wait()
        received.append(samples)
        switch replies {
        case .counts: return Data("partial \(received.count)".utf8)
        case .transcript: return output ?? Data(#"[{"type":"partial","open":[{"text":"\#(received.count)"}]},{"type":"unknown"}]"#.utf8)
        }
    }

    func finishRaw() -> Data {
        switch replies {
        case .counts: return Data("commit \(received.count)".utf8)
        case .transcript: return Data(#"[{"type":"commit","words":[{"text":"done","start":0.5,"end":1}]}]"#.utf8)
        }
    }
}

final class CaptionTestModels: CaptionStreamModels {
    let languages = ["en", "ru"]
    var opened: [[String]] = []
    var decoders: [CaptionTestDecoder] = []
    private let replies: CaptionTestDecoder.Replies

    init(_ replies: CaptionTestDecoder.Replies) { self.replies = replies }

    func openDecoder(languages: [String]) -> CaptionStreamDecoder? {
        if case .counts = replies { opened.append(languages) }
        decoders.append(CaptionTestDecoder(replies))
        return decoders.last
    }
}
