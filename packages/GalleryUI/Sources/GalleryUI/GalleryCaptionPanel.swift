import InlineText
import InAppSettings
import InputDataUI
import Foundation; import InputTextView
import LoomCore; import LoomTelegram; import LoomUI
import LottiePlayer
import TelegramUtils
import TelegramContext
import TelegramTheme
import PlatformServices; import Colors; import FoundationUtils

final class GalleryCaptionPanel {
    private let screen: LoomEmbeddedScreen
    private let registry: LoomHostText
    private weak var context: (any AccountContextProtocol)?
    private var frames: [FrameSourceDescriptor: FrameSourceRegistration] = [:]
    private var message: GalleryMessageCaption?
    private var keys = LoomCaptionPanelKeys()
    private var layouts: [LoomCaptionSectionLayout] = []
    private var pendingCopy: (() -> Void)?
    var revealBlockAtIndex: ((Int) -> Void)?
    var onResize: (() -> Void)?

    var view: LoomView { screen.view }

    init?(context: any AccountContextProtocol) {
        let registry = LoomHostText(limit: 520, keepsTextForRegistration: true)
        let libraries = LoomLibraries([])
        var linkValue: ((String) -> Any?)?
        libraries.linkValue = { linkValue?($0) }
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "gallery.caption", bundle: .module), environment: environment, account: context, frame: CGRect(x: 0, y: 0, width: 200, height: 100), libraries: libraries, images: (context as? LoomUIContextProviding)?.loomImages, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false, hostTextRegistry: registry) else {
            return nil
        }
        self.screen = screen
        self.registry = registry
        self.context = context
        screen.externalScroll = { [weak screen] event in
            screen?.view.dispatch("wheel", [.double(event.scrollingDeltaY)])
            screen?.view.updateNow()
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
        screen.view.passesThroughUnpainted = true
        screen.view.autoresizingMask = [.width, .height]
        screen.view.updateNow()
    }

    private(set) var layoutFrame = CGRect.zero

    var hasContent: Bool {
        message != nil
    }

    func containsContent(at windowPoint: NSPoint) -> Bool {
        if view.hasPendingUpdate { view.updateNow() }
        guard view.superview != nil, !view.isHidden, view.value(of: "shown")?.asDouble != 0, let content = view.element(id: "captionContent") else { return false }
        return layoutFrame.intersection(view.rect(of: content)).contains(view.convert(windowPoint, from: nil))
    }

    func show(message caption: GalleryMessageCaption, place: Value) {
        if let previous = message, previous.context === caption.context {
            caption.sections.inheritMenuSelection(from: previous.sections)
        }
        keys.renew(caption.sections.count)
        setContent(caption)
        screen.handle("present", [.list(sectionValues()), place])
    }

    func clear() {
        keys.clear()
        setContent(nil)
        screen.handle("present", [.list(sectionValues()), .null])
    }

    private func setContent(_ message: GalleryMessageCaption?) {
        self.message = message
        registry.removeAll()
        screen.view.nativeParagraphText = message.map { _ in LoomCoreTextBackend.Label.empty }
        var theme = screen.view.theme
        let filter = message == nil ? nil : presentation.hostTextContentFilter
        if theme.hostTextContentFilter?.id != filter?.id {
            theme.hostTextContentFilter = filter
            screen.view.performPresentationUpdate { screen.view.theme = theme }
        }
    }

    func fold() {
        screen.handle("fold", [.list(sectionValues())])
    }

    private static func inks(_ data: TextViewBlockQuoteData) -> LoomRecord {
        func color(_ value: PlatformColor) -> Value {
            .string(LoomColorHex.clampedSRGB(value))
        }
        let colors = data.colors
        let main = color(PlatformColor(colors.main))
        return [
            "main": main,
            "opaque": colors.main.alpha == 1 ? main : color(PlatformColor(colors.main.copy(alpha: 1) ?? colors.main)),
            "secondary": colors.secondary.map { color(PlatformColor($0)) } ?? .null,
            "tertiary": colors.tertiary.map { color(PlatformColor($0)) } ?? .null,
            "secondaryAlpha": colors.secondary.map { .double(Double($0.alpha)) } ?? .null,
            "codeFill": data.isCode ? color(PlatformColor(colors.tertiary ?? colors.main).darker(amount: 0.5).withAlphaComponent(1)) : .null,
        ]
    }

    private func sectionValues() -> [Value] {
        guard let message else {
            layouts = []
            frames.removeAll()
            return []
        }
        var seen = frames, retained: [FrameSourceRegistration] = []
        var visibleKeys: Set<String> = []
        var layouts: [LoomCaptionSectionLayout] = []
        var values: [Value] = []
        let identity = screen.view.theme.identity
        for (index, section) in message.sections.prefix(LoomCaptionPanelKeys.sectionLimit).enumerated() {
            let serial = keys.serials[index]
            let original = section.content.original
            let foreground = original.length > 0 ? PlatformColor.attribute(original.attribute(.foregroundColor, at: original.length - 1, effectiveRange: nil)) : nil
            let layout = LoomCaptionSectionLayout(section, serial: serial, tint: foreground?.cgColor ?? theme.colors.text.cgColor,
                                                  spoilerColor: PlatformColor.white.cgColor) { [weak self, weak section] in
                section?.presentation.spoilersVisible = true
                DispatchQueue.main.async { [weak self] in if let self { self.view.set("caption", .list(self.sectionValues())) } }
            }
            layouts.append(layout)
            let textId = LoomCaptionPanelKeys.textId(serial)
            var spans: [Value] = []
            if let text = layout.text {
                let items = Dictionary(uniqueKeysWithValues: layout.emojis.compactMap { mark in
                    (mark.value as? InlineStickerItem).map { (mark.id, $0) }
                })
                let placed = EmojiFrames.extractFrames(from: text, context: context, registrations: &retained, seen: &seen) { id in
                    guard let item = items[id], let emoji = item.customEmojiAttribute else { return nil }
                    return EmojiFrameEntry(fileId: emoji.fileId, file: emoji.file, textColor: foreground ?? theme.colors.text,
                                           explicitColor: emoji.color, mode: (item.playPolicy ?? .loop).frameMode())
                }
                let generation = registry.register(textId, placed.layout.withPaletteIdentity(identity))
                let span = LoomHostText.span(id: textId, generation: generation, text: section.content.text)
                spans = [span]
                if case let .record(fields) = span, !placed.emojis.isEmpty {
                    spans = [.record(fields.merging(["em": .list(placed.emojis)]))]
                    for case let .record(frame) in placed.emojis {
                        if let key = frame["k"]?.asString { visibleKeys.insert(key) }
                    }
                }
            } else {
                registry.unregister(textId)
            }
            values.append(section.panelRecord(serial: serial, index: index, text: spans, headers: layout.headers,
                                              spoken: String.spokenLabel(ChatAttributedTextValue(original).spoken), inks: Self.inks))
        }
        self.layouts = layouts
        frames = seen.filter { visibleKeys.contains($0.value.key) }
        return values
    }

    private func handle(_ event: String, _ args: [Value]) {
        switch event {
        case "captionBox":
            let box = args.compactMap(\.asDouble)
            guard box.count == 4 else { return }
            layoutFrame = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
            onResize?()
        case "captionTap":
            guard let index = args.first?.asInt, let message,
                  !message.sections.hasMenuSelection else { return }
            revealBlockAtIndex?(index)
        case "captionCopyCode":
            guard args.count == 2, let index = args[0].asInt, let header = args[1].asInt, let message,
                  message.sections.indices.contains(index), layouts.indices.contains(index),
                  layouts[index].headers.indices.contains(header) else { return }
            let section = message.sections[index]
            Platform.current.pasteboard.copy(section.content.codeText(from: layouts[index].headers[header].firstLine))
        case "captionCopyRefused":
            viewer?.copy()
        case "captionCopy":
            pendingCopy?()
        case "captionRested":
            screen.handle("captionIdle", [.bool(view.hostWindow.map { layoutFrame.contains(view.convert($0.pointerLocation, from: nil)) } == true)])
        case "captionLink":
            guard let target = args.first?.text else { return }
            open(target)
        default:
            break
        }
    }

    private func section(textId: String) -> GalleryMessageCaption.Section? {
        guard let message, let index = keys.index(textId: textId), message.sections.indices.contains(index) else { return nil }
        return message.sections[index]
    }

    private func link(_ target: String) -> LoomCaptionContent.Link? {
        guard let index = keys.index(target: target), layouts.indices.contains(index) else { return nil }
        return layouts[index].links[target]
    }

    private func open(_ target: String) {
        guard let message, let index = keys.index(target: target), message.sections.indices.contains(index), layouts.indices.contains(index) else { return }
        let section = message.sections[index]
        let event = Platform.current.input.currentEvent
        let link: LoomCaptionContent.Link
        switch layouts[index].target(target) {
        case let .date(date):
            let items = date.contextMenuItems()
            guard !items.isEmpty, let event else { return }
            LoomMenuHost.present(items, event: event, for: view)
            return
        case let .link(value): link = value
        case nil: return
        }
        if let event, event.kind == .mouseUp, let window = view.window {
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
        return keys.serials.firstIndex { serial in
            return screen.view.pageRect(id: LoomCaptionPanelKeys.sectionId(serial))?.contains(point) == true
        }
    }

    private func showTextMenu(_ request: LoomTextMenu) {
        guard let event = request.event.platformEvent else { return }
        guard let message, let index = sectionIndex(at: event), message.sections.indices.contains(index) else { return }
        let section = message.sections[index]
        let selected = section.selectForMenu(request.selectionRange)
        let linkValue = request.link.flatMap { link($0)?.value }
        let resolved = linkValue.flatMap(section.interactions.resolveLink)
        let title = linkValue.map { section.interactions.localizeLinkCopy(section.interactions.makeLinkType(($0, request.linkText ?? ""))) }
            ?? localizedString("Text.Copy")
        let interactions = section.interactions
        showCopyMenu(title, event: event) {
            if let resolved {
                LoomPlatformView.copyPlainText(resolved)
            } else if let selected, interactions.copy?() != true {
                let text = section.content.original.attributedSubstring(from: selected)
                if !DeviceSettings.enableRTF || !interactions.copyAttributedString(text) { LoomPlatformView.copyPlainText(text.string) }
            }
        }
    }

    private func showCopyMenu(_ title: String, event: PlatformInputEvent, copy: @escaping () -> Void) {
        pendingCopy = copy
        GalleryMenuPresentation.run(in: screen.view, options: .init(event: event, anchor: view), theme: theme) {
            _ = screen.view.handle("textMenu", [.string(title)])
        }
    }
}
