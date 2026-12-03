import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum InputIconScene: LabScene {
    static let name = "inputicon"
    static let summary = "An ImageButton's centred icon (send button stop and inline cancel, recorder round buttons) against chat.input.icon.loom inside the same button frame (S-404)"

    static let width: CGFloat = 60
    static let height: CGFloat = 60

    static var docFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/Loom/chat.input.icon.loom")
    }

    static let split: (decls: String, body: String) = {
        let source = (try? String(contentsOf: docFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nZStack(") else { return ("", "") }
        let decls = source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") || $0.hasPrefix("meta background") }.joined(separator: "\n")
        return (decls, String(source[source.index(after: range.lowerBound)...]))
    }()

    static func symbol(_ name: String, _ size: CGFloat) -> CGImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .regular)) else { return nil }
        return image.precomposed(.black)
    }

    static let stop: CGImage = generateImage(NSMakeSize(14, 14), contextGenerator: { size, context in
        context.clear(size.bounds)
        context.setFillColor(NSColor.black.cgColor)
        context.addPath(CGPath(roundedRect: size.bounds, cornerWidth: 3, cornerHeight: 3, transform: nil))
        context.fillPath()
    })!

    final class Legacy: View {
        let button = ImageButton()
        override var isFlipped: Bool { true }

        func apply(_ image: CGImage, size: NSSize) {
            button.autohighlight = false
            button.set(image: image, for: .Normal)
            button.sizeToFit(.zero, size, thatFit: true)
            if button.superview == nil {
                addSubview(button)
            }
            button.setFrameOrigin(NSMakePoint(10, 10))
            button.updateLayout()
        }
    }

    final class Images: LoomImageSource {
        var image: CGImage?
        func handles(_ name: String) -> Bool { name.hasPrefix("chatIcon:") }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(image, false)
            return nil
        }
    }

    static func record(_ image: CGImage, size: NSSize) -> Value {
        let icon = image.backingSize
        return .record(LoomRecord([
            "icon": .string("chatIcon:1"), "x": .double(Double((size.width - icon.width) / 2)), "y": .double(Double((size.height - icon.height) / 2)),
            "iconW": .double(Double(icon.width)), "iconH": .double(Double(icon.height)), "w": .double(Double(size.width)), "h": .double(Double(size.height)),
        ]))
    }

    static func variant(_ name: String, _ image: CGImage?) -> LabVariant {
        let image = image ?? stop
        let size = NSMakeSize(40, 40)
        let body = "ZStack(alignment: .topLeading) {\n" + split.body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n    .margin(leading: 10, top: 10)\n}.frame(width: \(Int(width)), height: \(Int(height)))"
        var v = LabVariant(name: name, size: NSSize(width: width, height: height), legacy: { env in
            let view = Legacy(frame: NSRect(x: 0, y: 0, width: width, height: height))
            view.backgroundColor = env.palette.listBackground
            view.apply(image, size: size)
            return view
        }, loom: body, decls: split.decls, state: ["s": record(image, size: size)])
        let images = Images()
        images.image = image
        v.loomImages = images
        return v
    }

    static func variants() -> [LabVariant] {
        [variant("stop", stop), variant("odd", symbol("xmark.circle.fill", 15)), variant("mic", symbol("mic", 17))]
    }
}
