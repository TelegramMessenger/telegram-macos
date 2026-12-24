import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMedia
import TelegramMediaImages
import UniqueGiftBackground
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI; import PlatformServices

public final class GiftCraftMedia: LoomAudioAssetSource {
    public typealias OwnedGift = ProfileGiftsContext.State.StarGift
    private let context: any AccountContextProtocol
    private let gift: StarGift.UniqueGift, profile: ProfileGiftsContext, craft: CraftGiftsContext
    private let demo: Bool, pickFirst: Bool, introCount: Int
    private let backdrops: UniqueGiftLoomImages
    private var outcome: ((StarGift.UniqueGift?) -> Void)?, pending: (() -> Void)?
    private var gifts: [String: OwnedGift] = [:], initial: OwnedGift?, collection: StarGift.Gift?
    private var stickers: [Int64: TelegramMediaFile] = [:], fetched = Set<Int64>()
    private let fetches = DisposableSet()
    private weak var screen: LoomScreenController?
    private var crafting = false, closed = false

    init(_ context: any AccountContextProtocol, _ gift: StarGift.UniqueGift, _ profile: ProfileGiftsContext, _ pickFirst: Bool, _ demo: Bool, _ outcome: @escaping (StarGift.UniqueGift?) -> Void) {
        LoomShaders.register(bundle: .module)
        (self.context, self.gift, self.profile, self.pickFirst, self.demo, self.outcome) = (context, gift, profile, pickFirst, demo, outcome)
        craft = CraftGiftsContext(account: context.account, giftId: gift.giftId)
        introCount = demo || pickFirst ? 3 : Int(FastSettings.craftAboutShownCountAndIncrement())
        backdrops = UniqueGiftLoomImages(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    deinit { fetches.dispose() }

    func attach(_ screen: LoomScreenController?) {
        self.screen = screen
        _ = screen?.hostObject("giftCraft") { self }
    }

    func close() {
        closed = true
        pending?()
        pending = nil
    }

    private func finish(_ result: OwnedGift?) -> Value {
        crafting = false
        guard let outcome else { return .null }
        let unique = result?.gift.unique
        let value = result.flatMap { record($0) }
        if result != nil && value == nil { return .null }
        for file in unique?.attributes.compactMap(\.file) ?? [] { prefetch(file) }
        self.outcome = nil
        pending = { outcome(unique) }
        if closed { close() }
        return value ?? .null
    }

    public var binding: (id: Int64, craft: CraftGiftsContext, profile: ProfileGiftsContext, appearance: Signal<Void, NoError>,
        state: (CraftGiftsContext.State?, [StarGift.UniqueGift.Attribute]?, StarGift.Gift?) -> Value, item: (String) -> OwnedGift?,
        allowMinted: Bool, busy: (Bool) -> Bool, finish: (OwnedGift?) -> Value, now: () -> Int) {
        (gift.giftId, craft, profile, appearanceSignal |> map { _ in () }, state, { self.gifts[$0] },
         context.appConfiguration.getBoolValue("stargifts_craft_minted_first_source", orElse: false), { active in
            guard !active || (!self.crafting && !self.closed && self.outcome != nil) else { return false }
            self.crafting = active
            return true
         }, finish, { Int(self.context.timestamp) })
    }

    private func prefetch(_ file: TelegramMediaFile) {
        guard fetched.insert(file.fileId.id).inserted else { return }
        fetches.add(freeMediaFileInteractiveFetched(context: context, fileReference: .standalone(media: file)).startStandalone())
    }

    private func sticker(_ file: TelegramMediaFile) -> String {
        stickers[file.fileId.id] = file
        screen?.stickerFiles.register(file)
        return LoomStickerFiles.name(file)
    }

    public func models(_ call: LoomCall) {
        guard let modal = LoomScreens.modal("stars.gift_model_builder", context: context, state: ["onlyCrafted": true], native: ["gift": StarGift.unique(gift)]) else { return }
        let source = (call.origin as? LoomView).map { LoomModalSource.element("craft.viewModels", in: $0) }
        LoomScreens.present(modal, for: call.window(in: context), source: source ?? .automatic)
    }

    public func pick(_ slot: Int, _ ids: [String], _ demo: Bool, _ call: LoomCall) {
        guard (0 ... 3).contains(slot), let collection else { return }
        let excluded = Set(ids.map { StarGiftReference.slug(slug: $0) } + ids.compactMap { gifts[$0]?.reference })
        let view = call.origin as? LoomView
        let window = call.window(in: context)
        let validate: (OwnedGift) -> Bool = { [weak window, weak self] candidate in
            guard window != nil, let self, let unique = candidate.gift.unique else { return false }
            if demo { return true }
            guard candidate.reference != nil else { return false }
            if slot == 0, !unique.canStartCraft(self.context) {
                call.send("picked", [.int(slot), .record(["firstSlot": .bool(true)])])
                return false
            }
            return true
        }
        let select: (OwnedGift) -> Void = { [weak self] picked in
            guard let value = self?.record(picked, demoOnly: demo && picked.reference == nil) else { return }
            call.send("picked", [.int(slot), value])
        }
        guard let marketplace = LoomScreens.modal("stars.marketplace", context: context, state: ["craftPickerMode": demo ? "demo" : ""], native: [
            "gift": collection, "craftContext": craft, "excluded": excluded,
            "validate": validate, "select": select,
        ]) else { return }
        LoomScreens.present(marketplace, for: window, source: view.map { .element("craft.slot\(slot)", in: $0) } ?? .automatic)
    }

    private func state(_ owned: CraftGiftsContext.State?, _ attributes: [StarGift.UniqueGift.Attribute]?, _ collection: StarGift.Gift?) -> Value {
        self.collection = collection
        let ownedGifts = (owned?.gifts ?? []).filter { $0.gift.unique?.file != nil }
        var first: Value = .null
        if demo {
            first = record(.placeholder(gift: gift), demoOnly: true) ?? .null
        } else if !pickFirst {
            if let found = ownedGifts.first(where: { $0.gift.unique?.id == gift.id }) {
                self.initial = found
            }
            first = record(self.initial ?? .placeholder(gift: gift, reference: .slug(slug: gift.slug))) ?? .null
        }
        let candidates: [Value] = (attributes ?? []).compactMap { attribute in
            guard case let .model(name, file, rarity, crafted) = attribute, crafted else { return nil }
            prefetch(file)
            return .record([
                "name": .string(name),
                "rarity": rarity.craftValue,
                "sticker": .string(sticker(file)),
                "image": .string("giftCraft:model:\(file.fileId.id):512"),
            ])
        }
        let collectionValue: Value = collection.map { collection in
            .record([
                "id": .string(String(collection.id)),
                "title": .string(collection.title ?? ""),
                "sticker": .string(sticker(collection.file)),
            ])
        } ?? .null
        return .record([
            "ready": true,
            "startDemo": .bool(demo),
            "backdrops": .list((attributes ?? []).compactMap { backdropRecord($0) }),
            "symbols": .list((attributes ?? []).compactMap { symbolRecord($0) }),
            "collection": collectionValue,
            "initial": first,
            "candidates": .list(candidates),
            "introCount": .int(introCount),
            "pickFirst": .bool(pickFirst),
            "timeOffset": .int(Int(context.timestamp) - Int(Date().timeIntervalSince1970)),
            "glass": .bool(System.liquidGlass),
            "defaultRibbon": ribbonColors(5924480),
        ])
    }

    private func record(_ owned: OwnedGift, demoOnly: Bool = false) -> Value? {
        guard let unique = owned.gift.unique else { return nil }
        var model: Value = .null
        var backdrop: Value = .null
        var symbol: Value = .null
        for attribute in unique.attributes {
            switch attribute {
            case let .model(name, file, rarity, crafted):
                model = .record([
                    "name": .string(name),
                    "rarity": rarity.craftValue,
                    "crafted": .bool(crafted),
                    "sticker": .string(sticker(file)),
                    "image": .string("giftCraft:model:\(file.fileId.id):512"),
                ])
            case .backdrop:
                backdrop = backdropRecord(attribute) ?? .null
            case .pattern:
                symbol = symbolRecord(attribute) ?? .null
            case .originalInfo:
                break
            }
        }
        if !demoOnly && (owned.reference != nil || gifts[unique.slug]?.reference == nil) {
            gifts[unique.slug] = owned
        }
        return .record([
            "id": .string(unique.slug),
            "title": .string(unique.title),
            "number": .int(Int(unique.number)),
            "chancePermille": unique.craftChancePermille.map { .int(Int($0)) } ?? .null,
            "canCraftAt": owned.canCraftAt.map { .int(Int($0)) } ?? .null,
            "onchain": .bool(unique.giftAddress != nil),
            "ref": .bool(!demoOnly && owned.reference != nil),
            "demoOnly": .bool(demoOnly),
            "model": model,
            "backdrop": backdrop,
            "symbol": symbol,
        ])
    }

    private func ribbonColors(_ edge: Int32) -> Value {
        .list(collectibleRibbonHex(edge: edge).map(Value.string))
    }

    private func backdropRecord(_ attribute: StarGift.UniqueGift.Attribute) -> Value? {
        guard case let .backdrop(name, id, innerColor, outerColor, patternColor, textColor, rarity) = attribute else { return nil }
        return .record([
            "id": .int(Int(id)),
            "name": .string(name),
            "rarity": rarity.craftValue,
            "center": colorValue(innerColor),
            "edge": colorValue(outerColor),
            "shownCenter": shownColorValue(innerColor),
            "shownEdge": shownColorValue(outerColor),
            "ribbonColors": ribbonColors(outerColor),
            "pattern": colorValue(patternColor),
            "text": colorValue(textColor),
        ])
    }

    private func symbolRecord(_ attribute: StarGift.UniqueGift.Attribute) -> Value? {
        guard case let .pattern(name, file, rarity) = attribute else { return nil }
        backdrops.registerPattern(.file(file))
        stickers[file.fileId.id] = file
        return .record([
            "id": .string(String(file.fileId.id)),
            "name": .string(name),
            "rarity": rarity.craftValue,
            "emoji": .string(LoomMessageImages.name(emoji: file.fileId.id)),
            "image": .string("giftCraft:symbol:\(file.fileId.id)"),
        ])
    }

    private func colorValue(_ color: Int32) -> Value {
        .int(Int(UInt32(bitPattern: color) & 0xffffff))
    }

    private func shownColorValue(_ color: Int32) -> Value {
        .int(Int(theme.contentFilter.apply(rgb: UInt32(bitPattern: color) & 0xffffff)))
    }

    var images: LoomImageSource {
        let pipeline = LoomImagePipeline(), prefix = "giftCraft:model:"
        LoomMessageImages.register(pipeline, prefix: prefix) { [weak self] name, scale in
            let parts = name.dropFirst(prefix.count).split(separator: ":", omittingEmptySubsequences: false)
            guard let self, parts.count == 2, parts[1] == "512", let id = Int64(parts[0]), let file = self.stickers[id] else { return .single(nil) }
            return .single(LoomMessageImages.stillSticker(account: self.context.account, reference: .standalone(media: file), scale: scale, pixels: 512))
        }
        let models = LoomChainedImageSource(.prefix(prefix), fallback: backdrops, localTransforms: pipeline.appliesTransforms) { name, size, scale, options, update in
            if let options { return pipeline.loadImage(name, size: size, scale: scale, options: options, update: update) }
            return pipeline.loadImage(name, size: size, scale: scale, update: update)
        }
        return GiftLoomImages(owner: self, fallback: models, handles: { _, name in name.hasPrefix("giftCraft:symbol:") }, load: { media, name, _, update in
            media.symbol(name, update: update)
        }, inlineMedia: { media, id, size in
            guard let id = LoomStickerFiles.fileId(id), let file = media.stickers[id] else { return nil }
            return LoomAnimatedEmoji(InlineStickerItemLayer(account: media.context.account, file: file, size: size))
        })
    }

    private func symbol(_ name: String, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let id = Int64(name.dropFirst("giftCraft:symbol:".count)) else { return nil }
        if let glyph = UniqueGiftPatternGlyphs.shared.cachedGlyph(fileId: id) {
            update(glyph.template, false)
            return nil
        }
        let pattern: UniqueGiftBackgroundContent.Pattern = stickers[id].map { .file($0) } ?? .fileId(id)
        let glyph = UniqueGiftPatternGlyphs.shared.glyph(context: context, pattern: pattern) |> deliverOnMainQueue
        return LoomImageRequest(cancel: glyph.start(next: { update($0.template, false) }).dispose)
    }

    public var audioAssetScope: String { "stars.giftCraft" }
    public var audioAllowed: Bool { FastSettings.inAppSounds }
    public func audioPayloadData(named name: String) -> Data? {
        guard audioAllowed, name.hasPrefix("giftCraft:") else { return nil }
        let sound = String(name.dropFirst("giftCraft:".count))
        guard ["whoosh", "hit1", "hit2", "hit3", "hit-last", "tick", "lock", "charge", "burst", "reveal", "fail"].contains(sound),
              let url = Bundle.module.url(forResource: sound, withExtension: "tga1", subdirectory: "GiftCraftSounds") else { return nil }
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }
}

extension StarGift.UniqueGift {
    func canStartCraft(_ context: any AccountContextProtocol) -> Bool {
        giftAddress == nil || context.appConfiguration.getBoolValue("stargifts_craft_minted_first_source", orElse: false)
    }
}

extension StarGift.UniqueGift.Attribute.Rarity {
    var craftValue: Value {
        switch self {
        case let .permille(value): return .int(Int(value))
        case .uncommon: return "uncommon"
        case .rare: return "rare"
        case .epic: return "epic"
        case .legendary: return "legendary"
        }
    }
}
