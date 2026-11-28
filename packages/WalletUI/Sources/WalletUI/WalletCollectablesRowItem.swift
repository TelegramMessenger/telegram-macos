import Cocoa
import TGUIKit
import TelegramTheme
import TelegramContext
import TelegramCore
import Postbox
import Localization
import GeneralRows
import SwiftSignalKit
import WalletContext
import UniqueGiftRenderer
import UniqueGiftBackground

@available(macOS 10.15, *)
final class WalletCollectablesRowItem: GeneralRowItem {
    static let spacing: CGFloat = 10
    static let columns: Int = 3

    fileprivate let context: any AccountContextProtocol
    fileprivate let environment: WalletUIEnvironment
    fileprivate let collectibles: [WalletContext.Collectible]
    fileprivate let stage: WalletCollectablesStage
    fileprivate let open: (WalletContext.Collectible) -> Void

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, environment: WalletUIEnvironment, collectibles: [WalletContext.Collectible], stage: WalletCollectablesStage, viewType: GeneralViewType, open: @escaping (WalletContext.Collectible) -> Void) {
        self.context = context
        self.environment = environment
        self.collectibles = collectibles
        self.stage = stage
        self.open = open
        super.init(initialSize, stableId: stableId, viewType: viewType)
    }

    var tileSide: CGFloat {
        return floor((blockWidth - WalletCollectablesRowItem.spacing * CGFloat(WalletCollectablesRowItem.columns - 1)) / CGFloat(WalletCollectablesRowItem.columns))
    }

    override var height: CGFloat {
        let rows = (collectibles.count + WalletCollectablesRowItem.columns - 1) / WalletCollectablesRowItem.columns
        return tileSide * CGFloat(rows) + WalletCollectablesRowItem.spacing * CGFloat(max(0, rows - 1))
    }

    override var instantlyResize: Bool {
        return true
    }

    override func viewClass() -> AnyClass {
        return WalletCollectablesRowView.self
    }

    override var accessibilityLabel: String? {
        return strings().walletControllerCollectibles
    }
}

@available(macOS 10.15, *)
private final class WalletCollectablesRowView: TableRowView {
    private let gridView = WalletCollectablesGridView(frame: .zero)

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        addSubview(gridView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? WalletCollectablesRowItem else {
            return
        }
        gridView.set(collectibles: item.collectibles, context: item.context, environment: item.environment, stage: item.stage, open: item.open)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? WalletCollectablesRowItem else {
            return
        }
        gridView.frame = NSMakeRect(floorToScreenPixels(backingScaleFactor, (frame.width - item.blockWidth) / 2), 0, item.blockWidth, item.height)
        gridView.layout(tileSide: item.tileSide)
    }
}

@available(macOS 10.15, *)
private final class WalletCollectablesGridView: View, WalletCollectablesGrid {
    private var tiles: [WalletCollectibleTileView] = []
    private var stage: WalletCollectablesStage?
    private var open: ((WalletContext.Collectible) -> Void)?
    private var scrollObserver: NSObjectProtocol?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
        }
    }

    func set(collectibles: [WalletContext.Collectible], context: any AccountContextProtocol, environment: WalletUIEnvironment, stage: WalletCollectablesStage, open: @escaping (WalletContext.Collectible) -> Void) {
        self.open = open
        let existing = Dictionary(tiles.map { ($0.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        let updated = collectibles.map { collectible -> WalletCollectibleTileView in
            let tile = existing[collectible.address] ?? WalletCollectibleTileView(collectible)
            tile.update(collectible: collectible, context: context, environment: environment)
            return tile
        }
        let ids = Set(updated.map(\.id))
        for tile in tiles where !ids.contains(tile.id) {
            tile.removeFromSuperview()
        }
        for tile in updated where tile.superview !== self {
            addSubview(tile)
        }
        for tile in updated {
            tile.accessibilityOpen = { [weak self, weak tile] in
                if let tile {
                    self?.openTile(tile)
                }
            }
            tile.accessibilityMenuItems = { [weak self, weak tile] in
                guard let tile else {
                    return nil
                }
                return self?.stage?.menuItems(for: tile.id)
            }
        }
        tiles = updated

        if self.stage !== stage {
            self.stage?.detach(grid: self)
            self.stage = stage
        }
        if window != nil {
            stage.attach(grid: self)
        }
        updateTiles(animated: false)
        updateVisibility()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
            self.scrollObserver = nil
        }
        if window != nil {
            stage?.attach(grid: self)
            updateTiles(animated: false)
            if let clipView = enclosingScrollView?.contentView {
                scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clipView, queue: nil, using: { [weak self] _ in
                    self?.updateVisibility()
                })
            }
        } else {
            stage?.detach(grid: self)
        }
        updateVisibility()
    }

    func layout(tileSide: CGFloat) {
        for (index, tile) in tiles.enumerated() {
            let column = index % WalletCollectablesRowItem.columns
            let row = index / WalletCollectablesRowItem.columns
            tile.frame = NSMakeRect(CGFloat(column) * (tileSide + WalletCollectablesRowItem.spacing), CGFloat(row) * (tileSide + WalletCollectablesRowItem.spacing), tileSide, tileSide)
        }
        window?.invalidateCursorRects(for: self)
        updateVisibility()
    }

    private func updateVisibility() {
        let visible = window != nil ? visibleRect : .zero
        for tile in tiles {
            tile.setAnimationVisible(!visible.isEmpty && tile.frame.intersects(visible))
        }
        stage?.gridDidUpdate()
    }

    var visibleGiftIds: [String] {
        return tiles.filter { $0.collectible.kind == .gift && $0.frame.intersects(visibleRect) }.map(\.id)
    }

    var isShown: Bool {
        return window != nil && !visibleRect.isEmpty && !isHiddenOrHasHiddenAncestor
    }

    func setReturnScale(_ id: String, scale: CGFloat) {
        guard let tile = tiles.first(where: { $0.id == id }), let layer = tile.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = walletAmountCenteredTransform(CATransform3DMakeScale(scale, scale, 1), layer: layer)
        CATransaction.commit()
    }

    func setModelWiggle(_ id: String, angle: CGFloat, scale: CGFloat) {
        tiles.first(where: { $0.id == id })?.setModelWiggle(angle: angle, scale: scale)
    }

    func tileFrame(_ id: String) -> NSRect? {
        return tiles.first(where: { $0.id == id })?.frame
    }

    func updateTiles(animated: Bool) {
        guard let stage else {
            return
        }
        for tile in tiles {
            tile.update(isTaken: stage.isPlaced(tile.id) || stage.isHeld(tile.id), animated: animated)
        }
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let stage else {
            return
        }
        for tile in tiles where stage.canPick(tile.id) {
            addCursorRect(tile.frame, cursor: .openHand)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point) == nil ? nil : self
    }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityChildren()
        }
        return tiles
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard TGUIKitAccessibility.isEnabled, let window else {
            return super.accessibilityHitTest(point)
        }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        return tiles.first(where: { $0.frame.contains(local) }) ?? super.accessibilityHitTest(point)
    }

    override var mouseDownCanMoveWindow: Bool {
        return false
    }

    override func quickLook(with event: NSEvent) {
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let tile = tiles.first(where: { $0.frame.contains(point) }) else {
            super.mouseDown(with: event)
            return
        }
        tile.isHighlighted = true
        if let stage, stage.canPick(tile.id) {
            let dragged = stage.track(fromCell: tile.id, in: self, event: event)
            tile.isHighlighted = false
            if !dragged {
                openTile(tile)
            }
        } else {
            trackClick(on: tile, event: event)
        }
    }

    private func openTile(_ tile: WalletCollectibleTileView) {
        open?(tile.collectible)
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let stage, let tile = tiles.first(where: { $0.frame.contains(point) }), let items = stage.menuItems(for: tile.id), !items.isEmpty else {
            super.rightMouseDown(with: event)
            return
        }
        let menu = ContextMenu()
        for item in items {
            menu.addItem(item)
        }
        AppMenu.show(menu: menu, event: event, for: self)
    }

    private func trackClick(on tile: WalletCollectibleTileView, event: NSEvent) {
        guard let window = event.window else {
            tile.isHighlighted = false
            return
        }
        while true {
            guard let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged], until: Date(timeIntervalSinceNow: 0.1), inMode: .eventTracking, dequeue: true) else {
                guard NSEvent.pressedMouseButtons & 1 == 0 else {
                    continue
                }
                tile.isHighlighted = false
                if tile.frame.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
                    openTile(tile)
                }
                return
            }
            let inside = tile.frame.contains(convert(next.locationInWindow, from: nil))
            if next.type == .leftMouseUp {
                tile.isHighlighted = false
                if inside {
                    openTile(tile)
                }
                return
            }
            tile.isHighlighted = inside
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
private final class WalletCollectibleTileView: View {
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
    private let ribbonView = GiftRibbonView(frame: GiftRibbonView.cardSize.bounds)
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

    var accessibilityOpen: (() -> Void)?
    var accessibilityMenuItems: (() -> [ContextMenuItem]?)?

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
        guard let accessibilityOpen else {
            return false
        }
        accessibilityOpen()
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let items = accessibilityMenuItems?() ?? []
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
        isEventLess = true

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

        ribbonView.isHidden = true
        addSubview(ribbonView)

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
                    self?.updateRibbon()
                    self?.updatePeeled()
                    guard let grid = self?.superview else {
                        return
                    }
                    grid.window?.invalidateCursorRects(for: grid)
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
                let glass = LiquidGlassView(frame: bounds, cornerRadius: WalletCollectibleTileView.cornerRadius(side), hasShadow: false, customTint: tint, retintsInPlace: true)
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
            ribbonView.isHidden = true
            return
        }
        let colors: [NSColor]
        if let source = artwork.styleSource {
            colors = GiftRibbonPalette.collectible(outer: theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: source.outer))))
        } else {
            colors = GiftRibbonPalette.blue(isDark: theme.colors.isDark)
        }
        ribbonView.isHidden = false
        ribbonView.update(text: number, colors: colors, direction: .mirroredDiagonal)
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
        ribbonView.frame = GiftRibbonView.cardFrame(in: bounds.size)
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
