import AppKit
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TGUIKit

enum GalleryCaptionScroll {
    static let reach: CGFloat = 400
    static let minimum: CGFloat = 100
    static let inset: CGFloat = 5

    static func height(current: CGFloat, scrollingDeltaY: CGFloat, documentHeight: CGFloat) -> CGFloat {
        let proposed = current - scrollingDeltaY
        let upper = min(proposed, documentHeight, reach)
        let lower = min(minimum, documentHeight)
        return max(upper, lower)
    }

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

private final class GalleryCaptionBlockControl: LoomNativeMotionControl {
    let block: GalleryMessageCaptionBlock
    var view: NSView { block }

    init(block: GalleryMessageCaptionBlock) {
        self.block = block
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func move(to frame: CGRect, curve: LoomCurve?) {
        let transition: ContainedViewLayoutTransition = curve == nil ? .immediate : .animated(duration: 0.2, curve: .easeOut)
        transition.updateFrame(view: block, frame: frame)
    }
}

private final class GalleryCaptionBlockStore {
    var blocks: [String: GalleryMessageCaptionBlock] = [:]

    func control(for element: Element) -> LoomNativeControl? {
        blocks[element.style.image].map { GalleryCaptionBlockControl(block: $0) }
    }
}

final class GalleryCaptionPanel {
    private let screen: LoomEmbeddedScreen
    private let registry: LoomHostText
    private let store: GalleryCaptionBlockStore
    private var message: GalleryMessageCaption?
    private var photo: GalleryPhotoCaption?
    private var blocks: [GalleryMessageCaptionBlock] = []
    private var blockCounter = 0
    private var foldGeneration = 0
    private var isFolding = false
    private var foldTarget: CGRect?
    private var boxTop: CGFloat = 0
    var revealBlockAtIndex: ((Int) -> Void)?

    var view: NSView { screen.view }

    init?(context: any AccountContextProtocol) {
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
        let store = GalleryCaptionBlockStore()
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "gallery.caption", bundle: .module), environment: environment, account: context, frame: CGRect(x: 0, y: 0, width: 200, height: 100), media: { element, _ in store.control(for: element) }, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false, hostTextRegistry: registry) else {
            return nil
        }
        self.screen = screen
        self.registry = registry
        self.store = store
        screen.externalScroll = { [weak self] event in
            self?.handleScroll(event) ?? true
        }
        screen.view.textMenu = { [weak self] _, request in
            self?.showPhotoMenu(request)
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
        if let message {
            return message.size
        }
        return photo?.size ?? .zero
    }

    var documentHeight: CGFloat {
        GalleryCaptionScroll.documentHeight(content: contentSize)
    }

    var scrollOffset: CGFloat {
        CGFloat(screen.view.runtime.value(of: "offset")?.asDouble ?? 0)
    }

    func containsContent(at windowPoint: NSPoint) -> Bool {
        guard view.superview != nil else { return false }
        let point = view.convert(windowPoint, from: nil)
        return view.bounds.contains(point) && GalleryCaptionScroll.contentRect(content: contentSize, offset: scrollOffset, top: boxTop).contains(point)
    }

    func show(message caption: GalleryMessageCaption, animated: Bool) {
        let reusesContext = message.map { $0.context === caption.context } ?? false
        var next: [GalleryMessageCaptionBlock] = []
        for (index, section) in caption.sections.enumerated() {
            let wrapsQuote = !section.shape.blocks.isEmpty
            let block: GalleryMessageCaptionBlock
            if reusesContext, blocks.indices.contains(index), blocks[index].wrapsQuote == wrapsQuote {
                block = blocks[index]
                block.rebind(to: section)
            } else {
                block = GalleryMessageCaptionBlock(section, context: caption.context)
                block.panelName = "galleryCaption:\(blockCounter)"
                blockCounter += 1
            }
            block.activate = { [weak self, weak caption] in
                guard let self, let caption, self.message === caption,
                      !caption.sections.contains(where: { ($0.menuSelection?.length ?? 0) > 0 }) else { return }
                self.revealBlockAtIndex?(index)
            }
            next.append(block)
        }
        cancelFold()
        photo = nil
        registry.unregister("photo")
        message = caption
        blocks = next
        store.blocks = Dictionary(uniqueKeysWithValues: next.map { ($0.panelName, $0) })
        screen.view.nativeParagraphAttributedText = nil
        refresh(animated: animated)
        scrollToTop()
    }

    func show(photo caption: GalleryPhotoCaption) {
        if caption.menuSelection == nil, let previous = photo, previous.text.string == caption.text.string {
            caption.menuSelection = previous.menuSelection
        }
        cancelFold()
        message = nil
        blocks = []
        store.blocks = [:]
        photo = caption
        screen.view.nativeParagraphAttributedText = caption.text
        publish(animated: false)
        scrollToTop()
    }

    func clear() {
        cancelFold()
        message = nil
        photo = nil
        blocks = []
        store.blocks = [:]
        registry.unregister("photo")
        screen.view.nativeParagraphAttributedText = nil
        publish(animated: false)
    }

    func refresh(animated: Bool) {
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        for block in blocks {
            block.update(transition: transition)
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
        if animated {
            screen.view.runtime.set("box", value, animation: 0.2)
        } else {
            screen.view.runtime.set("box", value)
        }
    }

    private func scrollToTop() {
        if scrollOffset != 0 {
            screen.handle("scrollTo", [.double(0)])
        }
    }

    private func publish(animated: Bool) {
        let items: [Value] = blocks.map { block in
            .record([
                "name": .string(block.panelName),
                "width": .double(Double(block.section.size.width)),
                "height": .double(Double(block.section.size.height)),
            ])
        }
        var spans: [Value] = []
        var spoken = ""
        var photoSize = CGSize.zero
        if let photo, let layout = photo.layout {
            let generation = registry.register("photo", layout.withPaletteIdentity(screen.view.theme.identity))
            spans = [.record(["text": .string(photo.text.string), "host": .string("photo"), "gen": .int(Int(generation))])]
            spoken = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(photo.text))
            photoSize = layout.size
        } else {
            registry.unregister("photo")
        }
        let value: Value = .record([
            "blocks": .list(items),
            "photo": .list(spans),
            "photoWidth": .double(Double(photoSize.width)),
            "photoHeight": .double(Double(photoSize.height)),
            "spoken": .string(spoken),
        ])
        screen.view.runtime.set("caption", value, animation: animated ? 0.2 : 0)
        screen.view.updateNow()
    }

    private func handleScroll(_ event: NSEvent) -> Bool {
        guard !isFolding else { return true }
        var frame = view.frame
        let documentHeight = self.documentHeight
        let offset = scrollOffset
        func nextScroll() -> CGFloat {
            max(0, min(offset - event.scrollingDeltaY, documentHeight - frame.height))
        }
        if offset == 0 {
            let height = GalleryCaptionScroll.height(current: frame.height, scrollingDeltaY: event.scrollingDeltaY, documentHeight: documentHeight)
            frame.size.height = height
            view.frame = frame
            if height == GalleryCaptionScroll.reach, documentHeight > GalleryCaptionScroll.reach {
                scroll(to: nextScroll())
            }
        } else {
            scroll(to: nextScroll())
        }
        return true
    }

    private func scroll(to offset: CGFloat) {
        screen.handle("scrollTo", [.double(Double(offset))])
    }

    private func showPhotoMenu(_ request: LoomTextMenu) {
        guard let photo else { return }
        if photo.menuSelection == nil {
            photo.menuSelection = request.attributedText?.string
        }
        let selection = photo.menuSelection
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(localizedString("Text.Copy"), handler: {
            if let selection {
                LoomView.copyPlainText(selection)
            }
        }, itemImage: TextView.context_copy_animation))
        AppMenu.show(menu: menu, event: request.event, for: view)
    }
}
