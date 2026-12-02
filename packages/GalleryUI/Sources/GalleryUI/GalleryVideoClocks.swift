import AppKit
import LoomCore
import LoomUI
import TelegramUtils

final class GalleryVideoClocks {
    let registry = LoomHostText(limit: 2, keepsTextForRegistration: true)
    private var elapsed = Label(id: "elapsed", alignment: .trailing)
    private var duration = Label(id: "duration", alignment: .center)

    func update(timestamp: Double, duration: Double, font: NSFont) -> (elapsed: Value, duration: Value) {
        let elapsedTime = timestamp == 0 && duration == 0 ? nil : timestamp
        let durationTime = duration == 0 ? nil : duration
        return (elapsed.update(elapsedTime, font: font, registry: registry),
                self.duration.update(durationTime, font: font, registry: registry))
    }

    private struct Label {
        let id: String
        let alignment: TextSystem.AttributedTextAlignment
        private var cached: (text: String, font: NSFont, value: Value)?

        init(id: String, alignment: TextSystem.AttributedTextAlignment) {
            self.id = id
            self.alignment = alignment
        }

        mutating func update(_ time: Double?, font: NSFont, registry: LoomHostText) -> Value {
            let text = time.map {
                let seconds = Int(exactly: max(0, $0).rounded(.down)) ?? 0
                if let duration = Int32(exactly: seconds) {
                    return stringForDuration(duration)
                }
                let hours = String(format: "%d", seconds / 3600)
                return "\(hours):\(stringForDuration(Int32(seconds % 3600)))"
            } ?? "--:--"
            if let cached, cached.text == text, cached.font == font {
                return cached.value
            }

            let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
            let layout = TextSystem.shapeAttributedText(attributed, maxWidth: .greatestFiniteMagnitude, alignment: alignment, lineLimit: 1)
            var span: [String: Value] = ["text": .string(text)]
            if let layout {
                let generation = registry.register(id, layout.withFixedColors())
                span["host"] = .string(id)
                span["gen"] = .int(Int(generation))
            }
            let value: Value = .record(["width": .int(Int(layout?.size.width ?? 33)), "spans": .list([.record(span)])])
            cached = (text, font, value)
            return value
        }
    }
}
