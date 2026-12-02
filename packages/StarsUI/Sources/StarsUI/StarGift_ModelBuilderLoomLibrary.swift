import Cocoa
import Foundation
import TGUIKit
import UniqueGiftBackground
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramMedia
import TelegramMediaUtils
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

public extension StarGift.UniqueGift.Attribute {
    var file: TelegramMediaFile? {
        switch self {
        case .backdrop:
            return nil
        case let .model(_, file, _, _):
            return file
        case let .pattern(_, file, _):
            return file
        case .originalInfo:
            return nil
        }
    }

    var rarity: Rarity {
        switch self {
        case let .backdrop(_, _, _, _, _, _, rarity):
            return rarity
        case let .model(_, _, rarity, _):
            return rarity
        case let .pattern(_, _, rarity):
            return rarity
        case .originalInfo:
            return .permille(0)
        }
    }

    var name: String {
        switch self {
        case let .backdrop(name, _, _, _, _, _, _):
            return name
        case let .model(name, _, _, _):
            return name
        case let .pattern(name, _, _):
            return name
        case .originalInfo:
            return ""
        }
    }
}

struct StarGiftModelBuilderBindings {
    let libraries: LoomLibraries
    let layers: LoomHostedLayerFactory
    let images: LoomImageSource
}

enum StarGift_ModelBuilderLoomLibrary {
    static func make(
        context: any AccountContextProtocol,
        gift: StarGift,
        giftId: Int64,
        defaultMode: StarGift_Builder_Section = .models,
        onlyCraftedModels: Bool = false,
        preloadedAttributes: [StarGift.UniqueGift.Attribute]? = nil,
        isLoading: Bool = false,
        initialModeOverride: String? = nil,
        selectedModel: StarGift.UniqueGift.Attribute? = nil,
        selectedBackdrop: StarGift.UniqueGift.Attribute? = nil,
        selectedSymbol: StarGift.UniqueGift.Attribute? = nil,
        heroPlayPolicy: LottiePlayPolicy = .loop,
        tilePlayPolicy: LottiePlayPolicy = .loop
    ) -> StarGiftModelBuilderBindings {
        let session = StarGiftModelBuilderSession(
            context: context,
            gift: gift,
            giftId: giftId,
            defaultMode: defaultMode,
            onlyCraftedModels: onlyCraftedModels,
            preloadedAttributes: preloadedAttributes,
            isLoading: isLoading,
            initialModeOverride: initialModeOverride,
            selectedModel: selectedModel,
            selectedBackdrop: selectedBackdrop,
            selectedSymbol: selectedSymbol,
            heroPlayPolicy: heroPlayPolicy,
            tilePlayPolicy: tilePlayPolicy
        )
        let libraries = LoomLibraries([LoomTelegramLibraries.giftModelBuilder])
        libraries.implementSource("giftModelBuilder.state") { _, _, update in
            session.start(update: update)
        }
        let layers: LoomHostedLayerFactory = { element in
            session.makeLayer(for: element)
        }
        let backdrops = UniqueGiftLoomImages(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let images = StarGiftModelBuilderImages(fallback: backdrops, tile: { [weak session, weak backdrops] name in
            guard let session, let backdrops else { return nil }
            return session.tileBackdrop(name, images: backdrops)
        })
        return StarGiftModelBuilderBindings(libraries: libraries, layers: layers, images: images)
    }
}

private final class StarGiftModelBuilderSession {
    private let context: any AccountContextProtocol
    private let gift: StarGift
    private let giftId: Int64
    private let defaultMode: StarGift_Builder_Section
    private let onlyCraftedModels: Bool
    private let preloadedAttributes: [StarGift.UniqueGift.Attribute]?
    private let isLoadingOverride: Bool
    private let initialModeOverride: String?
    private let selectedModelOverride: StarGift.UniqueGift.Attribute?
    private let selectedBackdropOverride: StarGift.UniqueGift.Attribute?
    private let selectedSymbolOverride: StarGift.UniqueGift.Attribute?
    private let heroPlayPolicy: LottiePlayPolicy
    private let tilePlayPolicy: LottiePlayPolicy

    private var models: [StarGift.UniqueGift.Attribute] = []
    private var backdrops: [StarGift.UniqueGift.Attribute] = []
    private var symbols: [StarGift.UniqueGift.Attribute] = []

    init(
        context: any AccountContextProtocol,
        gift: StarGift,
        giftId: Int64,
        defaultMode: StarGift_Builder_Section,
        onlyCraftedModels: Bool,
        preloadedAttributes: [StarGift.UniqueGift.Attribute]?,
        isLoading: Bool,
        initialModeOverride: String?,
        selectedModel: StarGift.UniqueGift.Attribute?,
        selectedBackdrop: StarGift.UniqueGift.Attribute?,
        selectedSymbol: StarGift.UniqueGift.Attribute?,
        heroPlayPolicy: LottiePlayPolicy,
        tilePlayPolicy: LottiePlayPolicy
    ) {
        self.context = context
        self.gift = gift
        self.giftId = giftId
        self.defaultMode = defaultMode
        self.onlyCraftedModels = onlyCraftedModels
        self.preloadedAttributes = preloadedAttributes
        self.isLoadingOverride = isLoading
        self.initialModeOverride = initialModeOverride
        self.selectedModelOverride = selectedModel
        self.selectedBackdropOverride = selectedBackdrop
        self.selectedSymbolOverride = selectedSymbol
        self.heroPlayPolicy = heroPlayPolicy
        self.tilePlayPolicy = tilePlayPolicy
    }

    func start(update: @escaping (Value) -> Void) -> () -> Void {
        if let preloadedAttributes {
            if isLoadingOverride {
                update(loadingRecord())
            } else {
                update(prepareRecord(from: preloadedAttributes, seed: 1))
            }
            return {}
        }

        update(loadingRecord())
        let fetchDisposables = DisposableSet()
        let loadDisposable = (context.engine.payments.getStarGiftUpgradeAttributes(giftId: giftId) |> deliverOnMainQueue).startStandalone(next: { [weak self] attributes in
            guard let self, let attributes else { return }
            for attribute in attributes {
                if let file = attribute.file {
                    fetchDisposables.add(freeMediaFileInteractiveFetched(context: self.context, fileReference: .standalone(media: file)).startStandalone())
                }
            }
            let seed = Int(bitPattern: UInt(truncatingIfNeeded: arc4random64()) & 0x3fffffff)
            update(self.prepareRecord(from: attributes, seed: max(1, seed)))
        })
        return {
            loadDisposable.dispose()
            fetchDisposables.dispose()
        }
    }

    func modelFile(at index: Int) -> TelegramMediaFile? {
        guard index >= 0, index < models.count else { return nil }
        return models[index].file
    }

    func symbolFile(at index: Int) -> TelegramMediaFile? {
        guard index >= 0, index < symbols.count else { return nil }
        return symbols[index].file
    }

    func backgroundContent(backdropIndex: Int, symbolIndex: Int) -> UniqueGiftBackgroundContent? {
        guard backdropIndex >= 0, backdropIndex < backdrops.count else { return nil }
        guard case let .backdrop(_, _, inner, outer, patternColor, _, _) = backdrops[backdropIndex] else { return nil }
        let pattern: UniqueGiftBackgroundContent.Pattern? = symbolFile(at: symbolIndex).map { .file($0) }
        return UniqueGiftBackgroundContent(colors: UniqueGiftColors(center: inner, edge: outer, pattern: patternColor), pattern: pattern)
    }

    static let tilePrefix = "giftTileBg:"

    func tileBackdrop(_ name: String, images: UniqueGiftLoomImages) -> String? {
        let parts = name.dropFirst(Self.tilePrefix.count).split(separator: ":")
        guard parts.count == 2, let bIdx = Int(parts[0]), let sIdx = Int(parts[1]),
              let content = backgroundContent(backdropIndex: bIdx, symbolIndex: sIdx) else { return nil }
        return images.backdrop(content, style: .item(giftCenterY: 45, cornerRadius: 14))
    }

    func makeLayer(for element: Element) -> LoomHostedLayer? {
        let name = element.style.image
        if name == "giftHeroSticker" {
            return GiftModelBuilderHeroHost(account: context.account, session: self, playPolicy: heroPlayPolicy)
        }
        if name == "giftHeaderBg" {
            return GiftModelBuilderHeaderBackgroundHost(context: context, session: self)
        }
        if name.hasPrefix("giftTileSticker:") {
            let parts = name.dropFirst("giftTileSticker:".count).split(separator: ":")
            guard parts.count == 2, let idx = Int(parts[1]) else { return nil }
            if parts[0] == "m", let file = modelFile(at: idx) {
                return GiftModelBuilderTileStickerHost(account: context.account, file: file, isSymbol: false, playPolicy: tilePlayPolicy)
            }
            if parts[0] == "s", let file = symbolFile(at: idx) {
                return GiftModelBuilderTileStickerHost(account: context.account, file: file, isSymbol: true, playPolicy: tilePlayPolicy)
            }
        }
        return nil
    }

    private func loadingRecord() -> Value {
        .record([
            "ready": .bool(true),
            "isLoading": .bool(true),
            "title": .string(gift.title),
            "initialMode": .string(initialModeOverride ?? "random"),
            "initialSection": .int(defaultMode.rawValue),
            "initialFilter": .string(onlyCraftedModels ? "craftable" : "primary"),
            "initialModel": .int(-1),
            "initialBackdrop": .int(-1),
            "initialSymbol": .int(-1),
            "seed": .int(1),
            "hasCraftable": .bool(false),
            "primaryCount": .int(0),
            "craftableCount": .int(0),
            "models": .list([]),
            "backdrops": .list([]),
            "symbols": .list([]),
        ])
    }

    private func prepareRecord(from attributes: [StarGift.UniqueGift.Attribute], seed: Int) -> Value {
        var parsedModels: [StarGift.UniqueGift.Attribute] = []
        var parsedBackdrops: [StarGift.UniqueGift.Attribute] = []
        var parsedSymbols: [StarGift.UniqueGift.Attribute] = []
        for attribute in attributes {
            switch attribute {
            case .model:
                parsedModels.append(attribute)
            case .backdrop:
                parsedBackdrops.append(attribute)
            case .pattern:
                parsedSymbols.append(attribute)
            case .originalInfo:
                break
            }
        }

        var initialMode = initialModeOverride ?? "random"
        var initialModel = -1
        var initialBackdrop = -1
        var initialSymbol = -1

        if selectedModelOverride != nil || selectedBackdropOverride != nil || selectedSymbolOverride != nil {
            if let m = selectedModelOverride, let idx = parsedModels.firstIndex(of: m) {
                initialModel = idx
            }
            if let b = selectedBackdropOverride, let idx = parsedBackdrops.firstIndex(of: b) {
                initialBackdrop = idx
            }
            if let s = selectedSymbolOverride, let idx = parsedSymbols.firstIndex(of: s) {
                initialSymbol = idx
            }
        } else if case let .unique(uniqueGift) = gift {
            if initialModeOverride == nil {
                initialMode = "custom"
            }
            for attribute in uniqueGift.attributes {
                switch attribute {
                case .model:
                    if let idx = parsedModels.firstIndex(where: { $0.name == attribute.name }) {
                        let item = parsedModels.remove(at: idx)
                        parsedModels.insert(item, at: 0)
                        initialModel = 0
                    }
                case .backdrop:
                    if let idx = parsedBackdrops.firstIndex(where: { $0.name == attribute.name }) {
                        let item = parsedBackdrops.remove(at: idx)
                        parsedBackdrops.insert(item, at: 0)
                        initialBackdrop = 0
                    }
                case .pattern:
                    if let idx = parsedSymbols.firstIndex(where: { $0.name == attribute.name }) {
                        let item = parsedSymbols.remove(at: idx)
                        parsedSymbols.insert(item, at: 0)
                        initialSymbol = 0
                    }
                case .originalInfo:
                    break
                }
            }
        }

        self.models = parsedModels
        self.backdrops = parsedBackdrops
        self.symbols = parsedSymbols

        var primaryCount = 0
        var craftableCount = 0
        var modelValues: [Value] = []
        modelValues.reserveCapacity(parsedModels.count)
        for (i, attr) in parsedModels.enumerated() {
            var crafted = false
            if case let .model(_, _, _, isCrafted) = attr {
                crafted = isCrafted
            }
            if crafted { craftableCount += 1 } else { primaryCount += 1 }
            modelValues.append(.record([
                "index": .int(i),
                "id": .string("\(i)"),
                "name": .string(attr.name),
                "rarity": .string(attr.rarity.badgeText),
                "badgeColor": .string(attr.rarity.badgeColor.map(Self.hex) ?? ""),
                "crafted": .bool(crafted),
                "media": .string("giftTileSticker:m:\(i)"),
            ]))
        }

        var backdropValues: [Value] = []
        backdropValues.reserveCapacity(parsedBackdrops.count)
        for (i, attr) in parsedBackdrops.enumerated() {
            var tintHex = "#5288C1"
            if case let .backdrop(_, _, inner, outer, patternColor, _, _) = attr {
                let filtered = UniqueGiftBackgroundContent(colors: UniqueGiftColors(center: inner, edge: outer, pattern: patternColor), pattern: nil)
                tintHex = Self.hex(NSColor(filtered.colors.center))
            }
            backdropValues.append(.record([
                "index": .int(i),
                "id": .string("\(i)"),
                "name": .string(attr.name),
                "rarity": .string(attr.rarity.badgeText),
                "badgeColor": .string(attr.rarity.badgeColor.map(Self.hex) ?? ""),
                "tint": .string(tintHex),
                "key": .string("\(i)"),
            ]))
        }

        var symbolValues: [Value] = []
        symbolValues.reserveCapacity(parsedSymbols.count)
        for (i, attr) in parsedSymbols.enumerated() {
            symbolValues.append(.record([
                "index": .int(i),
                "id": .string("\(i)"),
                "name": .string(attr.name),
                "rarity": .string(attr.rarity.badgeText),
                "badgeColor": .string(attr.rarity.badgeColor.map(Self.hex) ?? ""),
                "key": .string("\(i)"),
                "media": .string("giftTileSticker:s:\(i)"),
            ]))
        }

        return .record([
            "ready": .bool(true),
            "isLoading": .bool(false),
            "title": .string(gift.title),
            "initialMode": .string(initialMode),
            "initialSection": .int(defaultMode.rawValue),
            "initialFilter": .string(onlyCraftedModels ? "craftable" : "primary"),
            "initialModel": .int(initialModel),
            "initialBackdrop": .int(initialBackdrop),
            "initialSymbol": .int(initialSymbol),
            "seed": .int(seed),
            "hasCraftable": .bool(craftableCount > 0),
            "primaryCount": .int(primaryCount),
            "craftableCount": .int(craftableCount),
            "models": .list(modelValues),
            "backdrops": .list(backdropValues),
            "symbols": .list(symbolValues),
        ])
    }

    private static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        func b(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return String(format: "#%02X%02X%02X", b(c.redComponent), b(c.greenComponent), b(c.blueComponent))
    }
}

private final class GiftModelBuilderHeaderBackgroundHost: LoomHostedLayer {
    let layer = CALayer()
    private weak var context: (any AccountContextProtocol)?
    private weak var session: StarGiftModelBuilderSession?
    private var content: UniqueGiftBackgroundContent?
    private var displayedContent: UniqueGiftBackgroundContent?
    private var backgrounds: [UniqueGiftBackgroundLayer] = []
    private var pendingBackground: UniqueGiftBackgroundLayer?
    private var previousSize: CGSize = .zero
    private var lastKey: Int = -1

    init(context: any AccountContextProtocol, session: StarGiftModelBuilderSession) {
        self.context = context
        self.session = session
        layer.masksToBounds = true
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard let context, let session else { return }
        if previousSize != size {
            previousSize = size
            let rect = CGRect(origin: .zero, size: size)
            if let last = backgrounds.last {
                finish(last)
                last.frame = rect
                last.renderScale = scale
                last.renderColorSpace = space
            }
            pendingBackground?.frame = rect
            pendingBackground?.renderScale = scale
            pendingBackground?.renderColorSpace = space
        }

        let key = Int(element.style.value)
        let bIdx = key / 10000
        let sIdx = key % 10000
        guard let nextContent = session.backgroundContent(backdropIndex: bIdx, symbolIndex: sIdx) else { return }
        if lastKey == key && self.content == nextContent { return }
        let animate = self.content != nil && size.width > 0 && size.height > 0
        lastKey = key
        self.content = nextContent

        pendingBackground?.onContentReady = nil
        pendingBackground?.removeFromSuperlayer()
        pendingBackground = nil

        let background = UniqueGiftBackgroundLayer()
        background.frame = CGRect(origin: .zero, size: size)
        background.renderScale = scale
        background.renderColorSpace = space
        layer.addSublayer(background)

        let center = CGPoint(x: size.width / 2, y: 104)
        if animate {
            pendingBackground = background
            background.opacity = 0
            background.onContentReady = { [weak self, weak background] in
                guard let self, let background, self.pendingBackground === background else { return }
                background.onContentReady = nil
                self.pendingBackground = nil
                self.reveal(background, content: nextContent, center: center, size: size, animated: true)
            }
        } else {
            reveal(background, content: nextContent, center: center, size: size, animated: false)
        }
        background.update(context: context, content: nextContent, style: .animatedHeader(patternCenterY: center.y), animated: false)
        background.layoutIfNeeded()
    }

    private func reveal(_ background: UniqueGiftBackgroundLayer, content: UniqueGiftBackgroundContent, center: CGPoint, size: CGSize, animated: Bool) {
        let changesColors = displayedContent?.colors != content.colors
        let changesPattern = displayedContent?.pattern != content.pattern
        displayedContent = content
        background.opacity = 1
        backgrounds.append(background)
        while backgrounds.count > 3 { backgrounds.removeFirst().removeFromSuperlayer() }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let reveal = animated && changesColors && !reduce ? GiftBuilderAppearanceReveal(center: center, size: size, startTime: CACurrentMediaTime()) : nil
        guard animated else {
            finish(background)
            return
        }
        if let reveal {
            background.mask = reveal.makeMask(frame: CGRect(origin: .zero, size: size), completion: { [weak self, weak background] in
                if let background { self?.finish(background) }
            })
        } else {
            background.animateAlpha(from: 0, to: 1, duration: 0.25, completion: { [weak self, weak background] _ in
                if let background { self?.finish(background) }
            })
        }
        if changesPattern && !reduce {
            background.animatePatternTransition()
        }
    }

    private func finish(_ background: UniqueGiftBackgroundLayer) {
        guard let index = backgrounds.firstIndex(where: { $0 === background }) else { return }
        background.mask = nil
        let removed = Array(backgrounds.prefix(index))
        backgrounds.removeFirst(index)
        for item in removed { item.removeFromSuperlayer() }
    }
}

private final class GiftModelBuilderTileStickerHost: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private let file: TelegramMediaFile
    private let isSymbol: Bool
    private let playPolicy: LottiePlayPolicy
    private var sticker: InlineStickerItemLayer?
    private weak var view: NSView?

    init(account: Account, file: TelegramMediaFile, isSymbol: Bool, playPolicy: LottiePlayPolicy) {
        self.account = account
        self.file = file
        self.isSymbol = isSymbol
        self.playPolicy = playPolicy
    }

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, sticker?.frame.size != size else { return }
        sticker?.removeFromSuperlayer()
        let colors: (TelegramMediaFile) -> [LottieColor] = isSymbol ? { _ in [.init(keyPath: "", color: NSColor(0xffffff))] } : { _ in [] }
        let current = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: playPolicy, getColors: colors)
        current.superview = view
        current.triggerNextState = { [weak current] _ in current?.ignorePreview = true }
        current.frame = CGRect(origin: .zero, size: size)
        current.isPlayable = true
        layer.addSublayer(current)
        sticker = current
    }
}

private final class GiftModelBuilderHeroHost: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private weak var session: StarGiftModelBuilderSession?
    private let playPolicy: LottiePlayPolicy
    private weak var view: NSView?
    private var current: GiftStickerHost?
    private var pending: GiftStickerHost?
    private var outgoing: GiftStickerHost?
    private var modelId: MediaId?

    init(account: Account, session: StarGiftModelBuilderSession, playPolicy: LottiePlayPolicy) {
        self.account = account
        self.session = session
        self.playPolicy = playPolicy
        layer.masksToBounds = false
    }

    func hosted(in view: NSView?) {
        self.view = view
        current?.hosted(in: view)
        pending?.hosted(in: view)
        outgoing?.hosted(in: view)
    }

    private func makeHost(file: TelegramMediaFile, size: CGSize) -> GiftStickerHost {
        let host = GiftStickerHost(account: account, file: file, playPolicy: playPolicy)
        host.layer.anchorPoint = .zero
        host.layer.frame = CGRect(origin: .zero, size: size)
        layer.addSublayer(host.layer)
        host.hosted(in: view)
        return host
    }

    private func discardPending() {
        pending?.onReady = nil
        pending?.layer.removeFromSuperlayer()
        pending = nil
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, let file = session?.modelFile(at: Int(element.style.value)) else { return }
        let bounds = CGRect(origin: .zero, size: size)
        if modelId == file.fileId {
            for host in [current, pending] {
                host?.layer.frame = bounds
                host?.updateFile(file, size: size)
            }
            return
        }
        modelId = file.fileId
        discardPending()
        outgoing?.layer.removeFromSuperlayer()
        outgoing = nil
        let incoming = makeHost(file: file, size: size)
        guard let previous = current else {
            current = incoming
            incoming.updateFile(file, size: size)
            return
        }
        incoming.layer.opacity = 0
        pending = incoming
        incoming.onReady = { [weak self, weak incoming] in
            guard let self, let incoming, self.pending === incoming else { return }
            incoming.onReady = nil
            self.pending = nil
            self.reveal(incoming, replacing: previous)
        }
        incoming.updateFile(file, size: size)
    }

    private func reveal(_ incoming: GiftStickerHost, replacing previous: GiftStickerHost) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        current = incoming
        incoming.layer.opacity = 1
        outgoing = previous
        previous.layer.animateAlpha(from: CGFloat(previous.layer.presentation()?.opacity ?? 1), to: 0, duration: 0.22, removeOnCompletion: false, completion: { [weak self, weak previous] _ in
            previous?.layer.removeFromSuperlayer()
            if self?.outgoing === previous { self?.outgoing = nil }
        })
        previous.layer.opacity = 0
        incoming.layer.animateAlpha(from: 0, to: 1, duration: 0.3)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            previous.layer.animateScaleCenter(from: previous.layer.presentation()?.transform.m11 ?? 1, to: 0.86, duration: 0.22, removeOnCompletion: false)
            incoming.layer.animateScaleSpring(from: 0.8, to: 1, duration: 0.6)
            incoming.layer.animatePosition(from: NSMakePoint(0, 12), to: .zero, duration: 0.5, timingFunction: .spring, additive: true)
        }
        CATransaction.commit()
    }
}

private final class StarGiftModelBuilderImages: LoomImageSource {
    private let fallback: LoomImageSource?
    private let tile: (String) -> String?

    init(fallback: LoomImageSource?, tile: @escaping (String) -> String?) {
        self.fallback = fallback
        self.tile = tile
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("giftBuilderIcon:") || name.hasPrefix(StarGiftModelBuilderSession.tilePrefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix("giftBuilderIcon:") && !name.hasPrefix(StarGiftModelBuilderSession.tilePrefix) && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(StarGiftModelBuilderSession.tilePrefix) {
            guard let backdrop = tile(name) else {
                update(nil, false)
                return nil
            }
            return fallback?.loadImage(backdrop, size: size, scale: scale, update: update)
        }
        switch name {
        case "giftBuilderIcon:play":
            update(TelegramThemeHooks.shared.image(.iconVideoPlayerPlay).precomposed(.white), false)
            return nil
        case "giftBuilderIcon:pause":
            update(TelegramThemeHooks.shared.image(.iconVideoPlayerPause).precomposed(.white), false)
            return nil
        default:
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("giftBuilderIcon:") || name.hasPrefix(StarGiftModelBuilderSession.tilePrefix) {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}
