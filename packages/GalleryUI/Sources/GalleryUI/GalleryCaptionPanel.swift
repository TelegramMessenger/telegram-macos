import InlineStickerLayer
import InputDataUI
import Foundation; import InputTextView
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramTheme
import PlatformServices; import Colors; import FoundationUtils

enum GalleryCaptionScroll {
    static let inset: CGFloat = 5

    static func panelSize(content: CGSize) -> CGSize {
        CGSize(width: content.width + inset * 2, height: min(120, content.height) + inset * 2)
    }

    static func documentHeight(content: CGSize) -> CGFloat {
        content.height + inset * 2
    }

    static func contentRect(content: CGSize, offset: CGFloat, top: CGFloat = 0) -> CGRect {
        CGRect(x: inset, y: top + inset - offset, width: content.width, height: content.height)
    }
}

enum GalleryCaptionFold {
    static func target(base: CGRect, delta: CGFloat) -> CGRect {
        var rect = base.offsetBy(dx: 0, dy: delta)
        rect.size.height += delta
        return rect
    }

    static func insets(of box: CGRect, in union: CGRect) -> (top: CGFloat, bottom: CGFloat) {
        (union.maxY - box.maxY, box.minY - union.minY)
    }
}

final class GalleryCaptionPanel {
    private let screen: LoomEmbeddedScreen
    private let registry: LoomHostText
    private let images: GalleryCaptionImages
    private var message: GalleryMessageCaption?
    private var photo: GalleryPhotoCaption?
    private var serials: [Int] = []
    private var layouts: [GalleryCaptionSectionLayout] = []
    private var shownFades = Set<Int>()
    private var sectionCounter = 0
    private var fadeGeneration = 0
    private var foldGeneration = 0
    private var isFolding = false
    private var foldTarget: CGRect?
    private var boxTop: CGFloat = 0
    private var pendingCopy: (() -> Void)?
    var revealBlockAtIndex: ((Int) -> Void)?

    var view: LoomView { screen.view }

    init?(context: any AccountContextProtocol) {
        let registry = LoomHostText(limit: 520, keepsTextForRegistration: true)
        let images = GalleryCaptionImages(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let libraries = LoomLibraries([])
        var linkValue: ((String) -> Any?)?
        libraries.linkValue = { linkValue?($0) }
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "gallery.caption", bundle: .module), environment: environment, account: context, frame: CGRect(x: 0, y: 0, width: 200, height: 100), libraries: libraries, images: images, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false, hostTextRegistry: registry) else {
            return nil
        }
        self.screen = screen
        self.registry = registry
        self.images = images
        screen.externalScroll = { [weak self] event in
            if let self {
                _ = self.screen.view.runtime.handle("wheel", [
                    .double(event.scrollingDeltaY), .double(self.view.frame.height),
                    .double(self.documentHeight), .double(self.scrollOffset), .bool(self.isFolding),
                ])
            }
            return true
        }
        screen.onEvent = { [weak self] event, args in
            self?.handle(event, args)
        }
        screen.view.textMenu = { [weak self] _, request in
            self?.showTextMenu(request)
        }
        screen.view.originalTextForCopy = { [weak self] element in
            self?.section(textId: element.style.id)?.content.original
        }
        linkValue = { [weak self] target in
            self?.link(target)?.value
        }
        publish(animated: false)
    }

    var layoutFrame: CGRect {
        foldTarget ?? view.frame
    }

    var hasContent: Bool {
        message != nil || photo != nil
    }

    var contentSize: CGSize {
        message?.size ?? photo?.size ?? .zero
    }

    var documentHeight: CGFloat {
        GalleryCaptionScroll.documentHeight(content: contentSize)
    }

    var scrollOffset: CGFloat {
        CGFloat(screen.view.runtime.value(of: "offset")?.asDouble ?? 0)
    }

    func waitForIdle(pointerOnMedia: Bool) { screen.handle("waitForIdle", [.bool(pointerOnMedia)]) }

    func containsContent(at windowPoint: NSPoint) -> Bool {
        guard view.superview != nil else { return false }
        let point = view.convert(windowPoint, from: nil)
        return view.bounds.contains(point) && GalleryCaptionScroll.contentRect(content: contentSize, offset: scrollOffset, top: boxTop).contains(point)
    }

    func show(message caption: GalleryMessageCaption, animated: Bool) {
        if let previous = message, previous.context === caption.context {
            for (index, section) in caption.sections.enumerated() where previous.sections.indices.contains(index) {
                let old = previous.sections[index]
                if old.shape.blocks.isEmpty == section.shape.blocks.isEmpty {
                    section.inheritMenuSelection(from: old)
                }
            }
        }
        serials = caption.sections.map { _ in
            sectionCounter += 1
            return sectionCounter
        }
        setContent(message: caption, photo: nil)
        refresh(animated: animated)
        scrollToTop()
    }

    func show(photo caption: GalleryPhotoCaption) {
        if caption.menuSelection == nil, let previous = photo, previous.text.string == caption.text.string {
            caption.menuSelection = previous.menuSelection
        }
        serials = []
        setContent(message: nil, photo: caption)
        publish(animated: false)
        scrollToTop()
    }

    func clear() {
        serials = []
        setContent(message: nil, photo: nil)
        publish(animated: false)
    }

    private func setContent(message: GalleryMessageCaption?, photo: GalleryPhotoCaption?) {
        cancelFold()
        shownFades.removeAll()
        fadeGeneration += 1
        self.message = message
        self.photo = photo
        registry.removeAll()
        screen.view.nativeParagraphText = photo?.text ?? message.map { _ in LoomCoreTextBackend.Label.empty }
        var theme = screen.view.theme
        let filter = message == nil ? nil : contentFilter
        if theme.hostTextContentFilter?.id != filter?.id {
            theme.hostTextContentFilter = filter
            screen.view.performPresentationUpdate { screen.view.theme = theme }
        }
    }

    private var contentFilter: LoomHostTextContentFilter? {
        let filter = presentation.contentFilter
        return filter.isIdentity ? nil : .init(id: filter, applyBGRA: filter.applyBGRA)
    }

    func refresh(animated: Bool) {
        fadeGeneration += 1
        if let message {
            let collapsed = Set(message.sections.indices.filter { message.sections[$0].collapsed })
            if animated {
                shownFades.formIntersection(collapsed)
                if shownFades != collapsed {
                    let generation = fadeGeneration
                    delay(0.2) { [weak self] in
                        guard let self, self.fadeGeneration == generation else { return }
                        self.shownFades = collapsed
                        self.publish(animated: false)
                    }
                }
            } else {
                shownFades = collapsed
            }
        }
        publish(animated: animated)
    }

    func fold(to final: CGRect) {
        foldGeneration += 1
        let generation = foldGeneration
        let current = layoutFrame
        let union = view.frame.union(final)
        view.frame = union
        setBox(GalleryCaptionFold.insets(of: current, in: union))
        screen.view.updateNow()
        foldTarget = final
        isFolding = true
        screen.view.runtime.animateNextFlush(0.2, curve: LoomCurve(kind: .timing("easeOut"), duration: 0.2, delay: 0))
        setBox(GalleryCaptionFold.insets(of: final, in: union), animated: true)
        refresh(animated: true)
        delay(0.2 + 1.0 / 60.0) { [weak self] in
            guard let self, self.foldGeneration == generation else { return }
            self.cancelFold()
            self.view.frame = final
            self.screen.view.updateNow()
        }
    }

    private func cancelFold() {
        foldGeneration += 1
        guard isFolding else { return }
        isFolding = false
        foldTarget = nil
        setBox((0, 0))
    }

    private func setBox(_ insets: (top: CGFloat, bottom: CGFloat), animated: Bool = false) {
        boxTop = insets.top
        let value: Value = .record([
            "top": .double(Double(insets.top)),
            "bottom": .double(Double(insets.bottom)),
        ])
        screen.view.runtime.set("box", value, animation: animated ? 0.2 : 0)
    }

    private func scrollToTop() {
        if scrollOffset != 0 {
            screen.handle("scrollTo", [.double(0)])
        }
    }

    private static func frameFields(_ frame: CGRect) -> LoomRecord {
        ["x": .double(Double(frame.minX)), "y": .double(Double(frame.minY)),
         "width": .double(Double(frame.width)), "height": .double(Double(frame.height))]
    }

    private static func disclosureBlocks(_ section: GalleryMessageCaption.Section) -> [Value] {
        guard section.canDisclose else { return [] }
        func color(_ value: PlatformColor) -> Value {
            .string(LoomColorHex.clampedSRGB(value))
        }
        return section.shape.blocks.map { block in
            let data = section.content.blockData[block.index]
            let colors = data.colors
            var fields = frameFields(block.frame)
            let main = color(PlatformColor(colors.main))
            fields["main"] = main
            fields["opaque"] = colors.main.alpha == 1 ? main : color(PlatformColor(colors.main.copy(alpha: 1) ?? colors.main))
            fields["secondary"] = colors.secondary.map { color(PlatformColor($0)) } ?? .null
            fields["tertiary"] = colors.tertiary.map { color(PlatformColor($0)) } ?? .null
            fields["secondaryAlpha"] = colors.secondary.map { .double(Double($0.alpha)) } ?? .null
            fields["codeFill"] = data.isCode ? color(PlatformColor(colors.tertiary ?? colors.main).darker(amount: 0.5).withAlphaComponent(1)) : .null
            fields["header"] = data.header.map { layout in
                .record(["title": .string(layout.label.string),
                         "width": .double(Double(layout.size.width)), "height": .double(Double(layout.size.height))])
            } ?? .null
            return .record(fields)
        }
    }

    private func sectionValues() -> [Value] {
        guard let message else {
            layouts = []
            images.emojis = [:]
            return []
        }
        var emojis: [String: InlineStickerItem] = [:]
        var layouts: [GalleryCaptionSectionLayout] = []
        var values: [Value] = []
        let identity = screen.view.theme.identity
        for (index, section) in message.sections.prefix(512).enumerated() {
            let serial = serials[index]
            let original = section.content.original
            let foreground = original.length > 0 ? PlatformColor.attribute(original.attribute(.foregroundColor, at: original.length - 1, effectiveRange: nil)) : nil
            let layout = GalleryCaptionSectionLayout(section, serial: serial, tint: foreground?.cgColor ?? theme.colors.text.cgColor,
                                                     spoilerColor: PlatformColor.white.cgColor, emojis: &emojis) { [weak section] in
                section?.presentation.spoilersVisible = true
            }
            layouts.append(layout)
            let textId = "caption.\(serial)"
            var spans: [Value] = []
            if let text = layout.text {
                spans = [LoomHostText.span(id: textId, generation: registry.register(textId, text.withPaletteIdentity(identity)), text: section.content.text)]
            } else {
                registry.unregister(textId)
            }
            let fadeLineBottom = shownFades.contains(index) ? section.shape.lines.first?.frame.maxY : nil
            let headers: [Value] = layout.headers.enumerated().map { headerIndex, header in
                var fields = Self.frameFields(header.rect)
                fields["index"] = .int(headerIndex)
                return .record(fields)
            }
            values.append(.record([
                "key": .string("s\(serial)"),
                "id": .string("captionSection.\(serial)"),
                "index": .int(index),
                "textId": .string(textId),
                "text": .list(spans),
                "width": .double(Double(section.size.width)),
                "height": .double(Double(section.size.height)),
                "textWidth": .double(Double(section.shape.size.width)),
                "textHeight": .double(Double(section.shape.size.height)),
                "quote": .bool(!section.shape.blocks.isEmpty),
                "disclosureBlocks": .list(Self.disclosureBlocks(section)),
                "collapsed": .bool(section.collapsed),
                "fadeLineBottom": fadeLineBottom.map { .double(Double($0)) } ?? .null,
                "headers": .list(headers),
                "spoken": .string(String.spokenLabel(ChatAttributedTextValue(original).spoken)),
            ]))
        }
        self.layouts = layouts
        images.emojis = emojis
        return values
    }

    private func publish(animated: Bool) {
        let sections = sectionValues()
        var spans: [Value] = []
        var spoken = ""
        var photoSize = CGSize.zero
        if let photo, let layout = photo.layout {
            spans = [LoomHostText.span(id: "photo", generation: registry.register("photo", layout.withPaletteIdentity(screen.view.theme.identity)), text: photo.text.string)]
            spoken = String.spokenLabel(photo.text.string.trimmingCharacters(in: .whitespacesAndNewlines))
            photoSize = layout.size
        } else {
            registry.unregister("photo")
        }
        let value: Value = .record([
            "sections": .list(sections),
            "photo": .list(spans),
            "photoWidth": .double(Double(photoSize.width)),
            "photoHeight": .double(Double(photoSize.height)),
            "spoken": .string(spoken),
        ])
        screen.view.runtime.set("caption", value, animation: animated ? 0.2 : 0)
        screen.view.updateNow()
    }

    private func handle(_ event: String, _ args: [Value]) {
        switch event {
        case "captionWheel":
            guard args.count == 2 else { return }
            if let height = args[0].asDouble { view.frame.size.height = height }
            if args[1] != .null { screen.handle("scrollTo", [args[1]]) }
        case "captionTap":
            guard let index = args.first?.asInt, let message,
                  !message.sections.contains(where: { ($0.menuSelection?.length ?? 0) > 0 }) else { return }
            revealBlockAtIndex?(index)
        case "captionCopyCode":
            guard args.count == 2, let index = args[0].asInt, let header = args[1].asInt, let message,
                  message.sections.indices.contains(index), layouts.indices.contains(index),
                  layouts[index].headers.indices.contains(header) else { return }
            let section = message.sections[index]
            section.interactions.copyToClipboard?(section.content.codeText(from: layouts[index].headers[header].firstLine))
        case "captionCopy":
            pendingCopy?()
        case "captionRested":
            screen.handle("captionIdle", [.bool(view._mouseInside())])
        case "captionOpacity":
            if let opacity = args.first?.asDouble { view._change(opacity: CGFloat(opacity)) }
        case "captionLink":
            guard let target = args.first?.text else { return }
            open(target)
        default:
            break
        }
    }

    private func section(textId: String) -> GalleryMessageCaption.Section? {
        guard let message, let index = serials.firstIndex(where: { "caption.\($0)" == textId }), message.sections.indices.contains(index) else { return nil }
        return message.sections[index]
    }

    private func sectionIndex(target: String) -> Int? {
        guard let serial = Int(target.dropFirst().prefix(while: { $0 != "." })) else { return nil }
        return serials.firstIndex(of: serial)
    }

    private func link(_ target: String) -> LoomCaptionContent.Link? {
        guard let index = sectionIndex(target: target), layouts.indices.contains(index) else { return nil }
        return layouts[index].links[target]
    }

    private func open(_ target: String) {
        guard let message, let index = sectionIndex(target: target), message.sections.indices.contains(index), layouts.indices.contains(index) else { return }
        let section = message.sections[index]
        let event = Platform.current.input.nativeEvent
        if let date = layouts[index].dates[target] {
            let items = date.contextMenuItems()
            guard !items.isEmpty, let event else { return }
            LoomMenuHost.present(items, event: event, for: view)
            return
        }
        guard let link = layouts[index].links[target] else { return }
        if let event, event.type == .leftMouseUp, let window = view.window {
            let point = screen.view.convert(event.locationInWindow, from: nil)
            if let hit = screen.view.nativeParagraphLink(at: point), hit.frame.width >= 1, hit.frame.height >= 1,
               let image = LoomModalMorph.controlImage(screen.view, rect: hit.frame) {
                LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(screen.view.convert(hit.frame, to: nil)))
            }
        }
        section.interactions.processURL(link.value)
    }

    private func sectionIndex(at event: PlatformInputEvent) -> Int? {
        let point = screen.view.convert(event.locationInWindow, from: nil)
        return serials.firstIndex { serial in
            guard let element = screen.view.element(id: "captionSection.\(serial)") else { return false }
            return screen.view.rect(of: element).contains(point)
        }
    }

    private func showTextMenu(_ request: LoomTextMenu) {
        if let photo {
            if photo.menuSelection == nil {
                photo.menuSelection = request.attributedText?.string
            }
            let selection = photo.menuSelection
            showCopyMenu(localizedString("Text.Copy"), event: request.event) {
                if let selection {
                    LoomView.copyPlainText(selection)
                }
            }
            return
        }
        guard let message, let index = sectionIndex(at: request.event), message.sections.indices.contains(index) else { return }
        let section = message.sections[index]
        let selected = section.selectForMenu(request.selectionRange)
        let linkValue = request.link.flatMap { link($0)?.value }
        let resolved = linkValue.flatMap(section.interactions.resolveLink)
        let title = linkValue.map { section.interactions.localizeLinkCopy(section.interactions.makeLinkType(($0, request.linkText ?? ""))) }
            ?? localizedString("Text.Copy")
        let interactions = section.interactions
        showCopyMenu(title, event: request.event) {
            if let resolved {
                LoomView.copyPlainText(resolved)
            } else if let selected, interactions.copy?() != true {
                let text = section.content.original.attributedSubstring(from: selected)
                if !interactions.copyAttributedString(text) { LoomView.copyPlainText(text.string) }
            }
        }
    }

    private func showCopyMenu(_ title: String, event: PlatformInputEvent, copy: @escaping () -> Void) {
        pendingCopy = copy
        GalleryMenuPresentation.runInAppTheme(in: screen.view, event: event, anchor: view) {
            _ = screen.view.handle("textMenu", [.string(title)])
        }
    }
}
