import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum TextSweep {
    static let samples: [(String, String)] = [
        ("short", "Send Message"),
        ("two", "Telegram is a cloud-based messaging app with a focus on speed and security."),
        ("three", "Telegram is a cloud-based messaging app with a focus on speed and security. It lets you send messages, photos and videos."),
        ("four", "Telegram is a cloud-based messaging app with a focus on speed and security. It lets you send messages, photos, videos and files of any type, and create groups."),
        ("newline", "First line\nSecond line"),
    ]

    static func run() -> Bool {
        let palette = dayClassicPalette
        let env = LabEnv(palette: palette, dark: false, images: LabImages(palette: palette))
        let width: CGFloat = 240
        var rows: [String] = []
        var mismatches = 0
        var total = 0
        for size in [11, 11.5, 12, 13, 14, 15, 16, 17, 18, 20, 22] as [CGFloat] {
            for (weightName, weight) in [("regular", NSFont.Weight.regular), ("medium", .medium), ("semibold", .semibold)] {
                let font = NSFont.systemFont(ofSize: size, weight: weight)
                for (sample, text) in samples {
                    for limit in [0, 1, 2] {
                        let layout = TextViewLayout(NSAttributedString.initialize(string: text, color: palette.text, font: font), maximumNumberOfLines: limit == 0 ? INT32_MAX : Int32(limit), alignment: .left)
                        layout.measure(width: width)
                        let legacy = layout.layoutSize
                        let escaped = text.replacingOccurrences(of: "\n", with: "\\n")
                        let modifiers = ".font(size: \(size), weight: \"\(weightName)\")" + (limit > 0 ? ".lineLimit(\(limit))" : "")
                        let source = "VStack(alignment: .leading, spacing: 0) { Text(\"\(escaped)\")\(modifiers) }.frame(width: \(Int(width)), height: 400).background(.card)"
                        guard let doc = try? LabLoom.compile(source) else { print("compile failed: \(source)"); return false }
                        let view = LabLoom.make(doc, env: env, size: NSSize(width: width, height: 400), state: [:])
                        view.updateNow()
                        var found: CGRect?
                        func visit(_ e: Element) {
                            if found == nil, e.kind == .text { found = e.frame }
                            e.children.forEach(visit)
                        }
                        visit(view.runtime.root)
                        let loom = found?.size ?? .zero
                        total += 1
                        let same = loom.height == legacy.height && abs(loom.width - legacy.width) < 0.5
                        if !same { mismatches += 1 }
                        rows.append(String(format: "%5.1f %-8@ %-7@ limit %d lines %d  legacy %5.1f x %5.1f  loom %5.1f x %5.1f  dh %+4.1f%@", size, weightName as NSString, sample as NSString, limit, layout.lines.count, legacy.width, legacy.height, loom.width, loom.height, loom.height - legacy.height, same ? "" : "  MISMATCH"))
                    }
                }
            }
        }
        rows.forEach { print($0) }
        print("text-sweep: \(total) cases, \(mismatches) mismatched")
        return mismatches == 0
    }
}
