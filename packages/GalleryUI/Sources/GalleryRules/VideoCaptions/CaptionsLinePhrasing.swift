import Foundation
import TelegramRust

package func captionsLinePhrases(words: [CaptionWord], widths: [CGFloat], spaceWidth: CGFloat, maxWidth: CGFloat) -> [CaptionsPhrase] {
    guard let first = words.first, let last = words.last else { return [] }
    var input = captionBytes([Double(spaceWidth).bitPattern, Double(maxWidth).bitPattern])
    for (word, width) in zip(words, widths) {
        input += captionBytes([word.start.bitPattern, word.end.bitPattern, Double(width).bitPattern, UInt64(word.text.utf8.count)])
        input += word.text.utf8
    }
    guard let answer = telegram_video_captions_phrases(0, input, input.count).bytes else {
        return [CaptionsPhrase(words: words.indices, start: first.start, end: last.end)]
    }
    return stride(from: 0, to: answer.count, by: 32).map { place in
        let values = (0 ..< 4).map { field in
            answer[place + field * 8 ..< place + field * 8 + 8].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        }
        return CaptionsPhrase(words: Int(values[0]) ..< Int(values[1]), start: Double(bitPattern: values[2]), end: Double(bitPattern: values[3]))
    }
}
