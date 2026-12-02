import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum InputRecordingScene: LabScene {
    static let name = "inputrecording"
    static let summary = "The voice/video recording bar: a copy of ChatUI ChatInputRecordingView's dot, RecordingTimerView and description TextView against chat.input.recording.loom (S-404)"

    static let height: CGFloat = 60

    static var docFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/Loom/chat.input.recording.loom")
    }

    static let split: (decls: String, body: String) = {
        let source = (try? String(contentsOf: docFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nZStack(") else { return ("", "") }
        let decls = source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") || $0.hasPrefix("meta background") }.joined(separator: "\n")
        return (decls, String(source[source.index(after: range.lowerBound)...]))
    }()

    static let timerFont = NSFont.digits(.text, weight: .regular)

    static func timerLayout(_ text: String, _ palette: ColorPalette) -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: text, color: palette.text, font: timerFont), maximumNumberOfLines: 1, alignment: .left)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout
    }

    static func descLayout(_ text: String, width: CGFloat, _ palette: ColorPalette) -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: text, color: palette.text, font: .normal(.text)), maximumNumberOfLines: 2, truncationType: .middle, alignment: .center)
        layout.measure(width: width - 110)
        return layout
    }

    final class Legacy: View {
        let recView = View(frame: NSMakeRect(0, 0, 14, 14))
        let timer = TextView()
        let desc = TextView()
        var palette: ColorPalette?
        var timerText = ""

        override var isFlipped: Bool { true }

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(desc)
            addSubview(timer)
            addSubview(recView)
            recView.layer?.cornerRadius = 7
        }

        required init?(coder: NSCoder) {
            fatalError()
        }

        func apply(timer text: String, desc descText: String) {
            guard let palette else { return }
            recView.backgroundColor = palette.accent
            if text != timerText {
                timerText = text
                timer.update(InputRecordingScene.timerLayout(text, palette))
            }
            if desc.textLayout?.attributedString.string != descText {
                desc.update(InputRecordingScene.descLayout(descText, width: frame.width, palette))
            }
            needsLayout = true
            layoutSubtreeIfNeeded()
        }

        override func layout() {
            super.layout()
            recView.frame = NSMakeRect(20, 20 - 7, 14, 14)
            timer.frame = NSMakeRect(recView.frame.maxX + 10, 20 - timer.frame.height / 2, timer.frame.width, timer.frame.height)
            let maxDescWidth = frame.width - 70
            let descX = 60 + floorToScreenPixels(backingScaleFactor, (maxDescWidth - desc.frame.width) / 2)
            desc.frame = NSMakeRect(descX, 20 - desc.frame.height / 2, desc.frame.width, desc.frame.height)
        }
    }

    static func record(width: CGFloat, desc: String, _ palette: ColorPalette) -> Value {
        let layout = descLayout(desc, width: width, palette)
        let timerHeight = timerLayout("0:00,00", palette).layoutSize.height
        let descX = 60 + floorToScreenPixels(2, (width - 70 - layout.layoutSize.width) / 2)
        return .record(LoomRecord([
            "w": .double(Double(width)), "dot": .string("accent"), "fg": .string("text"),
            "timerX": .double(44), "timerY": .double(Double(20 - timerHeight / 2)),
            "desc": .string(desc), "descX": .double(Double(descX)), "descY": .double(Double(20 - layout.layoutSize.height / 2)),
            "descW": .double(Double(width - 110)), "fadeFrom": .double(1), "fade": .int(0),
        ]))
    }

    static func variant(_ name: String, width: CGFloat, desc: String) -> LabVariant {
        let palette = whitePalette
        let body = "ZStack(alignment: .topLeading) {\n" + split.body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n    .margin(leading: 10, top: 10)\n}.frame(width: \(Int(width + 20)), height: \(Int(height)))"
        var v = LabVariant(name: name, size: NSSize(width: width + 20, height: height), legacy: { env in
            let canvas = LabCanvas(frame: NSRect(x: 0, y: 0, width: width + 20, height: height))
            canvas.wantsLayer = true
            canvas.layer?.backgroundColor = env.palette.listBackground.cgColor
            let bar = Legacy(frame: NSRect(x: 10, y: 10, width: width, height: 40))
            bar.palette = env.palette
            canvas.addSubview(bar)
            bar.apply(timer: "0:03,47", desc: desc)
            return canvas
        }, loom: body, decls: split.decls, state: ["s": record(width: width, desc: desc, palette), "timer": .string("0:03,47"), "blink": .int(-1)])
        v.perfLegacyUpdate = { ($0.subviews.first as? Legacy)?.apply(timer: "0:03,52", desc: desc) }
        v.perfLegacyRevert = { ($0.subviews.first as? Legacy)?.apply(timer: "0:03,47", desc: desc) }
        v.perfLoomUpdate = ["timer": .string("0:03,52")]
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("plain", width: 460, desc: "Release outside of circle to cancel"),
            variant("fixed", width: 460, desc: "Click outside of circle to cancel"),
            variant("narrow", width: 240, desc: "Release outside of circle to cancel"),
        ]
    }
}
