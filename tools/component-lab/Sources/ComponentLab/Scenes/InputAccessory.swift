import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum InputAccessoryScene: LabScene {
    static let name = "inputaccessory"
    static let summary = "The chat input's reply/edit/forward panel chrome: ChatInputAccessory's dismiss ImageButton against chat.input.accessory.loom (S-404); the panel content is the same legacy ChatAccessoryView on both sides"

    static let width: CGFloat = 380

    static var accessoryFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ChatUI/Sources/ChatUI/Loom/chat.input.accessory.loom")
    }

    static let split: (decls: String, body: String) = {
        let source = (try? String(contentsOf: accessoryFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nZStack(") else { return ("", "") }
        let decls = source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") || $0.hasPrefix("meta background") }.joined(separator: "\n")
        return (decls, String(source[source.index(after: range.lowerBound)...]))
    }()

    static let dismiss: CGImage = {
        let side = 48
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setStrokeColor(CGColor(srgbRed: 0.55, green: 0.58, blue: 0.62, alpha: 1))
        ctx.setLineWidth(3)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 14, y: 14)); ctx.addLine(to: CGPoint(x: 34, y: 34))
        ctx.move(to: CGPoint(x: 34, y: 14)); ctx.addLine(to: CGPoint(x: 14, y: 34))
        ctx.strokePath()
        return ctx.makeImage()!
    }()

    final class Images: LoomImageSource {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
        func handles(_ name: String) -> Bool { name.hasPrefix("chatAccessory:") }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(image, false)
            return nil
        }
    }

    final class Legacy: View {
        let dismiss = ImageButton()
        let container = Button()
        var image: CGImage?

        func apply(height: CGFloat, image: CGImage) {
            self.image = image
            if container.superview == nil {
                addSubview(container)
                addSubview(dismiss)
                dismiss.set(image: image, for: .Normal)
                _ = dismiss.sizeToFit()
                dismiss.set(handler: { _ in }, for: .Click)
                container.set(handler: { _ in }, for: .Click)
                container.contextMenu = { nil }
            }
            setFrameSize(NSMakeSize(width, height))
            container.frame = NSMakeRect(10, 0, width - 10, height)
            dismiss.frame = dismiss.centerFrameY(x: width - dismiss.frame.width - 6)
        }

        var width: CGFloat { InputAccessoryScene.width }
    }

    static func state(height: CGFloat) -> [String: Value] {
        ["acc": .record(LoomRecord([
            "width": .double(Double(width)), "height": .double(Double(height)), "dismiss": .string("chatAccessory:dismiss"),
            "dismissX": .double(Double(width - 24 - 6)), "dismissY": .double(Double(round((height - 24) / 2))),
            "dismissW": .double(24), "dismissH": .double(24), "hasTap": .bool(true), "dismissLabel": .string("Discard prepared content"),
        ]))]
    }

    static func variant(_ name: String, height: CGFloat, update: CGFloat) -> LabVariant {
        var v = LabVariant(name: name, size: NSSize(width: width, height: height), legacy: { env in
            let view = Legacy(frame: NSRect(x: 0, y: 0, width: width, height: height))
            view.backgroundColor = env.palette.listBackground
            view.apply(height: height, image: dismiss)
            return view
        }, loom: split.body, decls: split.decls, state: state(height: height))
        v.perfLegacyUpdate = { view in
            guard let view = view as? Legacy, let image = view.image else { return }
            view.apply(height: update, image: image)
        }
        v.perfLegacyRevert = { view in
            guard let view = view as? Legacy, let image = view.image else { return }
            view.apply(height: height, image: image)
        }
        v.perfLoomUpdate = state(height: update)
        v.loomImages = Images(dismiss)
        return v
    }

    static let accent = NSColor(srgbRed: 0x3e / 255, green: 0x88 / 255, blue: 0xf7 / 255, alpha: 1)

    static func layouts(_ palette: ColorPalette, header: String, message: String) -> (TextViewLayout, TextViewLayout) {
        let h = TextViewLayout(.initialize(string: header, color: accent, font: .medium(.text)), maximumNumberOfLines: 1)
        let m = TextViewLayout(.initialize(string: message, color: palette.text, font: .normal(.text)), maximumNumberOfLines: 1)
        h.measure(width: width - 10 - 8 - 6)
        m.measure(width: width - 10 - 8 - 6)
        return (h, m)
    }

    static let lineImage: CGImage = {
        let context = DrawingContext(size: NSMakeSize(2, 38), scale: 2, clear: true)
        context.withFlippedContext { ctx in
            drawBlockQuoteLine(ctx: ctx, blockFrame: CGRect(x: 0, y: 0, width: 3, height: 38), radius: 3, lineWidth: 3, tintColor: accent, secondaryTintColor: nil, tertiaryTintColor: nil)
        }
        return context.generateImage()!
    }()

    final class ContentImages: LoomImageSource {
        func handles(_ name: String) -> Bool { name.hasPrefix("chatAccessory:") }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(name.hasPrefix("chatAccessory:line:") ? lineImage : dismiss, false)
            return nil
        }
    }

    final class LegacyContent: View {
        let chrome = Legacy(frame: .zero)
        let content = Button()
        let backing = SimpleLayer()
        let dash = DashLayer()
        let header = TextViewLayer()
        let message = TextViewLayer()

        func apply(_ texts: (TextViewLayout, TextViewLayout), palette: ColorPalette) {
            if chrome.superview == nil {
                backgroundColor = palette.listBackground
                chrome.backgroundColor = .clear
                chrome.apply(height: 38, image: dismiss)
                content.frame = NSMakeRect(10, 0, width - 10, 38)
                addSubview(content, positioned: .below, relativeTo: nil)
                addSubview(chrome)
                chrome.frame = bounds
                content.layer?.addSublayer(backing)
                content.layer?.addSublayer(dash)
                for layer in [header, message] {
                    layer.anchorPoint = .zero
                    layer.zPosition = 1
                    layer.contentsScale = 2
                    content.layer?.addSublayer(layer)
                }
                backing.frame = content.bounds
                dash.frame = NSMakeRect(0, 0, 2, 38)
                dash.cornerRadius = 1
                dash.contentsScale = 2
            }
            dash.colors = .init(main: accent)
            header.update(texts.0)
            message.update(texts.1)
            header.bounds = CGRect(origin: .zero, size: header.textSize).insetBy(dx: -2, dy: -3)
            header.position = CGPoint(x: 8 - 2, y: 2 - 3)
            message.bounds = CGRect(origin: .zero, size: message.textSize).insetBy(dx: -2, dy: -3)
            message.position = CGPoint(x: 8 - 2, y: 2 + texts.0.layoutSize.height - 3)
        }

        var width: CGFloat { InputAccessoryScene.width }
    }

    static func spans(_ text: String, size: Double, weight: String, color: String) -> Value {
        .list([.record(LoomRecord(["text": .string(text), "size": .double(size), "weight": .string(weight), "color": .string(color)]))])
    }

    static func contentState(_ texts: (TextViewLayout, TextViewLayout), header: String, message: String, textColor: String) -> [String: Value] {
        var state = state(height: 38)
        guard case var .record(acc)? = state["acc"] else { return state }
        acc["content"] = .record(LoomRecord([
            "line": .string("chatAccessory:line:1:76"), "lineX": .double(10), "lineY": .double(0), "lineH": .double(38),
            "header": spans(header, size: 13, weight: "medium", color: "#3e88f7ff"), "headerX": .double(18), "headerY": .double(2), "headerW": .double(Double(texts.0.layoutSize.width)),
            "message": spans(message, size: 13, weight: "regular", color: textColor), "messageX": .double(18), "messageY": .double(Double(2 + texts.0.layoutSize.height)), "messageW": .double(Double(texts.1.layoutSize.width)),
            "quote": .string(""), "quoteX": .double(0), "quoteY": .double(0), "quoteW": .double(0), "quoteH": .double(0), "label": .string(header + ". " + message),
        ]))
        state["acc"] = .record(acc)
        return state
    }

    static func contentVariant() -> LabVariant {
        let header = "Reply to Alice Cooper", message = "See you tomorrow at the station, the train leaves at nine sharp"
        let header2 = "Edit Message", message2 = "Meet me at the bridge after work, bring the tickets"
        let day = layouts(whitePalette, header: header, message: message)
        let day2 = layouts(whitePalette, header: header2, message: message2)
        var v = LabVariant(name: "content", size: NSSize(width: width, height: 38), legacy: { env in
            let view = LegacyContent(frame: NSRect(x: 0, y: 0, width: width, height: 38))
            view.apply(layouts(env.palette, header: header, message: message), palette: env.palette)
            return view
        }, loom: split.body, decls: split.decls, state: contentState(day, header: header, message: message, textColor: "#000000ff"))
        v.perfLegacyUpdate = { view in (view as? LegacyContent)?.apply(day2, palette: whitePalette) }
        v.perfLegacyRevert = { view in (view as? LegacyContent)?.apply(day, palette: whitePalette) }
        v.perfLoomUpdate = contentState(day2, header: header2, message: message2, textColor: "#000000ff")
        v.loomImages = ContentImages()
        return v
    }

    static func variants() -> [LabVariant] {
        [variant("reply", height: 38, update: 54), contentVariant()]
    }
}
