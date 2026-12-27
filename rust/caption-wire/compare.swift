import Foundation

func bytes(_ word: Substring) -> Data {
    let digits = Array(word.utf8.dropFirst())
    var out = Data()
    for start in stride(from: 0, to: digits.count, by: 2) { out.append(UInt8(String(decoding: digits[start..<start + 2], as: UTF8.self), radix: 16)!) }
    return out
}
func hex<S: Sequence>(_ data: S) -> String where S.Element == UInt8 { data.map { String(format: "%02x", $0) }.joined() }
func hex(_ value: Float) -> String { String(value.bitPattern, radix: 16) }

func describe(_ list: [CaptionWord]) -> String {
    var out = " \(list.count)"
    for word in list { out += " \(hex(word.text.utf8)):\(hex(word.start)):\(hex(word.end)):\(word.join)" }
    return out
}
func describe(_ events: [CaptionEvent]) -> String {
    var out = " [\(events.count)"
    for event in events {
        switch event {
        case let .commit(words): out += " c" + describe(words)
        case let .partial(open, tail): out += " p" + describe(open) + describe(tail)
        case let .language(code): out += " l \(hex(code.utf8))"
        case let .endOfTurn(at, probability): out += " e \(hex(at)) \(hex(probability))"
        }
    }
    return out + "]"
}
func describe(_ request: CaptionRequest) -> String {
    switch request {
    case let .beginLoad(recognizer, detector, threads): return "begin \(recognizer) \(detector) \(threads)"
    case let .modelPart(part, offset, data): return "part \(part.rawValue) \(offset) \(hex(data))"
    case .finishLoad: return "finishLoad"
    case let .open(stream, languages): return "open \(stream) \(hex(languages.utf8))"
    case let .append(stream, sequence, samples): return "append \(stream) \(sequence) \(hex(samples))"
    case let .finish(stream, sequence): return "finish \(stream) \(sequence)"
    case let .close(stream): return "close \(stream)"
    case .release: return "release"
    }
}

while let line = readLine() {
    var words = line.split(separator: " ")[...]
    let kind = words.removeFirst()
    func next() -> Substring { words.removeFirst() }
    func operation() -> CaptionOperation { CaptionOperation(rawValue: UInt16(next())!)! }
    switch kind {
    case "q":
        let op = operation()
        if let request = CaptionRequest(op, bytes(next())) { print("\(describe(request)) \(hex(request.encode()!))") } else { print("none") }
    case "c":
        let op = operation()
        if let call = CaptionCall(op, bytes(next())) { print("\(call.session) \(describe(call.request)) \(hex(call.encode()!))") } else { print("none") }
    case "r":
        let op = operation()
        guard let request = CaptionRequest(op, bytes(next())) else {
            print("no request")
            continue
        }
        guard let reply = CaptionReply(bytes(next()), answering: request) else {
            print("none")
            continue
        }
        var out: String
        switch reply {
        case .accepted: out = "accepted"
        case let .languages(codes): out = "languages" + codes.map { " \(hex($0.utf8))." }.joined()
        case let .transcript(stream, sequence, events): out = "transcript \(stream) \(sequence)" + describe(events)
        case let .loadFailed(reason): out = "failed \(hex(reason.utf8))"
        case let .refused(refusal): out = "refused \(refusal.rawValue)"
        }
        print("\(out) \(hex(reply.encode()!))")
    case "e":
        if let events = CaptionEventWire.decode(bytes(next())) { print("\(describe(events)) \(hex(CaptionEventWire.encode(events)!))") } else { print("none") }
    case "s":
        let reason = String(decoding: bytes(next()), as: UTF8.self)
        print(hex(CaptionReply.loadFailed(reason).encode()!))
    default:
        if let samples = LiveCaptionsXPCInterface.decode(bytes(next())) { print(hex(LiveCaptionsXPCInterface.encode(samples))) } else { print("none") }
    }
}
