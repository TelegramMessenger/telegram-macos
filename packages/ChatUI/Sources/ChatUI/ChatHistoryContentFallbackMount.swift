import InlineStickerLayer
import AppKit
import HostedRows
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import Strings
import SwiftSignalKit
import LoomAppKit; import ColorEquality; import FoundationUtils; import Colors
import LocalAnimations
import InputView
import TelegramCore
import TelegramTheme

final class ChatHistoryContentFallbackMount {
    private enum Slot: String, CaseIterable {
        case body
        case update

        var labelID: String { "fallback-\(rawValue)" }
        var inkID: String { "\(labelID)-ink" }

        init?(_ element: Element) {
            switch element.style.image {
            case "chat.fallback.body": self = .body
            case "chat.fallback.update": self = .update
            default: return nil
            }
        }
    }

    private final class OverrideLabel: LoomNativeControl {
        let canvas: LoomView
        var view: NSView { canvas }
        let slot: Slot
        private var publication = Value.null

        init(document: Document, slot: Slot, theme: LoomTheme, registry: LoomHostText) {
            self.slot = slot
            self.canvas = LoomView(document: document, theme: theme, trust: .app, rendersInitially: false, hostTextRegistry: registry)
            canvas.backgroundToken = "clear"
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            updateTheme(theme)
        }

        func updateTheme(_ theme: LoomTheme) {
            if canvas.theme.identity != theme.identity || canvas.theme.hostTextContentFilter?.id != theme.hostTextContentFilter?.id {
                canvas.theme = theme
            }
        }

        func publish(_ value: Value) {
            guard publication != value else { return }
            publication = value
            canvas.publish("label", value)
            canvas.updateNow()
        }
    }

    private static let labelDocument = try? LoomScreenSource.bundled(id: "chat.history.content-fallback.label", bundle: .module).bundledDocument()

    private struct Text {
        let label: TelegramTextLayout
        let frame: CGRect
    }

    private struct Link {
        let slot: Slot
        let value: Any
        let range: NSRange
    }

    private struct Selection {
        let slot: Slot
        let range: NSRange
        let text: String
    }

    private let screen: LoomEmbeddedScreen
    private let registry: LoomHostText
    private var publication = Value.null
    private var texts: [Slot: Text] = [:]
    private var spans: [Slot: Value] = [:]
    private var paletteIdentity: Int?
    private var paletteRefreshQueued = false
    private var linkTargets: [Link] = []
    private var accessibilityLinks: [Value] = []
    private var hoverRegions: [Value] = []
    private let linkHover = ChatTextLinkHover()
    private lazy var keyboardOwner = NSObject()
    private weak var keyWindow: Window?
    private weak var keyboardView: LoomView?
    private var selectionRuntime: LoomRuntime?
    private var selecting = false
    private var overrideLabels: NSHashTable<OverrideLabel>?
    private var publishedTrust = LoomTrust.app
    private let menu = MetaDisposable()
    private var menuRevision = 0
    private var focusPulsed = false

    private(set) var item: ChatHistoryContentFallbackItem
    var view: LoomView { screen.view }

    init?(item: ChatHistoryContentFallbackItem, frame: CGRect, list: ChatLoomHistoryList? = nil, environment: LoomUIEnvironment? = nil) {
        let appearance: LoomTheme = item.presentation.colors.isDark ? .dark : .light
        let context = item.chatInteraction.interactionContext
        let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment {
            LoomUIContext(theme: appearance, localize: { $0 })
        }
        let registry = LoomHostText(limit: 2, keepsTextForRegistration: true)
        weak var owner: ChatHistoryContentFallbackMount?
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.history.content-fallback", bundle: .module),
                                              environment: environment, account: context as AnyObject, frame: frame,
                                              media: { element, _ in
                                                  guard let slot = Slot(element), let owner else { return nil }
                                                  return owner.makeOverrideLabel(slot)
                                              },
                                              automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false,
                                              hostTextRegistry: registry) else { return nil }
        self.screen = screen
        self.item = item
        self.registry = registry
        owner = self
        screen.forwardScroll(to: list?.root)
        screen.onEvent = { [weak self] action, values in
            guard let self else { return }
            perform(action, values, in: view)
        }
        let copy = configureInteraction(view)
        view.preservesPointerFocus = { [weak self] point in self?.texts.values.contains(where: { $0.frame.contains(point) }) != true }
        view.onUpdate = { [weak self] _ in self?.configureRootPresentation(copy: copy) }
        view.autoresizingMask = []
        view.layer?.masksToBounds = true
        update(item: item, size: frame.size)
    }

    deinit {
        keyWindow?.removeAllHandlers(for: keyboardOwner)
        menu.dispose()
    }

    func update(item: ChatHistoryContentFallbackItem, size: CGSize) {
        let itemChanged = item !== self.item
        if itemChanged {
            self.item = item
            menuRevision += 1
            menu.set(nil)
            if focusPulsed {
                focusPulsed = false
                _ = screen.handle("resetFocus")
            }
        }
        let hosted = overrideLabels?.allObjects ?? []
        let selectionCanvas = keyboardView ?? hosted.first(where: { $0.canvas.selectedTextRange != nil })?.canvas ?? view
        let previousSelection = selection(in: selectionCanvas)
        screen.presentationOverride = item.presentation
        let fill = item.bubbleColor.cgColor
        let filter = presentation.contentFilter
        let hostFilter = filter.isIdentity ? nil : LoomHostTextContentFilter(id: filter, applyBGRA: filter.applyBGRA)
        let paletteChanged = view.theme.colors["chatFallbackBubble"] != fill || view.theme.hostTextContentFilter?.id != hostFilter?.id
        if paletteChanged {
            view.theme.colors["chatFallbackBubble"] = fill
            view.theme.hostTextContentFilter = hostFilter
        }
        var nextTexts: [Slot: Text] = [.body: Text(label: item.textLayout.label, frame: item.bodyFrame)]
        if let update = item.updateLayout?.label { nextTexts[.update] = Text(label: update, frame: item.updateFrame) }
        let textChanged = paletteIdentity != view.theme.identity || Slot.allCases.contains { slot in
            texts[slot]?.label !== nextTexts[slot]?.label || texts[slot]?.frame != nextTexts[slot]?.frame
        }
        if textChanged {
            linkHover.cancel()
            selectionRuntime?.handle("resetSelection")
            view.clearTextSelection()
            for label in hosted { label.canvas.clearTextSelection() }
            texts = nextTexts
            publishLabels()
        }
        selecting = item.isSelectable && item.chatInteraction.presentation.selectionState != nil
        for label in hosted { publishOverrideLabel(label) }
        let state: Value = .record([
            "width": .double(size.width), "height": .double(size.height), "bubble": .bool(item.isBubbled),
            "content": box(item.contentFrame), "body": box(item.bodyFrame), "update": box(item.updateFrame),
            "spoken": .string(item.accessibilitySpokenLabel ?? ""), "links": .list(accessibilityLinks),
            "updateTitle": .string(item.updateLayout?.value.string ?? ""),
            "selected": .bool(item.accessibilityIsSelected), "selecting": .bool(selecting), "direct": .bool(true),
            "bodySpans": spans[.body] ?? .null, "updateSpans": spans[.update] ?? .null, "hover": .list(hoverRegions)
        ])
        if view.frame.size != size { view.setFrameSize(size) }
        guard state != publication || paletteChanged else { return }
        publication = state
        view.publish("fallbackRow", state)
        view.updateNow()
        restoreSelection(previousSelection, in: selectionCanvas)
    }

    @discardableResult
    private func configureInteraction(_ canvas: LoomView) -> LoomAttributedTextCopier {
        canvas.textSelectionColor = { [weak self] element in self?.text(for: element)?.label.selectText.cgColor }
        canvas.preservesTextSelectionOnThemeChange = true
        canvas.onKeyboardFocus = { [weak self, weak canvas] focused in
            guard let self, let canvas else { return }
            updateKeyboardFocus(focused, in: canvas)
        }
        canvas.onWindowChange = { [weak self, weak canvas] change in
            guard let self, let canvas else { return }
            switch change {
            case .attachment(nil):
                linkHover.cancel()
                updateKeyboardFocus(false, in: canvas)
            case .backingProperties:
                if let selection = selection(in: canvas), let element = canvas.element(id: selection.slot.inkID) {
                    canvas.setTextSelection(element, selection.range)
                }
            default: break
            }
        }
        let copy: LoomAttributedTextCopier = { [weak self, weak canvas] _ in
            if let self, let canvas, screen.trust == .app, let selection = selection(in: canvas),
               let label = texts[selection.slot]?.label { self.copy(selection.range, from: label) }
            return true
        }
        canvas.copyAttributedText = copy
        canvas.copyText = Self.suppressDefaultCopy
        return copy
    }

    private static let suppressDefaultCopy: LoomTextCopier = { _ in true }

    private static func plainParagraph(_ value: ChatTextValue) -> LoomCoreTextBackend.Label {
        LoomCoreTextBackend.Label(value.string, font: .normal(.text))
    }

    private func configureRootPresentation(copy: @escaping LoomAttributedTextCopier) {
        let rendersText = view.element(id: Slot.body.inkID) != nil
        view.acceptsFocus = rendersText
        view.routesKeys = rendersText
        view.nativeParagraphText = rendersText && !selecting ? texts[.body].map { Self.plainParagraph($0.label.value) } : nil
        view.copyAttributedText = copy
        view.copyText = Self.suppressDefaultCopy
        if publishedTrust != screen.trust {
            publishedTrust = screen.trust
            for label in overrideLabels?.allObjects ?? [] { publishOverrideLabel(label) }
        }
        if let paletteIdentity, paletteIdentity != view.theme.identity, !paletteRefreshQueued {
            paletteRefreshQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                paletteRefreshQueued = false
                if self.paletteIdentity != view.theme.identity { update(item: item, size: view.frame.size) }
            }
        }
    }

    private func makeOverrideLabel(_ slot: Slot) -> OverrideLabel? {
        guard screen.trust == .app, texts[slot] != nil, let document = Self.labelDocument else { return nil }
        let label = OverrideLabel(document: document, slot: slot, theme: view.theme, registry: registry)
        let canvas = label.canvas
        let hosted = overrideLabels ?? NSHashTable<OverrideLabel>.weakObjects()
        hosted.add(label)
        overrideLabels = hosted
        configureInteraction(canvas)
        canvas.acceptsFocus = true
        canvas.routesKeys = true
        canvas.shouldScroll = { [weak self] event in self?.screen.externalScroll?(event) != true }
        canvas.preservesPointerFocus = { [weak canvas] point in canvas?.bounds.contains(point) != true }
        canvas.onEmit = { [weak self, weak canvas] action, values in
            guard let self, let canvas, screen.trust == .app else { return }
            perform(action, values, in: canvas)
        }
        publishOverrideLabel(label)
        return label
    }

    private func publishOverrideLabel(_ control: OverrideLabel) {
        let slot = control.slot
        let canvas = control.canvas
        guard screen.trust == .app, let text = texts[slot] else {
            canvas.nativeParagraphText = nil
            control.publish(.null)
            return
        }
        control.updateTheme(view.theme)
        canvas.nativeParagraphText = selecting ? nil : Self.plainParagraph(text.label.value)
        control.publish(.record([
            "name": .string(slot.rawValue), "frame": box(CGRect(origin: .zero, size: text.frame.size)),
            "origin": box(text.frame), "spans": spans[slot] ?? .null, "hover": .list(hoverRegions)
        ]))
    }

    private func box(_ frame: CGRect) -> Value {
        .record(["x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height)])
    }

    private func publishLabels() {
        paletteIdentity = view.theme.identity
        linkTargets.removeAll(keepingCapacity: true)
        accessibilityLinks.removeAll(keepingCapacity: true)
        hoverRegions.removeAll(keepingCapacity: true)
        for slot in Slot.allCases {
            let text = texts[slot]
            let ranges = text.map { registerLinks($0, slot: slot) } ?? []
            if let text, let layout = ChatPlainLabel.hostLayout(text.label) {
                let generation = registry.register(slot.rawValue, layout.withLinks(ranges, paletteIdentity: view.theme.identity).withRectangularSelection())
                spans[slot] = LoomHostText.spans(id: slot.rawValue, generation: generation, text: text.label.value.string)
            } else {
                registry.unregister(slot.rawValue)
                spans[slot] = nil
            }
        }
    }

    private func registerLinks(_ text: Text, slot: Slot) -> [(range: NSRange, target: String)] {
        let label = text.label
        var ranges: [(range: NSRange, target: String)] = []
        for (range, value) in label.value.linkRuns {
            let id = linkTargets.count
            linkTargets.append(Link(slot: slot, value: value, range: range))
            ranges.append((range, String(id)))
            let name = String.spokenLabel(label.value.substring(range) ?? "")
            if slot == .body, !name.isEmpty, let frame = ChatTextLinkGeometry.frame(of: range, lines: label.drawnLines, origins: label.drawnOrigins,
                                                                    lineHeight: label.drawnLineHeight) {
                accessibilityLinks.append(.record([
                    "id": .int(id), "label": .string(name), "x": .double(text.frame.minX + frame.minX), "y": .double(text.frame.minY + frame.minY),
                    "w": .double(frame.width), "h": .double(frame.height)
                ]))
            }
            if label.interactions.longHoverOnLink != nil {
                hoverRegions += label.rects(of: range).enumerated().map { index, frame in
                    .record([
                        "id": .string("\(id)-\(index)"), "link": .int(id), "slot": .string(slot.rawValue),
                        "x": .double(text.frame.minX + frame.minX), "y": .double(text.frame.minY + frame.minY),
                        "w": .double(frame.width), "h": .double(frame.height)
                    ])
                }
            }
        }
        return ranges
    }

    private func text(for element: Element) -> Text? {
        guard let slot = Slot.allCases.first(where: { $0.inkID == element.style.id }) else { return nil }
        return texts[slot]
    }

    private func selection(in canvas: LoomView) -> Selection? {
        guard let range = canvas.selectedTextRange else { return nil }
        for slot in Slot.allCases {
            if let element = canvas.element(id: slot.inkID), canvas.hasTextSelection(in: element), let text = texts[slot] {
                return Selection(slot: slot, range: range, text: text.label.value.string)
            }
        }
        return nil
    }

    private func restoreSelection(_ previous: Selection?, in canvas: LoomView) {
        if let previous, let text = texts[previous.slot], let element = canvas.element(id: previous.slot.inkID),
           previous.text.utf16.elementsEqual(text.label.value.string.utf16),
           NSMaxRange(previous.range) <= text.label.value.length, !canvas.hasTextSelection(in: element) {
            canvas.setTextSelection(element, previous.range)
        }
    }

    private func mayCopy(_ label: TelegramTextLayout) -> Bool {
        label.mayItems && !item.renderedMessage.isCopyProtected(cachedData: item.chatInteraction.presentation.cachedData)
    }

    private func copy(_ range: NSRange, from label: TelegramTextLayout) {
        let interactions = label.interactions
        guard mayCopy(label), interactions.copy?() != true, mayCopy(label), !interactions.copyValue(label.value, range) else { return }
        if mayCopy(label), let text = label.value.substring(range) { LoomView.copyPlainText(text) }
    }

    private func updateKeyboardFocus(_ focused: Bool, in canvas: LoomView) {
        if !focused && keyboardView !== canvas { return }
        keyWindow?.removeAllHandlers(for: keyboardOwner)
        keyWindow = nil
        keyboardView = nil
        selectionRuntime?.handle("resetSelection")
        guard focused, let window = canvas.window as? Window else { return }
        keyWindow = window
        keyboardView = canvas
        for key: KeyboardKey in [.LeftArrow, .RightArrow] {
            window.set(handler: { [weak canvas] event in
                guard let canvas, canvas.window?.firstResponder === canvas,
                      let name = LoomView.keyName(event) else { return .rejected }
                return canvas.handleTaking("key", [.string(name), LoomView.keyModifiers(event.modifierFlags)]) ? .invoked : .rejected
            }, with: keyboardOwner, for: key, priority: .modal, modifierFlags: .shift)
        }
    }

    private func reduceSelection(_ action: String, _ values: [Value]) -> Value? {
        if selectionRuntime == nil, let document = Self.labelDocument { selectionRuntime = LoomRuntime(document: document, trust: .app) }
        guard let selectionRuntime, selectionRuntime.handle(action, values) else { return nil }
        return selectionRuntime.value(of: "cursor")
    }

    private func moveSelection(forward: Bool, in canvas: LoomView) -> Bool {
        let current: Value = selection(in: canvas).map {
            .record(["slot": .string($0.slot.rawValue), "start": .int($0.range.location), "length": .int($0.range.length)])
        } ?? .null
        let lengths = Dictionary(uniqueKeysWithValues: texts.map { (slot, text) in
            (slot.rawValue, Value.int(text.label.value.length))
        })
        guard case let .record(result)? = reduceSelection("moveSelection", [.bool(forward), current, .record(lengths)]),
              let slot = result["slot"]?.asString.flatMap(Slot.init(rawValue:)), let element = canvas.element(id: slot.inkID),
              let start = result["start"]?.asInt, let length = result["length"]?.asInt else { return false }
        canvas.setTextSelection(element, NSRange(location: start, length: length))
        return true
    }

    private func perform(_ action: String, _ values: [Value], in canvas: LoomView) {
        switch action {
        case "menu": showMenu(event: canvas.menuEvent)
        case "select": _ = item.accessibilityPerformPress()
        case "updateApp": ChatCompactUnsupportedItem.openAppUpdate()
        case "textPress":
            let event = Platform.current.input.nativeEvent
            let x = event?.window === canvas.window ? event?.locationInWindow.x : canvas.window?.mouseLocationOutsideOfEventStream.x
            _ = reduceSelection("textPress", [values.first ?? .null, .double(x ?? 0)])
        case "textSelectionKey":
            if !moveSelection(forward: values.first?.isTruthy == true, in: canvas) { canvas.passEvent() }
        case "passKey": canvas.passEvent()
        case "bodyLink":
            if let id = values.first?.asInt { openLink(id, anchor: false, in: canvas) }
        case "inkLink":
            if let id = values.first?.asString.flatMap(Int.init) { openLink(id, anchor: true, in: canvas) }
        case "hover":
            guard let id = values.first?.asInt, values.last?.isTruthy == true, linkTargets.indices.contains(id),
                  let label = texts[linkTargets[id].slot]?.label else { linkHover.cancel(); return }
            let link = linkTargets[id]
            linkHover.begin(link: link.value, range: link.range, in: label, over: canvas, isCurrent: { [weak self, weak label] in
                guard let self, let label, self.view.window != nil else { return false }
                return self.texts[link.slot]?.label === label
            })
        case "textMenu":
            if let slot = values.first?.asString.flatMap(Slot.init(rawValue:)) { showTextMenu(slot, in: canvas) }
        default: break
        }
    }

    private func openLink(_ id: Int, anchor: Bool, in canvas: LoomView) {
        guard linkTargets.indices.contains(id) else { return }
        let link = linkTargets[id]
        guard let text = texts[link.slot] else { return }
        if anchor, let event = Platform.current.input.nativeEvent, event.type == .leftMouseUp, let window = canvas.window,
                  event.windowNumber == window.windowNumber, let element = canvas.element(id: link.slot.labelID) {
            let origin = canvas.rect(of: element).origin
            let point = canvas.convert(event.locationInWindow, from: nil).offsetBy(dx: -origin.x, dy: -origin.y)
            guard let actual = text.label.link(at: point), NSIntersectionRange(actual.2, link.range).length > 0 else { return }
            let frame = actual.3.offsetBy(dx: origin.x, dy: origin.y)
            if frame.width >= 1, frame.height >= 1, let image = LoomModalMorph.controlImage(canvas, rect: frame) {
                LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(canvas.convert(frame, to: nil)))
            }
        }
        text.label.interactions.processURL(link.value)
    }

    private func showTextMenu(_ slot: Slot, in canvas: LoomView) {
        let event = canvas.menuEvent
        guard let event, let text = texts[slot], mayCopy(text.label),
              let labelElement = canvas.element(id: slot.labelID), let ink = canvas.element(id: slot.inkID) else { showMenu(event: event); return }
        let point = canvas.convert(event.locationInWindow, from: nil)
        let origin = canvas.rect(of: labelElement).origin
        let local = point.offsetBy(dx: -origin.x, dy: -origin.y)
        let link = text.label.link(at: local)
        var range = canvas.hasTextSelection(in: ink) ? canvas.selectedTextRange : nil
        if range == nil, link != nil {
            let previous = text.label.selectedRange
            text.label.selectWord(at: local)
            range = text.label.selectedRange.range
            text.label.selectedRange = previous
        }
        guard let range, range.location != NSNotFound, range.length > 0,
              NSMaxRange(range) <= text.label.value.length else { showMenu(event: event); return }
        canvas.setTextSelection(ink, range)
        let label = text.label
        let interactions = label.interactions
        let selected = label.value.substring(range) ?? ""
        let address = link.flatMap { interactions.resolveLink($0.0) }
        let title = link.map { interactions.localizeLinkCopy($0.1) } ?? localizedString("Text.Copy")
        let copyItem = ContextMenuItem(title, handler: { [weak self, weak label] in
            guard let self, let label, self.texts[slot]?.label === label, self.mayCopy(label) else { return }
            if let address { LoomView.copyPlainText(address) }
            else { self.copy(range, from: label) }
        }, itemImage: MenuAnimation.menu_copy.rawValue)
        var items = [copyItem]
        if address == nil, let window = canvas.window as? Window, let translate = interactions.translate?(selected, window) {
            items.append(translate)
        }
        canvas.showMenu(items, event: event)
    }

    private func showMenu(event: NSEvent?) {
        guard let event, let window = view.window else { return }
        let item = self.item
        let point = view.convert(event.locationInWindow, from: nil)
        menuRevision += 1
        let revision = menuRevision
        let entries = item.menuItems(in: point) |> take(1)
        let source = ChatLoomDrawnRowNative.rowMenuSources(entries, addition: item.menuAdditionView, side: item.menuSideView)
        menu.set(source.start(next: { [weak self, weak item, weak window] items, top, side in
            guard let self, let item, let window, self.item === item, self.view.window === window, self.menuRevision == revision else { return }
            self.view.showMenu(items, event: event, appearance: item.menuPresentation, topWindow: top, sideWindow: side)
        }))
    }

    func focus() -> Bool {
        guard view.window != nil else { return false }
        let color = item.presentation.colors.focusAnimationColor.cgColor
        if view.theme.colors["chatFocusPulse"] != color {
            view.theme.colors["chatFocusPulse"] = color
        }
        focusPulsed = screen.handle("focus")
        return focusPulsed
    }
}

extension ChatHistoryContentFallbackItem: HostedRowPreviewItem {
    fileprivate var supportsPreview: Bool {
        !messages.contains { message in
            message.attributes.contains { $0 is RichTextMessageAttribute } || message.media.contains { media in
                guard let webpage = media as? TelegramMediaWebpage, case let .Loaded(loaded) = webpage.content else { return false }
                return loaded.instantPage != nil
            }
        }
    }

    func mountPreview(in frame: CGRect) -> (any HostedRowPreviewMount)? {
        guard supportsPreview else { return nil }
        return ChatHistoryContentFallbackMount(item: self, frame: frame)
    }
}

extension ChatHistoryContentFallbackMount: HostedRowPreviewMount {
    func bind(_ item: HostedRowItem, in frame: CGRect, animated: Bool) -> Bool {
        guard let item = item as? ChatHistoryContentFallbackItem, item === self.item || item.supportsPreview else { return false }
        view.setFrameOrigin(frame.origin)
        update(item: item, size: frame.size)
        return true
    }

    func place(in frame: CGRect) {
        guard view.frame != frame else { return }
        _ = bind(item, in: frame, animated: false)
    }

    func updateBackground(animated: Bool, rotated: Bool) {
        update(item: item, size: view.bounds.size)
    }
}
