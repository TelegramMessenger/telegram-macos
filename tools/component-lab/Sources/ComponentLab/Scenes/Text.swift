import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum TextScene: LabScene {
    static let name = "text"
    static let summary = "TGUIKit TextView (TextViewLayout) vs Loom Text (K-001)"

    static let short = "Send Message"
    static let paragraph = "Telegram is a cloud-based messaging app with a focus on speed and security. It lets you send messages, photos, videos and files of any type, and create groups for up to 200,000 people or channels for broadcasting to unlimited audiences."

    static func host(_ view: NSView, size: NSSize) -> NSView {
        let container = LabCanvas(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.addSubview(view)
        return container
    }

    enum Select {
        case events
        case drag(CGPoint, CGPoint)
        case word(CGPoint)
        case paragraph(CGPoint)
    }

    static func textView(_ env: LabEnv, size: NSSize, string: NSAttributedString, width: CGFloat = .greatestFiniteMagnitude, lines: Int32 = INT32_MAX, alignment: NSTextAlignment = .left, origin: NSPoint = NSPoint(x: 20, y: 20), centerIn: CGFloat? = nil, select: Select? = nil) -> NSView {
        let layout = TextViewLayout(string, maximumNumberOfLines: lines, alignment: alignment, selectText: env.palette.selectText)
        layout.measure(width: width)
        let view = TextView()
        view.isSelectable = select != nil
        var o = origin
        if let w = centerIn { o.x += ((w - layout.layoutSize.width) / 2).rounded() }
        view.update(layout, origin: o)
        if let select {
            let local = { (p: CGPoint) in CGPoint(x: p.x - o.x, y: p.y - o.y) }
            switch select {
            case .events: break
            case let .drag(a, b): layout.selectedRange.range = layout.selectedRange(startPoint: local(a), currentPoint: local(b))
            case let .word(p): layout.selectWord(at: local(p))
            case let .paragraph(p): layout.selectAll(at: local(p))
            }
            view.needsDisplay = true
        }
        return host(view, size: size)
    }

    static func attr(_ env: LabEnv, _ s: String, _ font: NSFont, color: NSColor? = nil) -> NSAttributedString {
        NSAttributedString.initialize(string: s, color: color ?? env.palette.text, font: font)
    }

    static func wrap(_ body: String, size: NSSize) -> String {
        "ZStack(alignment: .topLeading) { VStack(alignment: .leading, spacing: 0) { \(body) }.padding(leading: 20, top: 20) }.frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static func retext(_ string: String, font: NSFont, width: CGFloat) -> (NSView) -> Void {
        return { root in
            func visit(_ v: NSView) {
                if let t = v as? TextView, let old = t.textLayout {
                    let color = old.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
                    let layout = TextViewLayout(NSAttributedString.initialize(string: string, color: color, font: font), maximumNumberOfLines: old.maximumNumberOfLines, alignment: .left)
                    layout.measure(width: width)
                    t.update(layout)
                }
                v.subviews.forEach(visit)
            }
            visit(root)
        }
    }

    static let long: String = {
        var s = ""
        while s.count < 10_000 { s += paragraph + " " }
        return String(s.prefix(10_000))
    }()

    static func variants() -> [LabVariant] {
        var out: [LabVariant] = []
        let line = NSSize(width: 240, height: 60)
        out.append(LabVariant(name: "regular-13", size: line, legacy: { textView($0, size: line, string: attr($0, short, .normal(13))) }, loom: wrap("Text(title).font(size: 13)", size: line), decls: "state title = \"\(short)\"", perfLegacyUpdate: retext("Message Sent", font: .normal(13), width: .greatestFiniteMagnitude), perfLegacyRevert: retext(short, font: .normal(13), width: .greatestFiniteMagnitude), perfLoomUpdate: ["title": .string("Message Sent")]))
        out.append(LabVariant(name: "medium-13", size: line, legacy: { textView($0, size: line, string: attr($0, short, .medium(13))) }, loom: wrap("Text(\"\(short)\").font(size: 13, weight: \"medium\")", size: line)))
        out.append(LabVariant(name: "regular-14", size: line, legacy: { textView($0, size: line, string: attr($0, short, .normal(14))) }, loom: wrap("Text(\"\(short)\").font(size: 14)", size: line)))
        out.append(LabVariant(name: "semibold-15", size: line, legacy: { textView($0, size: line, string: attr($0, short, .semibold(15))) }, loom: wrap("Text(\"\(short)\").font(size: 15, weight: \"semibold\")", size: line)))
        out.append(LabVariant(name: "secondary-12", size: line, legacy: { textView($0, size: line, string: attr($0, short, .normal(12), color: $0.palette.grayText)) }, loom: wrap("Text(\"\(short)\").font(size: 12).foreground(.secondary)", size: line)))
        let block = NSSize(width: 360, height: 160)
        out.append(LabVariant(name: "paragraph", size: block, legacy: { textView($0, size: block, string: attr($0, paragraph, .normal(13)), width: 320) }, loom: wrap("VStack(alignment: .leading) { Text(body).font(size: 13) }.frame(width: 320)", size: block), decls: "state body = \"\(paragraph)\"", perfLegacyUpdate: retext(String(paragraph.reversed()), font: .normal(13), width: 320), perfLoomUpdate: ["body": .string(String(paragraph.reversed()))]))
        let tall = NSSize(width: 360, height: 3600)
        out.append(LabVariant(name: "long-10k", size: tall, legacy: { textView($0, size: tall, string: attr($0, long, .normal(13)), width: 320) }, loom: wrap("VStack(alignment: .leading) { Text(body).font(size: 13) }.frame(width: 320)", size: tall), decls: "state body = \"\(long)\"", perfLegacyUpdate: retext(String(long.reversed()), font: .normal(13), width: 320), perfLoomUpdate: ["body": .string(String(long.reversed()))]))
        out.append(LabVariant(name: "truncated", size: line, legacy: { textView($0, size: line, string: attr($0, paragraph, .normal(13)), width: 200, lines: 1) }, loom: wrap("Text(\"\(paragraph)\").font(size: 13).lineLimit(1).frame(width: 200)", size: line)))
        out.append(LabVariant(name: "two-lines", size: NSSize(width: 360, height: 80), legacy: { textView($0, size: NSSize(width: 360, height: 80), string: attr($0, paragraph, .normal(13)), width: 320, lines: 2) }, loom: wrap("Text(\"\(paragraph)\").font(size: 13).lineLimit(2).frame(width: 320)", size: NSSize(width: 360, height: 80))))
        out.append(LabVariant(name: "center", size: block, legacy: { textView($0, size: block, string: attr($0, paragraph, .normal(13)), width: 320, alignment: .center, centerIn: 320) }, loom: wrap("Text(\"\(paragraph)\").font(size: 13).textAlign(.center).frame(width: 320)", size: block)))
        let valueSize = NSSize(width: 400, height: 60)
        for (name, value) in [("right-ios", "iOS 26.1"), ("right-macos", "macOS 26.1"), ("right-app", "Telegram iOS 12.1"), ("right-ip", "192.0.2.55")] {
            out.append(LabVariant(name: name, size: valueSize, legacy: { env in
                let layout = TextViewLayout(attr(env, value, .normal(14), color: env.palette.grayText), alignment: .right)
                layout.measure(width: 300)
                let view = TextView()
                view.update(layout, origin: NSPoint(x: valueSize.width - 14 - layout.layoutSize.width, y: 20))
                return host(view, size: valueSize)
            }, loom: "ZStack(alignment: .topLeading) { HStack(spacing: 0) { Spacer(); Text(\"\(value)\").font(size: 14).color(.secondary).textAlign(.trailing) }.padding(trailing: 14, top: 20).frame(width: \(Int(valueSize.width))) }.frame(width: \(Int(valueSize.width)), height: \(Int(valueSize.height))).background(.card)"))
        }
        for (name, title, value) in [("right-row-os", "OS", "iOS 26.1"), ("right-row-version", "Version", "12.1"), ("right-row-ip", "IP Address", "192.0.2.55")] {
            out.append(LabVariant(name: name, size: valueSize, legacy: { env in
                let layout = TextViewLayout(attr(env, value, .normal(14), color: env.palette.grayText), alignment: .right)
                layout.measure(width: 300)
                let view = TextView()
                view.update(layout, origin: NSPoint(x: valueSize.width - 14 - layout.layoutSize.width, y: 20))
                return host(view, size: valueSize)
            }, loom: "ZStack(alignment: .topLeading) { HStack(spacing: 0) { RowTitle(text: \"\(title)\").lineLimit(1); Spacer().frame(minWidth: 10); Text(\"\(value)\").font(.row).color(.secondary).textAlign(.trailing).lineLimit(0) }.padding(h: 14).padding(top: 20).fillWidth() }.frame(width: \(Int(valueSize.width)), height: \(Int(valueSize.height))).background(.card)"))
        }
        let heading = NSSize(width: 340, height: 80)
        for (name, center) in [("center-heading", "pixelCenter()"), ("center-heading-round", "pixelCenter(\"round\")")] {
            out.append(LabVariant(name: name, size: heading, legacy: { env in
                let text = NSMutableAttributedString()
                text.append(attr(env, "Auction", .medium(15)))
                text.append(attr(env, "\n", .medium(15)))
                text.append(attr(env, "Join the battle for exclusive gifts.", .normal(13), color: env.palette.grayText))
                let layout = TextViewLayout(text, alignment: .center)
                layout.measure(width: heading.width - 40)
                let view = TextView()
                view.update(layout, origin: NSPoint(x: ((heading.width - layout.layoutSize.width) / 2).rounded(), y: 20))
                return host(view, size: heading)
            }, loom: "ZStack(alignment: .topLeading) { VStack(spacing: 0, alignment: .center) { Text { Span(\"Auction\"); Span(\"\\n\"); Span(\"Join the battle for exclusive gifts.\").font(size: 13, weight: .regular).color(.secondary) }.font(size: 15, weight: .medium).color(.text).textAlign(.center) }.padding(h: 20, top: 20).fillWidth().\(center) }.frame(width: \(Int(heading.width)), height: \(Int(heading.height))).background(.card)"))
        }
        let a = CGPoint(x: 60, y: 27), b = CGPoint(x: 210, y: 45), w = CGPoint(x: 133, y: 44)
        let sel = "VStack(alignment: .leading) { Text(\"\(paragraph)\").font(size: 13).selectable() }.frame(width: 320)"
        out.append(LabVariant(name: "select-drag", size: block, legacy: { textView($0, size: block, string: attr($0, paragraph, .normal(13)), width: 320, select: .events) }, loom: wrap(sel, size: block), inputs: [.drag(a, b, clicks: 1)], tgWindow: true))
        out.append(LabVariant(name: "select-word", size: block, legacy: { textView($0, size: block, string: attr($0, paragraph, .normal(13)), width: 320, select: .events) }, loom: wrap(sel, size: block), inputs: [.drag(w, w, clicks: 1), .drag(w, w, clicks: 2)], tgWindow: true))
        out.append(LabVariant(name: "select-paragraph", size: block, legacy: { textView($0, size: block, string: attr($0, paragraph, .normal(13)), width: 320, select: .events) }, loom: wrap(sel, size: block), inputs: [.drag(w, w, clicks: 1), .drag(w, w, clicks: 2), .drag(w, w, clicks: 3)], tgWindow: true))
        func legacyRightClick(_ root: NSView) {
            func visit(_ v: NSView) {
                if let tv = v as? TextView, let layout = tv.textLayout {
                    let p = tv.convert(w, from: root)
                    if !layout.selectedRange.hasSelectText || layout.selectedRange.range.length == 0 { layout.selectWord(at: p) }
                    _ = layout.link(at: p)
                    tv.setNeedsDisplayLayer()
                }
                v.subviews.forEach(visit)
            }
            visit(root)
            root.window?.displayIfNeeded()
        }
        func loomRightClick(_ view: NSView) {
            guard let lv = view as? LoomView, let window = lv.window else { return }
            var texts: [Element] = []
            lv.runtime.root.forEachDescendant { if $0.kind == .text { texts.append($0) } }
            for e in texts {
                let r = lv.rect(of: e)
                let p = lv.convert(NSPoint(x: r.minX + w.x - 20, y: r.minY + w.y - 20), to: nil)
                if let event = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    lv.rightMouseDown(with: event)
                }
            }
            lv.updateNow()
            window.displayIfNeeded()
        }
        let menuSelectable = "VStack(alignment: .leading) { Text(\"\(paragraph)\").font(size: 13).selectable().onLink { emit(\"link\", url) } }.frame(width: 320)"
        let menuPlain = "VStack(alignment: .leading) { Text(\"\(paragraph)\").font(size: 13).onLink { emit(\"link\", url) } }.frame(width: 320)"
        out.append(LabVariant(name: "menu-word", size: block, legacy: { textView($0, size: block, string: attr($0, paragraph, .normal(13)), width: 320, select: .events) }, loom: wrap(menuSelectable, size: block), inputs: [.act(legacy: legacyRightClick, loom: loomRightClick)], perfLegacyUpdate: legacyRightClick, perfLoomAction: loomRightClick, tgWindow: true, loomSetup: { $0.textMenu = { _, _ in } }))
        out.append(LabVariant(name: "menu-plain", size: block, legacy: { textView($0, size: block, string: attr($0, paragraph, .normal(13)), width: 320) }, loom: wrap(menuPlain, size: block), inputs: [.act(legacy: legacyRightClick, loom: loomRightClick)], perfLegacyUpdate: legacyRightClick, perfLoomAction: loomRightClick, tgWindow: true, loomSetup: { $0.textMenu = { _, _ in } }))
        let wide = NSSize(width: 360, height: 60)
        let code = "Your code is 123456, do not share it."
        let spoilerRange = NSRange(location: 13, length: 6)
        func spoiled(_ env: LabEnv, revealed: Bool) -> NSView {
            let text = NSMutableAttributedString(attributedString: attr(env, code, .normal(13)))
            text.addAttribute(TextInputAttributes.spoiler, value: true, range: spoilerRange)
            let layout = TextViewLayout(text, alignment: .left, selectText: env.palette.selectText, spoilerColor: env.palette.text, isSpoilerRevealed: revealed)
            layout.measure(width: 320)
            let view = TextView()
            view.isSelectable = false
            view.update(layout, origin: NSPoint(x: 20, y: 20))
            return host(view, size: wide)
        }
        let spoilerText = "Text(\"Your code is ||123456||, do not share it.\").font(size: 13).markdown(.rich)"
        let tap = CGPoint(x: 120, y: 28)
        out.append(LabVariant(name: "spoiler-hidden", size: wide, legacy: { spoiled($0, revealed: false) }, loom: wrap(spoilerText, size: wide), hideParticles: true))
        out.append(LabVariant(name: "spoiler-revealed", size: wide, legacy: { spoiled($0, revealed: true) }, loom: wrap(spoilerText, size: wide), inputs: [.drag(tap, tap, clicks: 1)], hideParticles: true))
        out.append(LabVariant(name: "spoiler-reveal", size: wide, legacy: { spoiled($0, revealed: false) }, loom: wrap(spoilerText, size: wide), animate: .drag(tap, tap, clicks: 1), hideParticles: true, tgWindow: true))
        let emojiText = "Great job 👍 see you 🎉 soon"
        func emojis(_ env: LabEnv, overlay: Bool) -> NSView {
            let text = NSMutableAttributedString(attributedString: attr(env, emojiText, .normal(13)))
            let ns = emojiText as NSString
            for (i, e) in ["👍", "🎉"].enumerated() { text.addAttribute(TextInputAttributes.embedded, value: "emoji:\(i)", range: ns.range(of: e)) }
            let layout = TextViewLayout(text, alignment: .left, selectText: env.palette.selectText)
            layout.measure(width: 320)
            let view = TextView()
            view.isSelectable = false
            view.update(layout, origin: NSPoint(x: 20, y: 20))
            if overlay {
                view.layer?.masksToBounds = false
                for item in layout.embeddedItems {
                    let l = CALayer()
                    l.contents = env.images.image("lab.circle.accent")
                    l.contentsGravity = .resize
                    l.frame = item.rect
                    view.layer?.addSublayer(l)
                }
            }
            return host(view, size: wide)
        }
        for (name, string, size) in [("color-emoji-13", "Hello 👋 there", 13), ("color-emoji-14", "Hello 👋 there", 14), ("color-emoji-15", "Hello 👋 there", 15), ("color-emoji-only", "👋🎉", 13)] {
            out.append(LabVariant(name: name, size: line, legacy: { textView($0, size: line, string: attr($0, string, .normal(CGFloat(size)))) }, loom: wrap("Text(\"\(string)\").font(size: \(size))", size: line)))
        }
        out.append(LabVariant(name: "emoji", size: wide, legacy: { emojis($0, overlay: true) }, loom: wrap("Text { Span(\"Great job \"); Span(\"👍\").emoji(\"0\"); Span(\" see you \"); Span(\"🎉\").emoji(\"1\"); Span(\" soon\") }.font(size: 13)", size: wide)))
        func label(_ env: LabEnv, _ text: String, lines: Int, width: CGFloat?) -> NSView {
            let l = TextViewLabel()
            l.linesCount = lines
            l.attributedString = attr(env, text, .normal(13))
            l.sizeToFit()
            l.frame = NSRect(x: 20, y: 20, width: width ?? l.frame.width, height: l.frame.height)
            return host(l, size: block)
        }
        out.append(LabVariant(name: "label-line", size: block, legacy: { label($0, paragraph, lines: 1, width: 200) }, loom: wrap("VStack(alignment: .leading) { Text(\"\(paragraph)\").font(size: 13).lineLimit(1) }.frame(width: 200)", size: block)))
        out.append(LabVariant(name: "label-short", size: block, legacy: { label($0, short, lines: 1, width: nil) }, loom: wrap("Text(\"\(short)\").font(size: 13).padding(leading: 2, trailing: 2)", size: block)))
        func quote(_ env: LabEnv) -> NSView {
            if NSImage(named: "Icon_Quote") == nil, let icon = LabImages.asset("Telegram-Mac/Assets.xcassets/Icon_Quote.imageset/ic_quote_10@2x.png") {
                let image = NSImage(cgImage: icon, size: NSSize(width: 10, height: 10))
                image.setName("Icon_Quote")
            }
            let text = NSMutableAttributedString(attributedString: attr(env, paragraph, .normal(13)))
            text.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 0, colors: .init(main: env.palette.accent), space: 4), range: NSRange(location: 0, length: text.length))
            let layout = TextViewLayout(text, alignment: .left, selectText: env.palette.selectText)
            layout.measure(width: 320)
            let view = TextView()
            view.isSelectable = false
            view.update(layout, origin: NSPoint(x: 20, y: 20))
            return host(view, size: NSSize(width: 360, height: 200))
        }
        out.append(LabVariant(name: "quote", size: NSSize(width: 360, height: 200), legacy: { quote($0) }, loom: wrap("VStack(alignment: .leading) { Quote(text: \"\(paragraph)\") }.frame(width: 320)", size: NSSize(width: 360, height: 200))))
        let codeText = "func greet(name: String) -> String {\n    return \"Hello, \\(name)\"\n}"
        func codeBlock(_ env: LabEnv) -> NSView {
            for (name, path) in [("Icon_CopyCode", "Telegram-Mac/Assets.xcassets/Icon_CopyCode.imageset/copy_16@2x.png")] where NSImage(named: name) == nil {
                if let icon = LabImages.asset(path) { NSImage(cgImage: icon, size: NSSize(width: icon.width / 2, height: icon.height / 2)).setName(name) }
            }
            let text = NSMutableAttributedString(attributedString: attr(env, codeText, .code(13)))
            let header = TextNode.layoutText(.initialize(string: "swift", color: env.palette.accent, font: .medium(13)), nil, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
            text.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 0, colors: .init(main: env.palette.accent, secondary: nil, tertiary: env.palette.isDark ? .black : env.palette.accent), isCode: true, space: 4, header: header), range: NSRange(location: 0, length: text.length))
            let layout = TextViewLayout(text, alignment: .left, selectText: env.palette.selectText)
            layout.measure(width: 320)
            let view = TextView()
            view.isSelectable = false
            view.update(layout, origin: NSPoint(x: 20, y: 20))
            return host(view, size: NSSize(width: 360, height: 160))
        }
        let codeLoom = codeText.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
        out.append(LabVariant(name: "code", size: NSSize(width: 360, height: 160), legacy: { codeBlock($0) }, loom: wrap("VStack(alignment: .leading) { CodeBlock(code: \"\(codeLoom)\", language: \"swift\", fill: color(light: \"accent\", dark: \"black\")) }.frame(width: 320)", size: NSSize(width: 360, height: 160))))
        let shimmerOn: (NSView) -> Void = { root in
            func visit(_ v: NSView) {
                (v as? TextView)?.setIsTextShimmering(true)
                v.subviews.forEach(visit)
            }
            visit(root)
        }
        out.append(LabVariant(name: "shimmer", size: line, legacy: { textView($0, size: line, string: attr($0, "Thinking about it…", .normal(13))) }, loom: wrap("Text(\"Thinking about it…\").font(size: 13).mask(on ? \"shimmer\" : \"\")", size: line), decls: "state on = false", animate: .update, perfLegacyUpdate: shimmerOn, perfLoomUpdate: ["on": .bool(true)]))
        return out
    }
}
