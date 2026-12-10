import Cocoa
import Foundation
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import UniqueGiftBackground

public enum GiftCraftingSlotState {
    case idle
    case crafting
    case failed(gifts: [ProfileGiftsContext.State.StarGift])
}

public struct GiftCraftingChanceBadge {
    public enum Style {
        case backdrop([NSColor])
        case pattern(fileId: Int64)
    }
    public let style: Style
    public let name: String
    public let percent: Int
    public init(style: Style, name: String, percent: Int) {
        self.style = style
        self.name = name
        self.percent = percent
    }
}

public struct GiftCraftingAreaInput {
    public let context: (any AccountContextProtocol)
    public let selectedSlots: [ProfileGiftsContext.State.StarGift?]
    public let selectedCount: Int
    public let successChance: Int
    public let variantsCount: Int
    public let giftFile: TelegramMediaFile?
    public let initialGiftRef: StarGiftReference?
    public let backdropChances: [GiftCraftingChanceBadge]
    public let patternChances: [GiftCraftingChanceBadge]
    public let craftingState: GiftCraftingSlotState
    public let dismiss: () -> Void
    public let craft: (@escaping () -> Void, @escaping (ProfileGiftsContext.State.StarGift) -> Void, @escaping ([ProfileGiftsContext.State.StarGift]) -> Void, @escaping () -> Void) -> Void
    public let removeGift: (ProfileGiftsContext.State.StarGift) -> Void
    public let showModels: () -> Void
    public let showMarketplace: (Int) -> Void
    public let showAbout: () -> Void
    public let showBackdropChanceHint: (String, Int) -> Void
    public let showPatternChanceHint: (String, Int) -> Void
    public let craftAnother: () -> Void
    public let showSuccess: (StarGift.UniqueGift) -> Void

    public init(context: (any AccountContextProtocol), selectedSlots: [ProfileGiftsContext.State.StarGift?], selectedCount: Int, successChance: Int, variantsCount: Int, giftFile: TelegramMediaFile?, initialGiftRef: StarGiftReference?, backdropChances: [GiftCraftingChanceBadge], patternChances: [GiftCraftingChanceBadge], craftingState: GiftCraftingSlotState, dismiss: @escaping () -> Void, craft: @escaping (@escaping () -> Void, @escaping (ProfileGiftsContext.State.StarGift) -> Void, @escaping ([ProfileGiftsContext.State.StarGift]) -> Void, @escaping () -> Void) -> Void, removeGift: @escaping (ProfileGiftsContext.State.StarGift) -> Void, showModels: @escaping () -> Void, showMarketplace: @escaping (Int) -> Void, showAbout: @escaping () -> Void, showBackdropChanceHint: @escaping (String, Int) -> Void, showPatternChanceHint: @escaping (String, Int) -> Void, craftAnother: @escaping () -> Void, showSuccess: @escaping (StarGift.UniqueGift) -> Void) {
        self.context = context
        self.selectedSlots = selectedSlots
        self.selectedCount = selectedCount
        self.successChance = successChance
        self.variantsCount = variantsCount
        self.giftFile = giftFile
        self.initialGiftRef = initialGiftRef
        self.backdropChances = backdropChances
        self.patternChances = patternChances
        self.craftingState = craftingState
        self.dismiss = dismiss
        self.craft = craft
        self.removeGift = removeGift
        self.showModels = showModels
        self.showMarketplace = showMarketplace
        self.showAbout = showAbout
        self.showBackdropChanceHint = showBackdropChanceHint
        self.showPatternChanceHint = showPatternChanceHint
        self.craftAnother = craftAnother
        self.showSuccess = showSuccess
    }
}

public typealias GiftCraftingButtonEffectFactory = () -> (layer: CALayer, update: (CGSize) -> Void)

public final class GiftCraftingAreaController {
    private let context: any AccountContextProtocol
    private let artwork: GiftCraftingAreaArtwork
    private var session: GiftCraftingAreaSession?

    public var onState: ((Value) -> Void)?

    public init(context: any AccountContextProtocol, backdrops: UniqueGiftLoomImages, makeButtonEffect: @escaping GiftCraftingButtonEffectFactory = { (CALayer(), { _ in }) }) {
        self.context = context
        self.artwork = GiftCraftingAreaArtwork(context: context, backdrops: backdrops, makeButtonEffect: makeButtonEffect)
    }

    public func apply(_ data: GiftCraftingAreaInput?) {
        guard let data else {
            session = nil
            return
        }
        if let session {
            session.apply(data: data, animated: true)
            return
        }
        let created = GiftCraftingAreaSession(context: context, artwork: artwork)
        created.onState = { [weak self] value in
            self?.onState?(value)
        }
        session = created
        created.apply(data: data, animated: false)
    }

    public func handle(_ event: String, _ arguments: [Value]) {
        guard let session else { return }
        session.handle(event, arguments)
    }

    public func handlesImage(_ name: String) -> Bool {
        artwork.handlesImage(name)
    }

    public func loadImage(_ name: String, update: @escaping (CGImage?, Bool) -> Void) {
        update(artwork.loadImage(name), false)
    }

    public func inlineMedia(_ id: String, size: CGSize) -> LoomInlineMedia? {
        artwork.inlineMedia(id, size: size)
    }

    public func makeLayer(_ name: String) -> LoomHostedLayer? {
        artwork.layer(name)
    }

    public func makeMedia(_ name: String) -> LoomNativeControl? {
        name == GiftCraftingAreaArtwork.cubeName ? session?.cube : nil
    }
}
