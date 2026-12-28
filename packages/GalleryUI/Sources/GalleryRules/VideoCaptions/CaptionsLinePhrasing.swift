import Foundation
import TelegramRust

package func captionsLinePhrases(words: [CaptionWord], widths: [CGFloat], spaceWidth: CGFloat, maxWidth: CGFloat) -> [CaptionsPhrase] {
    guard !words.isEmpty, widths.count >= words.count else { return [] }
    func appendWord<W: FixedWidthInteger>(_ out: inout [UInt8], _ value: W) {
        let bits = value.littleEndian
        for shift in 0 ..< MemoryLayout<W>.size { out.append(UInt8(truncatingIfNeeded: bits >> (shift * 8))) }
    }
    var input: [UInt8] = []
    input.reserveCapacity(24 + words.count * 36)
    appendWord(&input, Double(spaceWidth).bitPattern)
    appendWord(&input, Double(maxWidth).bitPattern)
    appendWord(&input, UInt64(words.count))
    for index in 0 ..< words.count {
        let word = words[index]
        appendWord(&input, word.start.bitPattern)
        appendWord(&input, word.end.bitPattern)
        appendWord(&input, Double(widths[index]).bitPattern)
        let utf8 = word.text.utf8
        appendWord(&input, UInt32(utf8.count))
        input.append(contentsOf: utf8)
    }
    guard let bytes = telegram_video_captions_phrases(0, input, input.count).bytes, bytes.count % 32 == 0 else { return [] }
    func u64(_ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for shift in 0 ..< 8 { value |= UInt64(bytes[offset + shift]) << (shift * 8) }
        return value
    }
    return stride(from: 0, to: bytes.count, by: 32).map {
        CaptionsPhrase(words: Int(u64($0)) ..< Int(u64($0 + 8)), start: Double(bitPattern: u64($0 + 16)), end: Double(bitPattern: u64($0 + 24)))
    }
}
