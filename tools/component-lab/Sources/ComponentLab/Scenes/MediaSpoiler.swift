import AppKit
import ColorPalette
import LoomCore
import TGUIKit

enum MediaSpoilerScene: LabScene {
    static let name = "mediaspoiler"
    static let summary = "InlineMediaGrid MediaInkView (TGUIKit MediaDustView over the media, the ultraDark sensitive pill) vs prelude MediaSpoiler and SensitivePill (E-162.3)"

    static let size = NSSize(width: 280, height: 200)
    static let media = NSRect(x: 20, y: 20, width: 240, height: 160)

    private final class SensitivePill: NSVisualEffectView {
        private let textView = TextView()
        private let imageView = ImageView()

        init(title: String, icon: NSImage) {
            super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
            wantsLayer = true
            material = .ultraDark
            blendingMode = .withinWindow
            state = .active
            addSubview(textView)
            addSubview(imageView)
            imageView.image = icon.cgImage(forProposedRect: nil, context: nil, hints: nil)
            imageView.setFrameSize(icon.size)
            let layout = TextViewLayout(.initialize(string: title, color: NSColor.white, font: .medium(.text)))
            layout.measure(width: .greatestFiniteMagnitude)
            textView.update(layout)
            textView.userInteractionEnabled = false
            textView.isSelectable = false
            setFrameSize(NSSize(width: textView.frame.width + 25 + imageView.frame.width, height: 30))
            layer?.cornerRadius = frame.height / 2
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            imageView.centerY(x: 10)
            textView.centerY(x: imageView.frame.maxX + 5)
        }
    }

    private final class Ink: View {
        let dust = MediaDustView()
        var pill: NSView?

        init(frame: NSRect, sensitive: String?, icon: NSImage?) {
            super.init(frame: frame)
            let left = View(frame: NSRect(x: 0, y: 0, width: frame.width / 2, height: frame.height))
            left.backgroundColor = NSColor(rgb: 0x3a6ea5)
            let right = View(frame: NSRect(x: frame.width / 2, y: 0, width: frame.width / 2, height: frame.height))
            right.backgroundColor = NSColor(rgb: 0xe8a33d)
            addSubview(left)
            addSubview(right)
            addSubview(dust)
            dust.update(revealed: false)
            if let sensitive, let icon {
                let p = SensitivePill(title: sensitive, icon: icon)
                pill = p
                addSubview(p)
            }
            let inkRect = bounds.insetBy(dx: -20, dy: -20)
            dust.frame = inkRect
            let path = CGMutablePath()
            path.addRect(CGRect(origin: .zero, size: inkRect.size))
            if let p = pill { path.addRoundedRect(in: p.frame, cornerWidth: p.frame.height / 2, cornerHeight: p.frame.height / 2) }
            dust.update(size: inkRect.size, color: .white, textColor: .black, mask: path)
            layer?.cornerRadius = 8
            layer?.masksToBounds = true
            needsLayout = true
        }

        required init?(coder: NSCoder) { fatalError() }
        required init(frame frameRect: NSRect) { fatalError() }

        override func layout() {
            super.layout()
            dust.frame = bounds.insetBy(dx: -20, dy: -20)
            pill?.center()
        }
    }

    static func legacy(_ env: LabEnv, sensitive: String? = nil, revealed: Bool = false) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        let icon = env.images.image("icon.mediaSensitive").map { NSImage(cgImage: $0, size: NSSize(width: CGFloat($0.width) / 2, height: CGFloat($0.height) / 2)) }
        let ink = Ink(frame: media, sensitive: sensitive, icon: icon)
        if revealed { ink.dust.update(revealed: true) }
        container.addSubview(ink)
        ink.layoutSubtreeIfNeeded()
        return container
    }

    static func loom(_ sensitive: String? = nil) -> String {
        let pill = sensitive.map { "SensitivePill(title: \"\($0)\")" } ?? ""
        return """
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                HStack(spacing: 0) { Rect().fill("#3a6ea5").frame(width: 120, height: 160); Rect().fill("#e8a33d").frame(width: 120, height: 160) }
                MediaSpoiler(revealed: revealed) { \(pill) }
            }.frame(width: 240, height: 160).cornerRadius(8, curve: "continuous").clip()
        }.padding(20).frame(width: 280, height: 200).background(.card)
        """
    }

    static func variants() -> [LabVariant] {
        let title = "Sensitive content"
        var out: [LabVariant] = []
        out.append(LabVariant(name: "hidden", size: size, legacy: { legacy($0) }, loom: loom(), decls: "state revealed = false", hideParticles: true))
        out.append(LabVariant(name: "sensitive", size: size, legacy: { legacy($0, sensitive: title) }, loom: loom(title), decls: "state revealed = false", hideParticles: true))
        out.append(LabVariant(name: "long", size: size, legacy: { legacy($0, sensitive: "This media may contain sensitive content") }, loom: loom("This media may contain sensitive content"), decls: "state revealed = false", hideParticles: true))
        out.append(LabVariant(name: "revealed", size: size, legacy: { legacy($0, revealed: true) }, loom: loom(), decls: "state revealed = true", hideParticles: true))
        out.append(LabVariant(name: "reveal", size: size, legacy: { legacy($0) }, loom: loom(), decls: "state revealed = false", animate: .change, hideParticles: true, legacyChange: { v in
            func visit(_ x: NSView) { if let d = x as? MediaDustView { d.update(revealed: true) }; x.subviews.forEach(visit) }
            visit(v)
        }, loomChange: ["revealed": .bool(true)], animDuration: 0.3))
        out.append(LabVariant(name: "hide", size: size, legacy: { legacy($0, revealed: true) }, loom: loom(), decls: "state revealed = true", animate: .change, hideParticles: true, legacyChange: { v in
            func visit(_ x: NSView) { if let d = x as? MediaDustView { d.update(revealed: false) }; x.subviews.forEach(visit) }
            visit(v)
        }, loomChange: ["revealed": .bool(false)], animDuration: 0.4))
        return out
    }
}
