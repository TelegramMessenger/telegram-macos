import Foundation

func bytes(_ word: Substring) -> Data {
    let digits = Array(word.utf8.dropFirst())
    var out = Data()
    for start in stride(from: 0, to: digits.count, by: 2) { out.append(UInt8(String(decoding: digits[start..<start + 2], as: UTF8.self), radix: 16)!) }
    return out
}
func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
struct Refused: Error {}
func describe(_ error: Error) -> String {
    if error is Refused { return "NotAdmitted(())" }
    let name = String(describing: error as! IsolatedFrameError)
    let capital = name.prefix(1).uppercased() + name.dropFirst()
    return "Frame(\(capital))"
}
final class Attached {}

while let line = readLine() {
    var words = line.split(separator: " ")[...]
    let kind = words.removeFirst()
    func next() -> Substring { words.removeFirst() }
    func number() -> UInt64 { UInt64(next())! }
    if kind == "m" {
        print(IsolatedFrame.milliseconds(Double(bitPattern: UInt64(next(), radix: 16)!)))
        continue
    }
    if kind == "e" {
        let frameKind = IsolatedFrame.Kind(rawValue: UInt8(number()))!
        let generation = number(), request = number()
        let operation = IsolatedOperationID(rawValue: UInt32(number()))
        let header = IsolatedFrame.Header(kind: frameKind, generation: generation, requestID: request, operation: operation, detail: UInt32(number()))
        let frame = IsolatedFrame(header, payload: bytes(next()))
        print("\(frame.header.isCanonical) \(hex(frame.encoded))")
        continue
    }
    let refused = number()
    var decoder = IsolatedFrameDecoder()
    var out = ""
    for _ in 0..<number() {
        switch next() {
        case "a": decoder.append(bytes(next()))
        case "w":
            let attached = number() == 1
            let attachments = attached ? IsolatedAttachments(surfaces: [Attached()]) : IsolatedAttachments()
            decoder.append(IsolatedMessage(bytes(next()), attachments: attachments))
        case "f":
            do {
                try decoder.finish()
                out += " finish Ok(())"
            } catch {
                let text = describe(error)
                out += " finish Err(\(text.dropFirst(6).dropLast()))"
            }
        default:
            do {
                if let frame = try decoder.next(admit: { if $0.requestID == refused { throw Refused() } }) {
                    out += " frame \(frame.header.kind.rawValue) \(frame.header.generation) \(frame.header.requestID) \(frame.header.operation.rawValue) \(frame.header.detail) \(!frame.attachments.isEmpty) \(hex(frame.payload))"
                } else {
                    out += " none"
                }
            } catch {
                out += " \(describe(error))"
            }
        }
    }
    print(out)
}
