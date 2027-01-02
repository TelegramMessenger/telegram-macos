import Foundation; import PlatformServices
import InputDataUI; import InstantPageDocument; import InstantPageRendering
import LoomApp; import LoomUI; import MessageTypes; import TelegramCore

public final class InstantPageInlineView: InstantPageInlineSurface {
    private var screen: LoomEmbeddedScreen!
    private var source: InstantPageSource?
    private var revision = 0
    var horizontalInset: CGFloat = 0
    private let formulas = ArticleFormulaImages(), registry = LoomHostText(keepsTextForRegistration: true)
    private var pictures: [String: InstantPageMedia] = [:], buttons: [String: InstantPageButton] = [:]
    private var highlights: InstantPageHighlightUpdates<Never>?

    public var canCopy = false {
        didSet { if oldValue != canCopy { screen.set("canCopy", .bool(canCopy)); view.updateNow() } }
    }
    private var uncovered = false
    public var destination: ((String) -> String?)?
    public var openUrl: ((InstantPageUrlItem, Bool) -> Void)?
    public private(set) var height: CGFloat = 0
    public var buttonTapped: ((InstantPageButton) -> Void)?
    public var unsupportedTapped: (() -> Void)?
    public var pressPassed: (() -> Void)?
    public var host: ((LoomMediaSlot) -> (any LoomNativeControl)?)? {
        didSet {
            revision += 1
            screen.set("mediaRevision", .int(revision))
            view.updateNow()
        }
    }

    public var view: any LoomPageView { screen.platformView }

    public init?(account: AnyObject?) {
        guard Thread.isMainThread else { return nil }
        let environment = (account as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment { LoomUIContext(theme: .light, localize: { localizedString($0) }) }
        guard let screen = LoomEmbeddedScreen(.bundled(id: "instantPage.inline", bundle: .module), environment: environment, account: account,
                                              frame: .zero, images: formulas, media: { [weak self] element, _ in self?.host?(element) }, prefetchImages: false, rendersInitially: false, hostTextRegistry: registry) else { return nil }
        self.screen = screen
        view.onWindowChange = { [weak screen] change in
            if case let .attachment(window) = change { screen?.set("thinkingAttached", .bool(window != nil)) }
        }
    }

    public func media(_ name: Substring) -> [InstantPageMedia] {
        guard let source else { return [] }
        if let media = pictures[String(name)] ?? source.audio[String(name)] { return [media] }
        if let drawn = source.drawn[String(name)] {
            return [InstantPageMedia(index: 0, media: drawn.media._asMedia(), webpage: drawn.webpage, url: nil, caption: nil, credit: nil)]
        }
        return name.split(separator: ",").compactMap { Int($0) }.compactMap { source.gallery.indices.contains($0) ? source.gallery[$0] : nil }
    }

    public func update(page: InstantPage, theme: InstantPageTheme, width: CGFloat, limit: CGFloat?) -> (height: CGFloat, bottom: CGFloat, cut: CGFloat?)? {
        uncovered = false
        if let drawn = draw(page: page, theme: theme, width: width, limit: limit) { return drawn }
        func only(_ blocks: [InstantPageBlock]) -> InstantPage { InstantPage(blocks: blocks, media: page.media, isComplete: true, rtl: page.rtl, url: page.url, views: nil) }
        func summary(_ block: InstantPageBlock) -> String { instantPagePreview(only([block]), concealSpoilers: true).text }
        if page.blocks.count <= 512 {
            let web = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Pending(0, nil))
            var remaining = 128, changed = false
            let repaired = page.blocks.map { block -> InstantPageBlock in
                let part = InstantPageSource(page: only([block]), webPage: web, width: width) { _ in (0, "", .zero, false) }
                if part.document(theme: theme, ring: .clear)["partial"] == false && part.formulas.count <= remaining {
                    remaining -= part.formulas.count
                    return block
                }
                changed = true
                let text = summary(block)
                return .paragraph(.plain(text.isEmpty ? "…" : text))
            }
            if changed, let result = draw(page: only(repaired), theme: theme, width: width, limit: limit) { return result }
        }
        let text = page.blocks.prefix(512).map(summary).filter { !$0.isEmpty }.joined(separator: "\n")
        return draw(page: only([.paragraph(.plain(text.isEmpty ? "…" : text))]), theme: theme, width: width, limit: limit)
    }

    private func draw(page: InstantPage, theme: InstantPageTheme, width: CGFloat, limit: CGFloat?) -> (height: CGFloat, bottom: CGFloat, cut: CGFloat?)? {
        guard width.isFinite, width > 0, width <= 65536 else { return nil }
        let width = max(40, width)
        let web = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Pending(0, nil))
        let source = InstantPageSource(page: page, webPage: web, width: width) { button in
            let stack = InstantPageTextStyleStack()
            setupInstantPageTextStyle(stack, theme: theme, attributes: theme.textCategories.paragraph)
            stack.push(.fontSize(14)); stack.push(.semibold)
            let model = InstantPageButtonUIModel(button: button), icon = instantPageButtonActionIcon(model.icon)
            let size = CGSize(width: CGFloat(icon?.width ?? 0) / System.backingScale, height: CGFloat(icon?.height ?? 0) / System.backingScale)
            return (instantPageText(button.text, styleStack: stack).label.line.width, model.icon?.rawValue ?? "", size, model.isEnabled)
        }
        self.source = source; let view = screen.platformView, host = view as PlatformHost
        host.frame.size = CGSize(width: width, height: max(1, host.frame.height))
        var document = source.document(theme: theme, ring: .clear)
        guard document["partial"] == false, source.formulas.count <= 128 else { return nil }
        document["actions"] = true
        document["uncovered"] = .bool(uncovered)
        func buttonTip(_ button: InstantPageButton) -> Value {
            switch button.action {
            case let .url(url), let .urlAuth(url, _), let .openWebView(url, _): return .string(destination?(url) ?? url)
            default: return .null
            }
        }
        var tips: [String: Value] = [:], targets: [String: InstantPageUrlItem] = [:], anchorText: [String: Value] = [:]
        for (row, block) in source.paragraphs.enumerated() {
            guard case let .buttonRow(_, buttons) = block else { continue }
            for (i, button) in buttons.enumerated() { tips["\(row)_\(i)"] = buttonTip(button) }
        }
        document["buttonTips"] = .record(tips)
        let reveal = { [weak self] in
            guard let self, !self.uncovered else { return }
            self.uncovered = true
            _ = self.draw(page: page, theme: theme, width: width, limit: limit)
        }
        screen.onEvent = { [weak self] name, args in
            guard let self else { return }
            if name == "resized", fit() { var above = (self.view as LoomPlatformView).superview; while let host = above { (host as? any LoomPageView)?.invalidateMedia { _ in true }; above = host.superview } }
            if name == "pass" { pressPassed?() } else if name == "unsupported", self.view.window != nil { unsupportedTapped?() }
            if name == "atom", self.view.window != nil, let id = args.first?.asString, let button = buttons[id] { buttonTapped?(button) }
            if name == "revealText" { reveal() }
            guard args.count == 2 else { return }
            if name == "anchorHint", let key = args[0].asString, let text = args[1].asString,
               let frame = self.view.pageRect(id: key), let window = self.view.hostWindow {
                let x = self.view.convert(window.pointerLocation, from: nil).x
                LoomTooltip.show(at: .init(view: self.view, rect: CGRect(x: x, y: frame.minY, width: 0, height: frame.height)), text: text)
            } else if name == "openTarget", let key = args[0].asString, let target = targets[key] {
                openUrl?(target, args[1] != false)
            } else if name == "openUrl", let url = args[0].asString {
                openUrl?(InstantPageUrlItem(url: url, webpageId: ArticleIdentifiers.decodeMediaId(args[1].text)), true)
            } else if name == "button", self.view.window != nil, let row = args[0].asInt, source.paragraphs.indices.contains(row),
                      case let .buttonRow(_, buttons) = source.paragraphs[row], let i = args[1].asInt, buttons.indices.contains(i),
                      InstantPageButtonUIModel(button: buttons[i]).isEnabled { buttonTapped?(buttons[i]) }
        }
        formulas.removeAll()
        let font = theme.textCategories.paragraph
        document["formulas"] = .list(source.formulas.map { latex in
            guard let item = instantPageMathAttachment(latex: latex, fontSize: font.font.size, textColor: font.color, mode: .block) else { return .null }
            return .record(["image": .string(formulas.add(item)), "w": .double(item.rendered.size.width), "h": .double(item.rendered.size.height)])
        })
        registry.removeAll(); pictures.removeAll(); buttons.removeAll()
        screen.set("horizontalInset", .double(Double(horizontalInset)))
        guard screen.handle("prepareTables", [.list(source.blocks), .double(Double(width))]), let requests = screen.slotValue("tableRequests") else { return nil }
        document["tables"] = source.layout(requests, theme: theme, inline: true) { [self] item in
            guard let item, !item.lines.isEmpty else { return .null }
            let id = "shape_\(registry.count)", frames = item.lines.map(item.alignedLineFrame)
            var atoms: [Value] = [], links: [(NSRange, String)] = [], emojis: [(NSRange, String, CGRect)] = []
            var spoilers: [(NSRange, CGRect)] = [], marks: [(CGRect, LoomColor)] = [], hits: [Value] = []
            func point(_ x: CGFloat) -> Value { .double(Double(x)) }
            func hit(_ frame: CGRect, _ link: InstantPageUrlItem? = nil, _ shown: String = "") {
                let key = "\(id)_hit_\(hits.count)"
                if let link { targets[key] = link }
                let tip = link.flatMap { $0.tonAddress == nil ? (destination?($0.url) ?? $0.url) : nil }
                hits.append(.record(["key": .string(key), "x": point(frame.minX), "y": point(frame.minY), "w": point(frame.width), "h": point(frame.height),
                                     "cover": .bool(link == nil), "url": .string(link?.url ?? ""), "shown": .string(shown), "tip": tip.map(Value.string) ?? .null]))
            }
            var ranges: [(InstantPageUrlItem, NSRange)] = []
            item.text.links(in: NSRange(location: 0, length: item.text.length)) { ranges.append(($0, $1)) }
            var cursor = 0
            for (line, frame) in zip(item.lines, frames) {
                func rect(_ r: CGRect) -> CGRect { r.offsetBy(dx: frame.minX, dy: 0) }
                func atom(_ r: CGRect, _ kind: String, _ key: String, _ label: String = "", _ plain: Bool = false) {
                    atoms.append(.record(["x": point(r.minX + frame.minX), "y": point(r.minY), "w": point(r.width), "h": point(r.height),
                                          "kind": .string(kind), "key": .string(key), "label": .string(label), "plain": .bool(plain), "enabled": .bool(buttons[key] != nil),
                                          "tip": buttons[key].map(buttonTip) ?? .null]))
                }
                while cursor < ranges.count && NSMaxRange(ranges[cursor].1) <= line.range.location { cursor += 1 }
                for (link, range) in ranges.dropFirst(cursor) {
                    if range.location >= NSMaxRange(line.range) { break }
                    let part = NSIntersectionRange(range, line.range)
                    guard part.length > 0, uncovered || !line.spoilerItems.contains(where: { NSIntersectionRange($0.range, part).length > 0 }) else { continue }
                    let x = line.line.offset(at: part.location), end = line.line.offset(at: NSMaxRange(part))
                    links.append((part, link.url))
                    hit(CGRect(x: frame.minX + min(x, end), y: frame.minY, width: abs(end - x), height: frame.height), link, (item.text.string as NSString).substring(with: range))
                }
                emojis += line.emojiItems.map { ($0.range, String($0.emoji.fileId), rect($0.frame)) }
                if !uncovered {
                    for spoiler in line.spoilerItems {
                        let area = rect(spoiler.frame)
                        spoilers.append((spoiler.range, area))
                        hit(area)
                    }
                }
                marks += line.markedItems.map { (rect($0.frame), $0.color.cgColor) }
                marks += line.strikethroughItems.map { (CGRect(x: $0.frame.minX + frame.minX, y: $0.frame.minY + floor(frame.height / 2 + 1), width: $0.frame.width, height: 1), $0.color.cgColor) }
                if !line.spoilerItems.isEmpty {
                    let ranges = line.formulaItems.map(\.range) + line.imageItems.map(\.range) + line.buttonItems.map(\.range)
                    if line.spoilerItems.contains(where: { s in ranges.contains { NSIntersectionRange(s.range, $0).length > 0 } }) { return .null }
                }
                for f in line.formulaItems { atom(f.frame, "formula", formulas.add(f.attachment)) }
                for p in line.imageItems {
                    guard let image = source.media[p.id] else { return .null }
                    let key = "picture_\(pictures.count)"
                    pictures[key] = InstantPageMedia(index: 0, media: image._asMedia(), webpage: web, url: nil, caption: nil, credit: nil)
                    atom(p.frame, "image", key)
                }
                for b in line.buttonItems {
                    let key = "\(id)_\(atoms.count)", button = b.attachment
                    if button.isEnabled { buttons[key] = button.button }
                    atom(b.frame, "button", key, button.labelString.string, button.presentation == .plain)
                }
            }
            guard let layout = item.label.hostLayout(lines: item.lines.map(\.line), origins: frames.map { CGPoint(x: $0.minX, y: $0.maxY) }, size: item.frame.size,
                    lineHeight: frames[0].height, paletteIdentity: 0, fills: marks, spoilers: spoilers, emojis: emojis, onSpoilerReveal: reveal)?.withLinks(links, paletteIdentity: 0).withFixedColors(),
                  layout.supported, let generation = registry.admit([(id, layout)])?.first else { return .null }
            if spoilers.isEmpty {
                for name in item.anchors.keys where anchorText[name] == nil { anchorText[name] = .string(item.text.string) }
            }
            let font = item.text.spans.first?.font
            return .record(["spans": LoomHostText.spans(id: id, generation: generation, text: item.text.string), "atoms": .list(atoms), "hits": .list(hits),
                            "overTop": point(max(0, (font?.ascender ?? 0) - (font?.capHeight ?? 0))), "overBottom": point(max(0, -(font?.descender ?? 0))),
                            "w": point(item.frame.width), "h": point(item.frame.height), "mid": point(frames[0].midY), "ends": .list(frames.map { point($0.maxY) })])
        }
        document["anchorText"] = .record(anchorText)
        var blocks = source.blocks
        while case let .record(b)? = blocks.last, b["kind"] == "text", let id = b["id"]?.asString,
              case let .record(tables)? = document["tables"], case let .record(shaped)? = tables[id], shaped["imageOverflow"] == true { blocks.removeLast() }
        document["blocks"] = .list(blocks)
        screen.set("width", .double(Double(width))); screen.set("page", .record(document))
        view.updateNow()
        let bottom = view.measurePage(in: CGSize(width: width, height: .infinity)).height
        if blocks.isEmpty, bottom == 0, page.blocks.allSatisfy({ if case .channelBanner(nil) = $0 { true } else { false } }) { (height, host.frame.size.height) = (0, 0); return (0, 0, nil) }
        guard bottom.isFinite, case let .record(last)? = blocks.last, let tail = last["trailing"]?.asFiniteDouble,
              bottom > 0 || (bottom == 0 && page.blocks.allSatisfy({ switch $0 { case .anchor, .unsupported, .channelBanner: true; default: false } })) else { return nil }
        (height, host.frame.size) = (bottom, CGSize(width: width, height: bottom))
        view.updateNow()
        highlights = InstantPageHighlightUpdates(source.codeHighlights) { [weak self] in _ = self?.draw(page: page, theme: theme, width: width, limit: limit) }
        guard let limit, bottom > limit else { return (bottom + tail, bottom, nil) }
        let found = screen.handle("measureCut", [.double(limit)]) ? screen.slotValue("cutHeight")?.asFiniteDouble ?? 0 : 0
        return (bottom + tail, bottom, min(bottom, found > 0 && found <= limit + 2 ? CGFloat(found) : limit))
    }

    private func fit() -> Bool {
        view.updateNow()
        let host = view as PlatformHost, width = host.frame.width
        let measured = ceil(view.measurePage(in: CGSize(width: width, height: .infinity)).height)
        guard measured.isFinite, measured > 0 else { return false }
        (height, host.frame.size) = (measured, CGSize(width: width, height: measured))
        view.updateNow()
        return true
    }
}
