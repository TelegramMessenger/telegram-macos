import Cocoa
import TGUIKit
import TelegramTheme
import TelegramContext
import TelegramCore
import Postbox
import Localization
import SwiftSignalKit
import WalletContext
import UniqueGiftRenderer

@available(macOS 10.15, *)
final class WalletCollectablesGridView: NSView, WalletCollectablesGrid {
    private final class Entry {
        weak var tile: WalletCollectibleTileView?

        init(_ tile: WalletCollectibleTileView) {
            self.tile = tile
        }
    }

    static let columns = 3
    static let spacing: CGFloat = 10

    let stage: WalletCollectablesStage
    var order: [String] = []
    private var entries: [String: Entry] = [:]
    private var updateScheduled = false

    init(stage: WalletCollectablesStage) {
        self.stage = stage
        super.init(frame: .zero)
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stage.detach(grid: self)
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            stage.attach(grid: self)
            updateTiles(animated: false)
        } else {
            stage.detach(grid: self)
        }
        scheduleUpdate()
    }

    private var liveTiles: [WalletCollectibleTileView] {
        return entries.values.compactMap { $0.tile }
    }

    func register(_ tile: WalletCollectibleTileView) {
        entries = entries.filter { $0.value.tile != nil }
        entries[tile.id] = Entry(tile)
        tile.grid = self
        tile.update(isTaken: stage.isPlaced(tile.id) || stage.isHeld(tile.id), animated: false)
        scheduleUpdate()
    }

    func update(collectibles: [String: WalletContext.Collectible], context: any AccountContextProtocol, environment: WalletUIEnvironment) {
        for tile in liveTiles {
            if let collectible = collectibles[tile.id] {
                tile.update(collectible: collectible, context: context, environment: environment)
            }
        }
        updateTiles(animated: false)
    }

    func refreshVisibility() {
        for tile in liveTiles {
            tile.refreshVisibility()
        }
    }

    func scheduleUpdate() {
        guard !updateScheduled else {
            return
        }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.updateScheduled = false
            self.stage.gridDidUpdate()
        }
    }

    private func orderedVisibleTiles() -> [WalletCollectibleTileView] {
        return liveTiles.filter { $0.isVisibleOnScreen }.sorted { lhs, rhs in
            let a = tileFrame(lhs.id) ?? .zero
            let b = tileFrame(rhs.id) ?? .zero
            return a.minY == b.minY ? a.minX < b.minX : a.minY < b.minY
        }
    }

    var visibleGiftIds: [String] {
        return orderedVisibleTiles().filter { $0.collectible.kind == .gift }.map(\.id)
    }

    var isShown: Bool {
        return window != nil && liveTiles.contains { $0.isVisibleOnScreen }
    }

    func setReturnScale(_ id: String, scale: CGFloat) {
        guard let tile = entries[id]?.tile, let layer = tile.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = walletAmountCenteredTransform(CATransform3DMakeScale(scale, scale, 1), layer: layer)
        CATransaction.commit()
    }

    func setModelWiggle(_ id: String, angle: CGFloat, scale: CGFloat) {
        entries[id]?.tile?.setModelWiggle(angle: angle, scale: scale)
    }

    func tileFrame(_ id: String) -> NSRect? {
        guard window != nil else {
            return nil
        }
        if let tile = entries[id]?.tile, tile.window === window, tile.bounds.width > 0 {
            return tile.convert(tile.bounds, to: self)
        }
        guard let index = order.firstIndex(of: id) else {
            return nil
        }
        for (otherIndex, otherId) in order.enumerated() {
            guard let other = entries[otherId]?.tile, other.window === window, other.bounds.width > 0 else {
                continue
            }
            let frame = other.convert(other.bounds, to: self)
            let columns = WalletCollectablesGridView.columns
            let dx = CGFloat(index % columns - otherIndex % columns) * (frame.width + WalletCollectablesGridView.spacing)
            let dy = CGFloat(index / columns - otherIndex / columns) * (frame.height + WalletCollectablesGridView.spacing)
            return frame.offsetBy(dx: dx, dy: dy)
        }
        return nil
    }

    func updateTiles(animated: Bool) {
        for tile in liveTiles {
            tile.update(isTaken: stage.isPlaced(tile.id) || stage.isHeld(tile.id), animated: animated)
            tile.window?.invalidateCursorRects(for: tile)
        }
    }
}

@available(macOS 10.15, *)
private func walletCollectibleNumberText(_ collectible: WalletContext.Collectible, gift: StarGift.UniqueGift?) -> String? {
    if let gift {
        return "#\(gift.number)"
    }
    guard let range = collectible.name.range(of: "#[0-9]+$", options: .regularExpression) else {
        return nil
    }
    return String(collectible.name[range])
}

private func walletCollectibleRibbonColor(_ rgb: Int32, hue: CGFloat, saturation: CGFloat, brightness: CGFloat) -> NSColor {
    let color = NSColor(rgb: UInt32(bitPattern: rgb) & 0xffffff).usingColorSpace(.sRGB) ?? NSColor(rgb: UInt32(bitPattern: rgb) & 0xffffff)
    var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    return NSColor(hue: min(1, max(0, h * hue)), saturation: min(1, max(0, s * saturation)), brightness: min(1, max(0, b * brightness)), alpha: a)
}

@available(macOS 10.15, *)
func walletCollectibleCellImage(_ artwork: WalletCollectibleArtwork, side: CGFloat, silhouette: Bool, drawModel: Bool = true, patternOnly: Bool = false) -> CGImage? {
    guard side > 0, let source = artwork.styleSource, let art = artwork.art else {
        return nil
    }
    let scale = System.backingScale
    let colors = UniqueGiftColors(center: source.inner, edge: source.outer, pattern: source.pattern).mapped { theme.contentFilter.apply(rgb: $0) }
    let glyph = artwork.pattern.flatMap { UniqueGiftGlyph(image: $0) }?.mask
    guard let background = UniqueGiftBackgroundRenderer.makeImage(geometry: .item(size: NSMakeSize(side, side), giftCenterY: side / 2, cornerRadius: 0, patternOnly: patternOnly), colors: colors, glyph: glyph, scale: scale) else {
        return nil
    }
    let pixels = Int(ceil(side * scale))
    guard let space = CGColorSpace(name: CGColorSpace.sRGB), let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    ctx.draw(background, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    ctx.scaleBy(x: scale, y: scale)
    let icon = side * WalletCollectablesStage.artShare
    let frame = CGRect(x: (side - icon) / 2, y: (side - icon) / 2, width: icon, height: icon)
    if silhouette {
        let tint = walletCollectibleRibbonColor(source.outer, hue: 1, saturation: 1.1, brightness: 0.86)
        if let shape = WalletGiftPattern.tinted(art, color: Int32(bitPattern: UInt32(tint.rgb))) {
            ctx.draw(shape, in: frame)
        }
    } else if drawModel {
        ctx.draw(art, in: frame)
    }
    return ctx.makeImage()
}

@available(macOS 10.15, *)
final class WalletCollectibleTileView: View {
    static func cornerRadius(_ side: CGFloat) -> CGFloat {
        return floor(side * 0.2)
    }

    let id: String
    private(set) var collectible: WalletContext.Collectible
    private let mediaView = View()
    private let cellView = ImageView()
    private var glassView: LiquidGlassView?
    private let modelView = ImageView()
    private let peeledView = ImageView()
    private var peeledKey: String?
    private var ribbonHost: (any WalletCollectibleRibbonHost)?
    private let imageView = TransformImageView(frame: .zero)
    private let lottieView = Control(frame: .zero)
    private let imageFetchDisposable = MetaDisposable()
    private let lottieFetchDisposable = MetaDisposable()
    private let lottieDataDisposable = MetaDisposable()
    private let artworkDisposable = MetaDisposable()
    private var context: (any AccountContextProtocol)?
    private var environment: WalletUIEnvironment?
    private var imageFile: TelegramMediaWebFile?
    private var lottieFile: TelegramMediaWebFile?
    private var lottieContents: Data?
    private var isAnimationVisible = false
    private var isTaken: Bool?

    var isHighlighted: Bool = false {
        didSet {
            if isHighlighted != oldValue {
                alphaValue = isHighlighted ? 0.7 : 1.0
            }
        }
    }

    weak var grid: WalletCollectablesGridView?
    var open: ((WalletContext.Collectible) -> Void)?

    var isVisibleOnScreen: Bool {
        return window != nil && !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty
    }

    override var frame: NSRect {
        didSet {
            if frame.origin != oldValue.origin {
                refreshVisibility()
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshVisibility()
        window?.invalidateCursorRects(for: self)
    }

    func refreshVisibility() {
        setAnimationVisible(isVisibleOnScreen)
        grid?.scheduleUpdate()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point) == nil ? nil : self
    }

    override var mouseDownCanMoveWindow: Bool {
        return false
    }

    override func quickLook(with event: NSEvent) {
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if grid?.stage.canPick(id) == true {
            addCursorRect(bounds, cursor: .openHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        isHighlighted = true
        if let grid, grid.stage.canPick(id) {
            let dragged = grid.stage.track(fromCell: id, in: grid, event: event)
            isHighlighted = false
            if !dragged {
                open?(collectible)
            }
        } else {
            trackClick(event: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let items = grid?.stage.menuItems(for: id), !items.isEmpty else {
            super.rightMouseDown(with: event)
            return
        }
        let menu = ContextMenu()
        for item in items {
            menu.addItem(item)
        }
        AppMenu.show(menu: menu, event: event, for: self)
    }

    private func trackClick(event: NSEvent) {
        guard let window = event.window else {
            isHighlighted = false
            return
        }
        while true {
            guard let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged], until: Date(timeIntervalSinceNow: 0.1), inMode: .eventTracking, dequeue: true) else {
                guard NSEvent.pressedMouseButtons & 1 == 0 else {
                    continue
                }
                isHighlighted = false
                if bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
                    open?(collectible)
                }
                return
            }
            let inside = bounds.contains(convert(next.locationInWindow, from: nil))
            if next.type == .leftMouseUp {
                isHighlighted = false
                if inside {
                    open?(collectible)
                }
                return
            }
            isHighlighted = inside
        }
    }

    override func isAccessibilityElement() -> Bool {
        return TGUIKitAccessibility.isEnabled
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .button
    }

    override func accessibilityLabel() -> String? {
        return collectible.name
    }

    override func accessibilityChildren() -> [Any]? {
        return []
    }

    override func accessibilityPerformPress() -> Bool {
        guard let open else {
            return false
        }
        open(collectible)
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let items = grid?.stage.menuItems(for: id) ?? []
        return items.map { item in
            NSAccessibilityCustomAction(name: item.title, handler: {
                item.handler?()
                return true
            })
        }
    }

    init(_ collectible: WalletContext.Collectible) {
        self.id = collectible.address
        self.collectible = collectible
        super.init(frame: .zero)

        mediaView.isEventLess = true
        mediaView.layer?.masksToBounds = true
        mediaView.layer?.cornerCurve = .continuous
        lottieView.isEventLess = true
        lottieView.isHidden = true
        lottieView.isAccessibilityDecorative = true

        mediaView.addSubview(imageView)
        mediaView.addSubview(lottieView)
        addSubview(mediaView)

        cellView.isEventLess = true
        cellView.isAccessibilityDecorative = true
        cellView.isHidden = true
        cellView.isAccessibilityDecorative = true
        cellView.layer?.masksToBounds = true
        cellView.layer?.cornerCurve = .continuous
        addSubview(cellView)
        modelView.isEventLess = true
        modelView.isAccessibilityDecorative = true
        addSubview(modelView)

        peeledView.isEventLess = true
        peeledView.isAccessibilityDecorative = true
        peeledView.layer?.masksToBounds = true
        peeledView.layer?.cornerCurve = .continuous
        peeledView.layer?.opacity = 0
        addSubview(peeledView)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(collectible.name)
        setAccessibilityValue(collectible.subtitle)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        grid?.scheduleUpdate()
        imageFetchDisposable.dispose()
        lottieFetchDisposable.dispose()
        lottieDataDisposable.dispose()
        artworkDisposable.dispose()
    }

    func update(collectible: WalletContext.Collectible, context: any AccountContextProtocol, environment: WalletUIEnvironment) {
        self.collectible = collectible
        setAccessibilityLabel(collectible.name)
        setAccessibilityValue(collectible.subtitle)
        mediaView.backgroundColor = theme.colors.grayForeground

        let accountChanged = self.context?.account !== context.account
        self.context = context
        self.environment = environment

        let imageFile = walletCollectibleWebFile(collectible.image ?? collectible.thumbnail)
        if accountChanged || imageFile?.resource.id != self.imageFile?.resource.id {
            self.imageFile = imageFile
            imageFetchDisposable.set(nil)
            imageView.clear()
            imageView.isHidden = imageFile == nil
            if let imageFile {
                imageView.setSignal(environment.webFilePhoto(photo: imageFile, scale: backingScaleFactor, useActualDimensions: false))
                imageFetchDisposable.set(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: imageFile.resource)).start())
            }
        }

        let lottieFile = collectible.kind == .gift ? walletCollectibleWebFile(collectible.lottie) : nil
        if accountChanged || lottieFile?.resource.id != self.lottieFile?.resource.id {
            self.lottieFile = lottieFile
            lottieContents = nil
            lottieFetchDisposable.set(nil)
            lottieDataDisposable.set(nil)
            environment.setCollectibleAnimation(in: lottieView, contents: nil, key: "", size: lottieView.frame.size)
            lottieView.isHidden = true
            if let lottieFile {
                let mediaBox = context.account.postbox.mediaBox
                lottieFetchDisposable.set(fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: lottieFile.resource)).start())
                lottieDataDisposable.set((mediaBox.resourceData(lottieFile.resource, attemptSynchronously: false)
                |> filter { $0.complete }
                |> take(1)
                |> deliverOnMainQueue).start(next: { [weak self] data in
                    guard let self, self.lottieFile?.resource.id == lottieFile.resource.id,
                          data.size <= Int64(5 * 1024 * 1024),
                          let fileData = data.read(),
                          let contents = walletCollectibleLottieData(fileData) else {
                        return
                    }
                    self.lottieContents = contents
                    if self.isAnimationVisible {
                        self.playAnimation()
                    }
                }))
            }
        }

        if accountChanged {
            if collectible.kind == .gift {
                artworkDisposable.set(WalletCollectibleArtworks.shared.artwork(collectible, context: context).start(next: { [weak self] _ in
                    guard let self else {
                        return
                    }
                    self.updateRibbon()
                    self.updatePeeled()
                    self.window?.invalidateCursorRects(for: self)
                }))
            } else {
                artworkDisposable.set(nil)
            }
        }
        updateRibbon()
        updatePeeled()
        needsLayout = true
    }

    private func updatePeeled() {
        let side = bounds.width
        let artwork = WalletCollectibleArtworks.shared.current(id)
        let usesGlass = System.liquidGlass && collectible.kind == .gift
        let key = "\(side)|\(artwork.styleSource != nil)|\(artwork.art != nil)|\(artwork.pattern != nil)|\(usesGlass)"
        guard side > 0, key != peeledKey else {
            return
        }
        peeledKey = key
        let cell = walletCollectibleCellImage(artwork, side: side, silhouette: false, drawModel: false)
        if usesGlass, cell != nil, let source = artwork.styleSource {
            let filter = theme.contentFilter
            let tint = UniqueGiftColors(center: source.inner, edge: source.outer, pattern: source.pattern).mapped { filter.apply(rgb: $0) }.cardGlassTint
            if let glassView {
                glassView.customTint = tint
            } else {
                let glass = LiquidGlassView(frame: bounds, cornerRadius: WalletCollectibleTileView.cornerRadius(side), hasShadow: false, customTint: tint)
                glass.isEventLess = true
                glass.parksWhenHidden = true
                glass.isHidden = !isAnimationVisible
                addSubview(glass, positioned: .below, relativeTo: cellView)
                glassView = glass
            }
        } else {
            glassView?.removeFromSuperview()
            glassView = nil
        }
        mediaView.isHidden = glassView != nil
        cellView.image = cell
        modelView.image = artwork.art
        modelView.isHidden = cell == nil
        cellView.isHidden = cell == nil
        peeledView.image = cell == nil ? nil : walletCollectibleCellImage(artwork, side: side, silhouette: true, patternOnly: usesGlass)
        applyTakenState()
    }

    private func applyTakenState() {
        let taken = isTaken == true
        let peels = peeledView.image != nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mediaView.layer?.opacity = taken && !peels ? 0.35 : 1
        cellView.layer?.opacity = taken && peels ? 0 : 1
        modelView.layer?.opacity = taken ? 0 : 1
        peeledView.layer?.opacity = taken && peels ? 1 : 0
        CATransaction.commit()
    }

    private func updateRibbon() {
        let artwork = WalletCollectibleArtworks.shared.current(id)
        guard collectible.kind == .gift, let number = walletCollectibleNumberText(collectible, gift: artwork.gift ?? collectible.nft?.gift) else {
            ribbonHost?.view.isHidden = true
            return
        }
        let ribbon: any WalletCollectibleRibbonHost
        if let existing = ribbonHost {
            ribbon = existing
        } else if let created = environment?.makeCollectibleRibbon() {
            created.view.isHidden = true
            addSubview(created.view)
            ribbonHost = created
            ribbon = created
        } else {
            return
        }
        let outerColor = artwork.styleSource.map { theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: $0.outer))) }
        ribbon.view.isHidden = false
        ribbon.update(text: number, outerColor: outerColor, isDark: theme.colors.isDark)
        needsLayout = true
    }

    func setModelWiggle(angle: CGFloat, scale: CGFloat) {
        let transform = CATransform3DScale(CATransform3DMakeRotation(angle, 0, 0, 1), scale, scale, 1)
        for view in [modelView, lottieView, imageView] {
            if let layer = view.layer {
                layer.transform = walletAmountCenteredTransform(transform, layer: layer)
            }
        }
    }

    func setAnimationVisible(_ visible: Bool) {
        guard isAnimationVisible != visible else {
            return
        }
        isAnimationVisible = visible
        glassView?.isHidden = !visible
        if visible {
            playAnimation()
        }
    }

    private func playAnimation() {
        guard let environment, let lottieContents, let lottieFile, lottieView.frame.width > 0 else {
            return
        }
        environment.setCollectibleAnimation(in: lottieView, contents: lottieContents, key: "wallet_collectible_tile_\(id)_\(lottieFile.resource.id.stringRepresentation)", size: lottieView.frame.size)
        lottieView.isHidden = false
    }

    func update(isTaken: Bool, animated: Bool) {
        guard self.isTaken != isTaken else {
            return
        }
        self.isTaken = isTaken
        applyTakenState()
    }

    override func layout() {
        super.layout()
        let side = bounds.width
        let sizeChanged = mediaView.frame.size != bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mediaView.frame = bounds
        mediaView.layer?.cornerRadius = WalletCollectibleTileView.cornerRadius(side)
        cellView.frame = bounds.insetBy(dx: 1, dy: 1)
        glassView?.frame = bounds
        glassView?.cornerRadius = WalletCollectibleTileView.cornerRadius(side)
        let modelSide = side * WalletCollectablesStage.artShare
        modelView.frame = NSMakeRect((side - modelSide) / 2, (side - modelSide) / 2, modelSide, modelSide)
        cellView.layer?.cornerRadius = WalletCollectibleTileView.cornerRadius(side)
        peeledView.frame = bounds
        peeledView.layer?.cornerRadius = WalletCollectibleTileView.cornerRadius(side)
        imageView.frame = bounds
        lottieView.frame = bounds
        if let ribbonHost {
            ribbonHost.view.frame = ribbonHost.cardFrame(in: bounds.size)
        }
        CATransaction.commit()
        updatePeeled()
        if sizeChanged {
            imageView.set(arguments: TransformImageArguments(corners: ImageCorners(), imageSize: bounds.size, boundingSize: bounds.size, intrinsicInsets: NSEdgeInsets()))
            if isAnimationVisible {
                playAnimation()
            }
        }
    }
}
