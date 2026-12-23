import CoreText
import Foundation
import LoomUI

struct VideoCaptionCue: Equatable {
    let text: String
    let width: Double
    let x: Double
    let wordWidth: Double
    let fontSize: Double
}

final class VideoCaptionTiming {
    private var words: [CaptionWord] = []
    private var phrases: [CaptionsPhrase] = []
    private var width: CGFloat = 0
    private var fontSize: CGFloat = 0
    private var generation = 0
    private var active: Int?
    private var lastCue: VideoCaptionCue? {
        didSet { if lastCue != oldValue { display?(lastCue) } }
    }
    private let queue = DispatchQueue(label: "org.telegram.videoCaptions.measure", qos: .userInitiated)
    var display: ((VideoCaptionCue?) -> Void)?

    func setWords(_ words: [CaptionWord]) {
        generation += 1
        self.words = words
        if words.isEmpty { lastCue = nil }
        width = 0
    }

    func render(at time: Double, width: CGFloat) {
        guard width > 32, !words.isEmpty else { return }
        if self.width != width {
            self.width = width
            generation += 1
            phrases = []
            fontSize = width >= 600 ? 22 : 19
            queue.async { [weak self, words, fontSize, generation] in
                func measure(_ text: String) -> Double { CTLineGetTypographicBounds(captionLine(text, fontSize: fontSize), nil, nil, nil) }
                let lines = captionsLinePhrases(words: words, widths: words.map { measure($0.text) }, spaceWidth: measure(" "), maxWidth: min(680, Double(width) - 16) - Double(fontSize))
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == generation else { return }
                    self.phrases = lines
                    self.active = nil
                    if lines.isEmpty { self.lastCue = nil }
                }
            }
            return
        }
        guard !phrases.isEmpty else { return }
        var low = 0
        var high = phrases.count
        while low < high {
            let middle = (low + high) / 2
            if phrases[middle].end <= time { low = middle + 1 } else { high = middle }
        }
        guard low < phrases.count, phrases[low].start <= time,
              let index = phrases[low].words.last(where: { words[$0].start <= time }) else {
            active = nil
            lastCue = nil
            return
        }
        guard active != index else { return }
        active = index
        let range = phrases[low].words
        let text = words[range].map(\.text).joined(separator: " ")
        let offset = words[range.lowerBound ..< index].reduce(0) { $0 + $1.text.utf16.count + 1 }
        let word = words[index].text
        let core = word.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
        let span = (word as NSString).range(of: core.isEmpty ? word : core)
        let line = captionLine(text, fontSize: fontSize)
        let a = CTLineGetOffsetForStringIndex(line, offset + span.location, nil)
        let b = CTLineGetOffsetForStringIndex(line, offset + NSMaxRange(span), nil)
        lastCue = VideoCaptionCue(text: text, width: ceil(CTLineGetTypographicBounds(line, nil, nil, nil)), x: min(a, b), wordWidth: abs(a - b), fontSize: fontSize)
    }
}

private func captionLine(_ text: String, fontSize: CGFloat) -> CTLine {
    let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
    return LoomCoreTextBackend.line(text, coreFont: font)
}
