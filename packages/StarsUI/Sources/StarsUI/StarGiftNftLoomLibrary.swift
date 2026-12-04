import Cocoa
import CoreText
import Foundation
import TGUIKit
import UniqueGiftBackground
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import InAppSettings
import TelegramTheme
import TelegramContext
import InlineStickers
import TelegramUtils
import InputDataUI
import AvatarUI
import AlertsUI
import TelegramMediaUtils
import TelegramMedia
import LocalAnimations
import CurrencyFormat
import PremiumStatusUI
import SceneEffects
import PremiumUI
import DateUtils
import FoundationUtils
import InputView
import InputTextView
import InlineStickerLayer
import AppAnalytics
import ShortPeerRow
import LoomCore
import LoomTelegram
import LoomUI

enum StarGiftLoomFormat {
    static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        func byte(_ v: CGFloat) -> UInt32 {
            UInt32(max(0, min(255, (v * 255).rounded())))
        }
        let v = byte(c.redComponent) << 24 | byte(c.greenComponent) << 16 | byte(c.blueComponent) << 8 | byte(c.alphaComponent)
        return "#" + String(format: "%08x", v)
    }

    static func weight(_ font: NSFont) -> String {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let w = (traits?[.weight] as? CGFloat) ?? 0
        if w >= NSFont.Weight.bold.rawValue - 0.01 { return "bold" }
        if w >= NSFont.Weight.semibold.rawValue - 0.01 { return "semibold" }
        if w >= NSFont.Weight.medium.rawValue - 0.01 { return "medium" }
        return "regular"
    }

    static func span(
        _ text: String,
        font: NSFont,
        color: NSColor?,
        link: String? = nil,
        emoji: String? = nil,
        italic: Bool = false,
        mono: Bool = false,
        underline: Bool = false,
        strike: Bool = false
    ) -> Value {
        var record: [String: Value] = [
            "text": .string(text),
            "size": .double(Double(font.pointSize)),
            "weight": .string(weight(font)),
        ]
        if let color {
            record["color"] = .string(hex(color))
        }
        if let link, !link.isEmpty {
            record["link"] = .string(link)
        }
        if let emoji, !emoji.isEmpty {
            record["emoji"] = .string(emoji)
        }
        if italic { record["italic"] = .bool(true) }
        if mono { record["mono"] = .bool(true) }
        if underline { record["underline"] = .bool(true) }
        if strike { record["strike"] = .bool(true) }
        return .record(record)
    }

    static func spans(
        _ text: NSAttributedString,
        defaultColor: NSColor,
        linkTransform: ((Any) -> String?)? = nil,
        emojiFiles: inout [Int64: TelegramMediaFile]
    ) -> Value {
        var out: [Value] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, range, _ in
            let font = attrs[.font] as? NSFont ?? .normal(.text)
            let color = attrs[.foregroundColor] as? NSColor ?? defaultColor
            let string = text.attributedSubstring(from: range).string
            guard !string.isEmpty else { return }
            let link = attrs[.link].flatMap { linkTransform?($0) ?? ($0 as? String) }
            let symbolic = font.fontDescriptor.symbolicTraits
            let italic = symbolic.contains(.italic)
            let mono = symbolic.contains(.monoSpace)
            let underline = (attrs[.underlineStyle] as? Int ?? 0) != 0
            let strike = (attrs[.strikethroughStyle] as? Int ?? 0) != 0

            if let item = attrs[TextInputAttributes.embedded] as? InlineStickerItem {
                switch item.source {
                case let .attribute(emojiAttr):
                    if let file = emojiAttr.file {
                        emojiFiles[emojiAttr.fileId] = file
                    }
                    out.append(span(
                        string,
                        font: font,
                        color: color,
                        link: link,
                        emoji: String(emojiAttr.fileId),
                        italic: italic,
                        mono: mono,
                        underline: underline,
                        strike: strike
                    ))
                    return
                default:
                    break
                }
            }
            if let emojiAttr = attrs[TextInputAttributes.customEmoji] as? TextInputTextCustomEmojiAttribute {
                if let file = emojiAttr.file {
                    emojiFiles[emojiAttr.fileId] = file
                }
                out.append(span(
                    string,
                    font: font,
                    color: color,
                    link: link,
                    emoji: String(emojiAttr.fileId),
                    italic: italic,
                    mono: mono,
                    underline: underline,
                    strike: strike
                ))
                return
            }
            out.append(span(
                string,
                font: font,
                color: color,
                link: link,
                italic: italic,
                mono: mono,
                underline: underline,
                strike: strike
            ))
        }
        return .list(out)
    }
}

private func withGiftModalSource<Result>(for window: Window, perform action: () -> Result) -> Result {
    guard let source = Control.currentEventSource, source.window === window else {
        return action()
    }
    return ModalMorphContextSource.withSource({ [weak source] in source }, perform: action)
}

private func giftPurchaseMessage(_ message: Updated_ChatTextInputState?) -> (String?, [MessageTextEntity]?) {
    guard let message, !message.inputText.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return (nil, nil)
    }
    let entities = message.textInputState().messageTextEntities()
    return (message.inputText.string, entities.isEmpty ? nil : entities)
}

private extension StarGiftNftSource {
    var analyticsScreen: AnalyticsScreen {
        switch self {
        case .quickLook, .craftSuccess:
            return .giftsUnique
        case .preview, .upgrade, .giftUpgrade:
            return .giftsUpgrade
        case .crafting:
            return .giftsCraft
        case .aboutCraft:
            return .giftsCraftAbout
        case .previewWear:
            return .giftsWearPreview
        }
    }

    var modeName: String {
        switch self {
        case .quickLook: return "quickLook"
        case .preview: return "preview"
        case .previewWear: return "previewWear"
        case .upgrade: return "upgrade"
        case .giftUpgrade: return "giftUpgrade"
        case .aboutCraft: return "aboutCraft"
        case .crafting: return "crafting"
        case .craftSuccess: return "craftSuccess"
        }
    }
}

public enum StarGiftNftLoomLibrary {
    struct Configuration {
        let libraries: LoomLibraries
        let layers: LoomHostedLayerFactory
        let media: LoomNativeControlFactory
        let images: LoomImageSource
        let metadata: [String: Value]
        let onClose: () -> Void
        let hostTextRegistry: LoomHostText
        let refreshHeader: () -> Void
    }

    static func make(
        context: any AccountContextProtocol,
        gift: StarGift,
        source: StarGiftNftSource,
        transaction: StarsContext.State.Transaction? = nil,
        purpose: Star_TransactionPurpose? = nil,
        giftsContext: ProfileGiftsContext? = nil,
        resaleContext: ResaleGiftsContext? = nil,
        pinnedInfo: GiftPinnedInfo? = nil,
        toPeerId: PeerId? = nil,
        acceptsOnchainGift: Bool = false,
        onPurchase: ((ProfileGiftsContext.State.StarGift) -> Void)? = nil,
        disableCycling: Bool = false,
        giftMenuItems: (() -> [ContextMenuItem])? = nil,
        openCrafting: Bool = false,
        paletteIdentity: @escaping () -> Int
    ) -> Configuration {
        let session = Session(
            context: context,
            gift: gift,
            source: source,
            transaction: transaction,
            purpose: purpose,
            giftsContext: giftsContext,
            resaleContext: resaleContext,
            pinnedInfo: pinnedInfo,
            toPeerId: toPeerId,
            acceptsOnchainGift: acceptsOnchainGift,
            onPurchase: onPurchase,
            disableCycling: disableCycling,
            paletteIdentity: paletteIdentity
        )
        session.profileGiftMenu = giftMenuItems
        session.openCrafting = openCrafting
        let libraries = LoomLibraries([LoomTelegramLibraries.starGiftNft, LoomTelegramLibraries.giftCrafting])
        libraries.implementAction("starGiftNft.openProfileMenu") { _, call in
            session.openProfileMenu(call: call)
        }
        libraries.implementSource("giftCrafting.state") { _, _, update in
            let id = session.addCraftingObserver(update)
            return { session.removeCraftingObserver(id) }
        }
        libraries.implementAction("giftCrafting.dismiss") { _, _ in
            session.craftingEvent("dismiss", [])
        }
        libraries.implementAction("giftCrafting.info") { _, _ in
            session.craftingEvent("info", [])
        }
        libraries.implementAction("giftCrafting.models") { _, _ in
            session.craftingEvent("models", [])
        }
        libraries.implementAction("giftCrafting.chance") { args, _ in
            session.craftingEvent("chance", args)
        }
        libraries.implementAction("giftCrafting.craft") { _, _ in
            session.craftingEvent("craft", [])
        }
        libraries.implementSource("starGiftNft.state") { _, _, update in
            session.startIfNeeded()
            let id = session.addObserver(update)
            update(session.buildStateValue())
            return { session.removeObserver(id) }
        }
        libraries.implementAction("starGiftNft.trackMode") { args, call in
            guard let analytics = args.first?.asString else { return }
            session.trackMode(analytics, call: call)
        }
        libraries.implementAction("starGiftNft.dismiss") { args, call in
            let event = args.first?.text ?? ""
            session.dismiss(event: event, call: call)
        }
        libraries.implementAction("starGiftNft.primary") { args, call in
            let event = args.first?.text ?? ""
            session.primary(event: event, call: call)
        }
        libraries.implementAction("starGiftNft.toggleName") { _, _ in
            session.toggleName()
        }
        libraries.implementAction("starGiftNft.toggleProfileVisibility") { _, _ in
            session.toggleProfileVisibility()
        }
        libraries.implementAction("starGiftNft.action") { args, call in
            guard let id = args.first?.asString else { return }
            let event = args.count > 1 ? args[1].text : ""
            session.performAction(id: id, event: event, call: call)
        }
        libraries.implementAction("starGiftNft.openCraftAbout") { _, call in
            session.openCraftAboutFromCurrent(call: call)
        }
        libraries.implementAction("starGiftNft.startCrafting") { _, _ in
            session.startCrafting()
        }
        libraries.implementAction("starGiftNft.showModels") { args, call in
            session.showModels(sectionName: args.first?.asString ?? "models", call: call)
        }
        libraries.implementAction("starGiftNft.openValue") { _, call in
            session.openValue(call: call)
        }
        libraries.implementAction("starGiftNft.openSender") { _, call in
            session.openSender(call: call)
        }
        libraries.implementAction("starGiftNft.openAuthorMenu") { _, call in
            session.openAuthorMenu(call: call)
        }
        libraries.implementAction("starGiftNft.openTablePeer") { args, call in
            guard let target = args.first?.asString else { return }
            session.openTablePeer(target: target, call: call)
        }
        libraries.implementAction("starGiftNft.deleteOriginalInfo") { _, call in
            session.deleteOriginalInfo(call: call)
        }
        libraries.implementAction("starGiftNft.openOnSale") { _, call in
            session.openOnSale(call: call)
        }

        let layers: LoomHostedLayerFactory = { element in
            session.makeHostedLayer(element.style.image)
        }
        let media: LoomNativeControlFactory = { element, _ in
            session.makeNativeControl(element.style.image)
        }
        return Configuration(
            libraries: libraries,
            layers: layers,
            media: media,
            images: session.images,
            metadata: session.opensWithoutButton ? ["analytics": .string(source.analyticsScreen.rawValue), "buttonHeight": .int(0)] : ["analytics": .string(source.analyticsScreen.rawValue)],
            onClose: { session.teardown() },
            hostTextRegistry: session.hostTextRegistry,
            refreshHeader: { session.refreshOnAppear() }
        )
    }

    private struct State: Equatable {
        var source: StarGiftNftSource
        var gift: StarGift
        var _nextUpgradeGifts: [ProfileGiftsContext.State.StarGift] = []
        var peerMap: [PeerId: EnginePeer] = [:]
        var ignoreUpgradeGifts: Set<StarGiftReference> = []
        var transaction: StarsContext.State.Transaction?
        var nameEnabled: Bool = true
        var converted: Bool = false
        var canUpgradeNext: Bool = false
        var author: EnginePeer?
        var purpose: Star_TransactionPurpose?
        var upgradeForm: BotPaymentForm?
        var attributes: [StarGift.UniqueGift.Attribute]
        var starsState: StarsContext.State?
        var myBalance: StarsAmount?
        var myTonBalance: StarsAmount?
        var savedToProfileOverride: Bool?
        var acceptsOnchainGift = false
        var isBuyingForAnotherPeer = false
        var isConfirmingOnchainSale = false
        var owner: EnginePeer?
        var ownerName: String?
        var isTonOwner: Bool = false
        var accountPeerId: PeerId
        var pinnedInfo: GiftPinnedInfo?
        var droppedInfo = false

        var craftSelectedSlots: [ProfileGiftsContext.State.StarGift?] = [nil, nil, nil, nil]
        var craftVariantsCount: Int = 0
        var craftInitialGiftRef: StarGiftReference? = nil
        var craftAttributePermilles: [[Int32]] = [
            [90],
            [80, 200],
            [70, 190, 460],
            [60, 180, 450, 1000]
        ]
        var craftCachedGift: StarGift.Gift?
        var craftingState: GiftCraftingState = .idle

        var nextUpgradeGifts: [ProfileGiftsContext.State.StarGift] {
            _nextUpgradeGifts.filter { value in
                if let reference = value.reference {
                    return !ignoreUpgradeGifts.contains(reference)
                }
                return false
            }
        }

        var takeNextUpgradeGift: ProfileGiftsContext.State.StarGift? {
            canUpgradeNext ? nextUpgradeGifts.first : nil
        }

        var weared: Bool {
            guard let unique = gift.unique, case let .starGift(id, _, _, _, _, _, _, _, _)? = owner?.emojiStatus?.content else {
                return false
            }
            return id == unique.id
        }

        var profileVisibility: (reference: StarGiftReference, saved: Bool)? {
            guard case .quickLook = source, let purpose, case let .starGift(_, _, _, _, _, savedToProfile, _, _, _, _, _, _, reference, _, _, _, _, _, _, _, _, _, _, _) = purpose, let reference else {
                return nil
            }
            return (reference, savedToProfileOverride ?? savedToProfile)
        }

        var isStandaloneOnchainPreview: Bool {
            guard case .quickLook = source, let gift = gift.unique, gift.giftAddress != nil,
                  gift.hostPeerId == nil, case .address = gift.owner else {
                return false
            }
            return true
        }

        var craftSelectedGifts: [ProfileGiftsContext.State.StarGift] {
            craftSelectedSlots.compactMap { $0 }
        }

        var craftSelectedCount: Int {
            craftSelectedSlots.compactMap { $0 }.count
        }

        var craftSuccessChance: Int {
            let totalPermille = craftSelectedSlots.compactMap { $0?.gift.unique?.craftChancePermille }.reduce(0, +)
            return Int(totalPermille) / 10
        }

        var craftBackdropChances: [GiftCraftChanceIndicator] {
            let selectedCount = craftSelectedCount
            guard selectedCount > 0 && selectedCount <= craftAttributePermilles.count else { return [] }
            let permillesForSelectedCount = craftAttributePermilles[selectedCount - 1]
            var seenBackdrops: Set<Int32> = []
            var result: [GiftCraftChanceIndicator] = []
            for gift in craftSelectedGifts {
                guard let unique = gift.gift.unique, let backdropColor = gift.gift.backdropColor else { continue }
                var backdropId: Int32?
                var backdropName: String?
                for attr in unique.attributes {
                    if case let .backdrop(name, id, _, _, _, _, _) = attr {
                        backdropId = id
                        backdropName = name
                        break
                    }
                }
                guard let backdropId, let backdropName, !seenBackdrops.contains(backdropId) else { continue }
                seenBackdrops.insert(backdropId)
                let matchingCount = craftSelectedGifts.filter { otherGift in
                    guard let otherUnique = otherGift.gift.unique else { return false }
                    for attr in otherUnique.attributes {
                        if case let .backdrop(_, id, _, _, _, _, _) = attr {
                            return id == backdropId
                        }
                    }
                    return false
                }.count
                guard matchingCount > 0 && matchingCount <= permillesForSelectedCount.count else { continue }
                let percent = Int(permillesForSelectedCount[matchingCount - 1]) / 10
                result.append(.init(style: .backdrop(backdropColor), name: backdropName, percent: percent))
            }
            return result
        }

        var craftPatternChances: [GiftCraftChanceIndicator] {
            let selectedCount = craftSelectedCount
            guard selectedCount > 0 && selectedCount <= craftAttributePermilles.count else { return [] }
            let permillesForSelectedCount = craftAttributePermilles[selectedCount - 1]
            var seenPatterns: Set<Int64> = []
            var result: [GiftCraftChanceIndicator] = []
            for gift in craftSelectedGifts {
                guard let unique = gift.gift.unique, let pattern = unique.pattern else { continue }
                var patternName: String?
                for attr in unique.attributes {
                    if case let .pattern(name, _, _) = attr {
                        patternName = name
                        break
                    }
                }
                guard let patternName else { continue }
                let patternId = pattern.fileId.id
                guard !seenPatterns.contains(patternId) else { continue }
                seenPatterns.insert(patternId)
                let matchingCount = craftSelectedGifts.filter { $0.gift.unique?.pattern?.fileId == pattern.fileId }.count
                guard matchingCount > 0 && matchingCount <= permillesForSelectedCount.count else { continue }
                let percent = Int(permillesForSelectedCount[matchingCount - 1]) / 10
                result.append(.init(style: .pattern(fileId: patternId), name: patternName, percent: percent))
            }
            return result
        }

        var canManage: Bool {
            if let purpose {
                switch purpose {
                case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, reference, _, _, _, _, _, _, _, _, _, _, _):
                    return reference != nil
                default:
                    break
                }
            }
            return false
        }

        var dropDetailsStars: Int64? {
            if let purpose {
                switch purpose {
                case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, dropDetailsStars, _, _, _, _, _, _):
                    return dropDetailsStars
                default:
                    break
                }
            }
            return nil
        }

        func canBuyOnchainGift(_ gift: StarGift.UniqueGift, context: any AccountContextProtocol) -> Bool {
            !StarsHooks.shared.restrictGiftResaleToStars && gift.isListedOnchain && (!isBuyingForAnotherPeer || gift.flags.contains(.isFixedSale))
                && AppActions.perform(.starsCanManageOnchainGift, context, gift) != true
        }

        func okText(_ context: (any AccountContextProtocol)) -> String {
            if isConfirmingOnchainSale {
                return L.starGift.nftControllerWaitingForConfirmation
            }
            if acceptsOnchainGift {
                return L.starGift.nftAcceptGift
            }
            switch source {
            case .preview:
                return L.modal.ok
            case let .quickLook(peer, gift):
                if let purpose {
                    switch purpose {
                    case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, reference, _, _, _, _, _, _, _, _, _, _, _):
                        if reference != nil {
                            let peer = peer ?? owner
                            let canManage = peer.map { $0._asPeer().groupAccess.canManageGifts || $0.id == accountPeerId } ?? false
                            if canManage {
                                if takeNextUpgradeGift != nil {
                                    return L.starGift.uniqueUpgradeNext
                                }
                                return L.modal.ok
                            }
                        }
                    default:
                        break
                    }
                }
                if gift.usesOnchainSale {
                    if canBuyOnchainGift(gift, context: context), let price = gift.resell(.ton) {
                        return L.star.nftBuyFor(walletGramsUnitText(formatTonAmountText(price.amount.value, maxDecimalPositions: nil)))
                    }
                    return L.modal.ok
                }
                if let resellStars = gift.resell, StarsHooks.shared.allowsGiftResaleListing(gift) {
                    return L.star.nftBuyFor(resellStars.fullyFormatted)
                }
                return L.modal.ok
            case .previewWear:
                return L.gift.wearStart
            case let .upgrade(_, preview, _):
                if converted {
                    return L.modal.ok
                } else if upgradeForm == nil {
                    return L.gift.upgradeConfirm
                } else if let upgradeStars = gift.generic?.upgradeStars {
                    let nextPrice = preview.nextPrices.filter { $0.date > context.timestamp }.first ?? preview.prices.last
                    return L.gift.upgradePay(L.star.listItemCount(Int(nextPrice?.stars ?? upgradeStars)))
                } else {
                    return L.modal.ok
                }
            case .giftUpgrade:
                if let upgradeStars = gift.generic?.upgradeStars {
                    return L.starGift.valuePayForUpgrade(L.star.listItemCount(Int(upgradeStars)))
                } else {
                    return L.modal.ok
                }
            case .aboutCraft, .crafting:
                return ""
            case .craftSuccess:
                return L.starGift.craftAnotherGift
            }
        }

        var headerTitle: NSAttributedString {
            let baseFontSize: CGFloat = 18
            switch source {
            case .preview:
                return .initialize(string: L.gift.upgradeIncludeTitle, color: .white, font: .medium(baseFontSize))
            case let .previewWear(peer, _):
                return .initialize(string: peer._asPeer().displayTitle, color: .white, font: .medium(baseFontSize))
            case .giftUpgrade:
                return .initialize(string: L.starGift.uniqueMake, color: .white, font: .medium(baseFontSize))
            case .aboutCraft:
                return .initialize(string: L.starGift.craftHeaderTitle, color: .white, font: .medium(baseFontSize))
            case .crafting:
                return .initialize(string: "", color: .white, font: .medium(baseFontSize))
            default:
                if let unique = gift.unique {
                    let attr = NSMutableAttributedString()
                    let numberFontSize: CGFloat = unique.number < 1000 ? baseFontSize + 2 : baseFontSize
                    attr.append(.initialize(string: unique.title, color: .white, font: .medium(baseFontSize)))
                    attr.append(.initialize(string: " #\(unique.number)", color: NSColor.white.withAlphaComponent(0.8), font: .medium(numberFontSize)))
                    return attr
                } else {
                    return .initialize(string: L.gift.upgradeTitle, color: .white, font: .medium(baseFontSize))
                }
            }
        }

        var headerInfo: String {
            switch source {
            case .preview(let peer, _):
                return L.gift.upgradeIncludeDescription(peer._asPeer().displayTitle)
            case .previewWear:
                return L.peer.statusOnline
            case let .giftUpgrade(peer, _, _):
                return L.starGift.valueLetUserMakeUnique(peer._asPeer().compactDisplayTitle)
            case .aboutCraft:
                return L.starGift.craftHeaderInfo
            case .crafting:
                return ""
            default:
                if let unique = gift.unique {
                    var isCrafted = false
                    var modelName: String?
                    for attribute in unique.attributes {
                        if case let .model(name, _, rarity, _) = attribute {
                            modelName = name
                            if !rarity.isPermille {
                                isCrafted = true
                            }
                        }
                    }
                    var infoText = modelName ?? ""
                    if let author {
                        infoText = "@\(author.addressName ?? "")"
                    } else if isCrafted {
                        infoText += L.starGift.craftCrafted
                    }
                    return infoText
                } else {
                    return L.gift.upgradeDescription
                }
            }
        }

        var headerGiftMessage: (text: String, entities: [MessageTextEntity]?, sender: EnginePeer?)? {
            guard case .quickLook = source, gift.unique != nil, case let .starGift(_, _, text?, entities, nameHidden, _, _, _, _, _, _, _, _, sender, _, _, _, _, _, _, _, _, _, _)? = purpose, !text.isEmpty else {
                return nil
            }
            if nameHidden {
                return (text, entities, nil)
            } else if let sender {
                return (text, entities, sender)
            }
            return nil
        }

        var isPreview: Bool {
            switch source {
            case .preview, .quickLook, .craftSuccess, .previewWear:
                return true
            default:
                return false
            }
        }
    }

    private final class Session {
        let hostTextRegistry = LoomHostText(limit: 3, keepsTextForRegistration: true)
        lazy var messageText = GiftMessageLoomText(registry: hostTextRegistry)
        private let paletteIdentity: () -> Int
        private var shapedHeaderTitle: (text: NSAttributedString, palette: Int, width: CGFloat, hosted: Bool, size: CGSize, spans: Value)?
        private var shapedOnSaleCaption: (title: String, font: NSFont, currency: String, icon: String, width: CGFloat, height: CGFloat, value: Value)?
        let context: any AccountContextProtocol
        let toPeerId: PeerId
        let giftsContext: ProfileGiftsContext
        let nextUpgradeContext: ProfileGiftsContext
        weak var resaleContext: ResaleGiftsContext?
        let onPurchase: ((ProfileGiftsContext.State.StarGift) -> Void)?
        let disableCycling: Bool
        let opensManagedListing: Bool
        let initialGiftSlug: String?
        let avatars: LoomPeerAvatars
        lazy var backdrops = UniqueGiftLoomImages(context: context, fallback: avatars)
        lazy var images = GiftLoomImages(owner: self, fallback: backdrops, handles: { $0.handlesImage($1) }, load: { $0.loadImage($1, size: $2, update: $3) },
                                        inlineMedia: { $0.craftingAreaValue?.inlineMedia($1, size: $2) ?? $0.messageText.makeInlineMedia($1, size: $2, context: $0.context) })

        private var craftingAreaResolved = false
        private var craftingAreaValue: (any GiftCraftingAreaProviding)?
        private var craftingObservers: [UUID: (Value) -> Void] = [:]
        private var craftingStateValue: Value?

        private var craftingArea: (any GiftCraftingAreaProviding)? {
            if !craftingAreaResolved {
                craftingAreaResolved = true
                let area = StarsHooks.installed?.makeCraftingArea?(context, backdrops)
                area?.onState = { [weak self] value in
                    guard let self else { return }
                    self.craftingStateValue = value
                    for observer in self.craftingObservers.values {
                        observer(value)
                    }
                }
                craftingAreaValue = area
            }
            return craftingAreaValue
        }

        func addCraftingObserver(_ observer: @escaping (Value) -> Void) -> UUID {
            let id = UUID()
            craftingObservers[id] = observer
            if let craftingStateValue {
                observer(craftingStateValue)
            }
            return id
        }

        func removeCraftingObserver(_ id: UUID) {
            craftingObservers[id] = nil
        }

        func craftingEvent(_ event: String, _ arguments: [Value]) {
            craftingAreaValue?.handle(event, arguments)
        }

        private var craftGiftsContext: CraftGiftsContext?
        private let craftContextDisposables = DisposableSet()
        private let actionsDisposable = DisposableSet()
        private let wearAction = GiftWearAction()
        private let ownerDisposable = MetaDisposable()
        private let peersDisposable = MetaDisposable()
        private let onchainRefresh = MetaDisposable()

        private var state: State

        var opensWithoutButton: Bool {
            state.okText(context).isEmpty
        }
        var profileGiftMenu: (() -> [ContextMenuItem])?
        var openCrafting = false
        private var started = false
        private var observers: [UUID: (Value) -> Void] = [:]
        private var cycleTimer: SwiftSignalKit.Timer?
        private var patternIndex = 0
        private var backdropIndex = 0
        private var modelIndex = 0
        private var backdropRev = 0
        private var modelRev = 0
        private var prefetchedModelIds: Set<Int64> = []
        private var lastOwnerSubKey: String?
        private var lastOriginalSubKey: String?
        private var emojiFiles: [Int64: TelegramMediaFile] = [:]
        private var statusPeers: [PeerId: EnginePeer] = [:]

        private weak var screenRef: LoomScreenController?
        private weak var onchainGiftComposer: ModalViewController?
        private var loadingOnchainGiftRecipient = false
        private var onchainGiftDraft: (slug: String, text: Updated_ChatTextInputState, isPublic: Bool)?
        private var lastAnalyticsScreen: AnalyticsScreen?

        init(
            context: any AccountContextProtocol,
            gift: StarGift,
            source: StarGiftNftSource,
            transaction: StarsContext.State.Transaction?,
            purpose: Star_TransactionPurpose?,
            giftsContext: ProfileGiftsContext?,
            resaleContext: ResaleGiftsContext?,
            pinnedInfo: GiftPinnedInfo?,
            toPeerId: PeerId?,
            acceptsOnchainGift: Bool,
            onPurchase: ((ProfileGiftsContext.State.StarGift) -> Void)?,
            disableCycling: Bool,
            paletteIdentity: @escaping () -> Int
        ) {
            self.paletteIdentity = paletteIdentity
            self.context = context
            let resolvedToPeerId = toPeerId ?? context.peerId
            self.toPeerId = resolvedToPeerId
            self.giftsContext = giftsContext ?? ProfileGiftsContext(account: context.account, peerId: resolvedToPeerId)
            self.nextUpgradeContext = ProfileGiftsContext(account: context.account, peerId: context.peerId, filter: [.displayed, .hidden, .limitedUpgradable])
            self.resaleContext = resaleContext
            self.onPurchase = onPurchase
            self.disableCycling = disableCycling
            self.initialGiftSlug = gift.unique?.slug
            self.opensManagedListing = purpose == nil && gift.unique.map {
                $0.isListedOnchain && AppActions.perform(.starsCanManageOnchainGift, context, $0) == true
            } == true

            var initial = State(
                source: source,
                gift: gift,
                ignoreUpgradeGifts: [],
                transaction: transaction,
                converted: source.isQuickLook,
                purpose: purpose,
                attributes: source.attributes,
                accountPeerId: context.peerId,
                pinnedInfo: pinnedInfo
            )
            initial.acceptsOnchainGift = acceptsOnchainGift
            initial.isBuyingForAnotherPeer = resolvedToPeerId != context.peerId
            self.state = initial

            self.actionsDisposable.add(ownerDisposable)
            self.actionsDisposable.add(peersDisposable)
            self.actionsDisposable.add(onchainRefresh)

            let fallback = (context as? LoomUIContextProviding)?.loomImages
            self.avatars = LoomPeerAvatars(account: context.account, fallback: fallback)

            updateAvatarCache()
            prefetchModels()
        }

        deinit {
            teardown()
        }

        func teardown() {
            wearAction.setActive(false)
            cycleTimer?.invalidate()
            cycleTimer = nil
            craftingAreaValue?.apply(nil)
            actionsDisposable.dispose()
            craftContextDisposables.dispose()
            observers.removeAll()
        }

        func addObserver(_ observer: @escaping (Value) -> Void) -> UUID {
            let id = UUID()
            observers[id] = observer
            return id
        }

        func removeObserver(_ id: UUID) {
            observers[id] = nil
        }

        private func publish() {
            updateAvatarCache()
            prefetchModels()
            syncCycleTimer()
            syncOwnerAndOriginalSubscriptions()
            refreshHeader()
        }

        func refreshOnAppear() {
            refreshHeader()
            if openCrafting, let gift = state.gift.unique {
                openCrafting = false
                openCraftAbout(gift: gift, window: context.window)
            }
        }

        func refreshHeader() {
            guard !observers.isEmpty else { return }
            let value = buildStateValue()
            for observer in observers.values {
                observer(value)
            }
        }

        private func updateState(_ transform: (inout State) -> Void) {
            let previous = state
            let previousConverted = state.converted
            let previousAttributesCount = state.attributes.count
            let previousCraftChanged = (
                state.craftSelectedSlots,
                state.craftSuccessChance,
                state.craftVariantsCount,
                state.craftBackdropChances,
                state.craftPatternChances,
                state.craftingState
            )
            transform(&state)
            if state == previous {
                return
            }
            if state.converted != previousConverted || state.attributes.count != previousAttributesCount {
                patternIndex = 0
                backdropIndex = 0
                modelIndex = 0
                backdropRev += 1
                modelRev += 1
            } else if state.gift.unique?.backdrop != previous.gift.unique?.backdrop {
                backdropRev += 1
                modelRev += 1
            }
            let nextCraftChanged = (
                state.craftSelectedSlots,
                state.craftSuccessChance,
                state.craftVariantsCount,
                state.craftBackdropChances,
                state.craftPatternChances,
                state.craftingState
            )
            let wasCrafting = previous.source.modeName == "crafting"
            if state.source.modeName == "crafting" {
                if previousCraftChanged.0 != nextCraftChanged.0 ||
                    previousCraftChanged.1 != nextCraftChanged.1 ||
                    previousCraftChanged.2 != nextCraftChanged.2 ||
                    previousCraftChanged.3 != nextCraftChanged.3 ||
                    previousCraftChanged.4 != nextCraftChanged.4 ||
                    previousCraftChanged.5 != nextCraftChanged.5 ||
                    !wasCrafting {
                    craftingArea?.apply(makeCraftingData())
                }
            } else if wasCrafting {
                craftingAreaValue?.apply(nil)
            }
            publish()
        }

        func startIfNeeded() {
            guard !started else { return }
            started = true
            wearAction.setActive(true)
            if state.source.modeName == "crafting" {
                craftingArea?.apply(makeCraftingData())
            }

            let authorPeer: Signal<EnginePeer?, NoError>
            if let authorId = state.gift.releasedBy {
                authorPeer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: authorId))
            } else {
                authorPeer = .single(nil)
            }

            actionsDisposable.add((combineLatest(context.starsContext.state, context.tonContext.state, authorPeer) |> deliverOnMainQueue).startStrict(next: { [weak self] starsState, tonState, author in
                self?.updateState { current in
                    current.starsState = starsState
                    current.myBalance = starsState?.balance
                    current.myTonBalance = tonState?.balance
                    current.author = author
                }
            }))

            if case let .upgrade(_, _, messageId) = state.source, (state.purpose?.upgradeStars ?? 0) == 0 {
                actionsDisposable.add((context.engine.payments.fetchBotPaymentForm(source: .starGiftUpgrade(keepOriginalInfo: false, reference: messageId), themeParams: nil) |> deliverOnMainQueue).start(next: { [weak self] form in
                    self?.updateState { current in
                        current.upgradeForm = form
                    }
                }, error: { _ in }))
            }

            let initialSlug = initialGiftSlug
            let opensManagedListing = self.opensManagedListing
            actionsDisposable.add((combineLatest(giftsContext.state, nextUpgradeContext.state) |> deliverOnMainQueue).startStrict(next: { [weak self] giftsState, nextState in
                guard let self else { return }
                let unique = giftsState.gifts.first(where: { $0.gift.unique?.slug == initialSlug })?.gift.unique
                self.updateState { current in
                    current._nextUpgradeGifts = nextState.filteredGifts
                    if let unique, !opensManagedListing, initialSlug != nil, current.gift.unique?.isMySale != true {
                        if case let .quickLook(peer, _) = current.source {
                            current.gift = .unique(unique)
                            current.source = .quickLook(peer, unique)
                            current.attributes = unique.attributes
                        }
                    }
                }
            }))

            var initialAppearance = true
            actionsDisposable.add((appearanceSignal |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                if initialAppearance {
                    initialAppearance = false
                    return
                }
                self?.publish()
            }))

            syncOwnerAndOriginalSubscriptions()
            syncCycleTimer()
        }

        private func syncOwnerAndOriginalSubscriptions() {
            guard let unique = state.gift.unique else {
                lastOwnerSubKey = nil
                lastOriginalSubKey = nil
                ownerDisposable.set(nil)
                peersDisposable.set(nil)
                return
            }

            let ownerKey = "\(unique.slug)|\(String(describing: unique.owner))|\(String(describing: unique.hostPeerId))|\(unique.isListedOnchain)|\(unique.giftAddress ?? "")"
            if ownerKey != lastOwnerSubKey {
                lastOwnerSubKey = ownerKey
                let ownerPeerId: Signal<EnginePeer?, NoError>
                switch unique.owner {
                case let .peerId(peerId):
                    ownerPeerId = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                default:
                    if let hostPeerId = unique.hostPeerId,
                       !unique.isListedOnchain || (hostPeerId == context.peerId && unique.giftAddress != nil && AppActions.perform(.starsCanManageOnchainGift, context, unique) == true) {
                        ownerPeerId = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: hostPeerId)) |> map { [context] peer in
                            if let peer, peer.id == context.peerId || peer._asPeer().groupAccess.canManageGifts {
                                return peer
                            }
                            return nil
                        }
                    } else {
                        ownerPeerId = .single(nil)
                    }
                }

                switch unique.owner {
                case .peerId:
                    ownerDisposable.set((ownerPeerId |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                        self?.updateState { current in
                            current.owner = peer
                            current.ownerName = nil
                            current.isTonOwner = false
                        }
                    }))
                case let .name(name):
                    ownerDisposable.set((ownerPeerId |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                        self?.updateState { current in
                            current.owner = peer
                            current.ownerName = name
                            current.isTonOwner = false
                        }
                    }))
                case let .address(address):
                    ownerDisposable.set((ownerPeerId |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                        self?.updateState { current in
                            current.owner = peer
                            current.ownerName = address
                            current.isTonOwner = true
                        }
                    }))
                case .none:
                    ownerDisposable.set(nil)
                }
            }

            var senderId: PeerId?
            var recipientId: PeerId?
            for attr in unique.attributes {
                if case let .originalInfo(s, r, _, _, _) = attr {
                    senderId = s
                    recipientId = r
                    break
                }
            }
            let originalKey = "\(senderId?.toInt64() ?? 0)|\(recipientId?.toInt64() ?? 0)"
            if originalKey != lastOriginalSubKey {
                lastOriginalSubKey = originalKey
                if let recipientId {
                    var signals: [Signal<EnginePeer?, NoError>] = [
                        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: recipientId))
                    ]
                    if let senderId {
                        signals.append(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: senderId)))
                    }
                    peersDisposable.set((combineLatest(signals) |> deliverOnMainQueue).start(next: { [weak self] peers in
                        self?.updateState { current in
                            for peer in peers {
                                if let peer {
                                    current.peerMap[peer.id] = peer
                                }
                            }
                        }
                    }))
                } else {
                    peersDisposable.set(nil)
                }
            }
        }

        private func syncCycleTimer() {
            let shouldCycle = !disableCycling && !state.converted && state.source.modeName != "aboutCraft" && state.source.modeName != "crafting" && state.source.modeName != "previewWear"
            if shouldCycle {
                if cycleTimer == nil {
                    let timer = SwiftSignalKit.Timer(timeout: 2.5, repeat: true, completion: { [weak self] in
                        self?.advanceCycle()
                    }, queue: .mainQueue())
                    timer.start()
                    cycleTimer = timer
                }
            } else {
                cycleTimer?.invalidate()
                cycleTimer = nil
            }
        }

        private func advanceCycle() {
            guard !state.converted else { return }
            let patterns = currentPatterns()
            let backdrops = currentBackdrops()
            let models = currentModels()
            patternIndex = patterns.indices.randomElement() ?? 0
            backdropIndex = backdrops.indices.randomElement() ?? 0
            modelIndex = models.indices.randomElement() ?? 0
            backdropRev += 1
            modelRev += 1
            publish()
        }

        private func currentPatterns() -> [TelegramMediaFile] {
            state.attributes.compactMap { attr in
                if case let .pattern(_, file, _) = attr { return file }
                return nil
            }
        }

        private func currentBackdrops() -> [StarGift.UniqueGift.Attribute] {
            state.attributes.compactMap { attr in
                if case .backdrop = attr { return attr }
                return nil
            }
        }

        private func currentModels() -> [StarGift.UniqueGift.Attribute] {
            state.attributes.compactMap { attr in
                if case .model = attr { return attr }
                return nil
            }
        }

        private func prefetchModels() {
            for attr in currentModels() {
                if case let .model(_, file, _, _) = attr, !prefetchedModelIds.contains(file.fileId.id) {
                    prefetchedModelIds.insert(file.fileId.id)
                    _ = freeMediaFileInteractiveFetched(context: context, fileReference: .standalone(media: file)).start()
                }
            }
        }

        func currentModelFile() -> TelegramMediaFile? {
            let models = currentModels()
            guard models.indices.contains(modelIndex), case let .model(_, file, _, _) = models[modelIndex] else { return nil }
            return file
        }

        func currentBackgroundContent() -> UniqueGiftBackgroundContent? {
            let backdrops = currentBackdrops()
            guard backdrops.indices.contains(backdropIndex),
                  case let .backdrop(_, _, inner, outer, patternColor, _, _) = backdrops[backdropIndex] else { return nil }
            let patterns = currentPatterns()
            let pattern: UniqueGiftBackgroundContent.Pattern? = patterns.indices.contains(patternIndex) ? .file(patterns[patternIndex]) : nil
            return UniqueGiftBackgroundContent(colors: UniqueGiftColors(center: inner, edge: outer, pattern: patternColor), pattern: pattern)
        }

        private func currentPatternColor() -> NSColor? {
            let backdrops = currentBackdrops()
            guard backdrops.indices.contains(backdropIndex),
                  case let .backdrop(_, _, _, _, patternColor, _, _) = backdrops[backdropIndex] else { return nil }
            return theme.contentFilter.apply(NSColor(UInt32(bitPattern: patternColor)))
        }

        private func updateAvatarCache() {
            var peers: [Peer] = []
            if let owner = state.owner {
                peers.append(owner._asPeer())
                statusPeers[owner.id] = owner
            }
            if let sender = state.headerGiftMessage?.sender {
                peers.append(sender._asPeer())
            }
            if case let .previewWear(peer, _) = state.source {
                peers.append(peer._asPeer())
            }
            if !peers.isEmpty {
                avatars.update(peers)
            }
        }

        private func resolveScreen(_ call: LoomCall?) -> LoomScreenController? {
            if let view = call?.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screenRef = screen
                return screen
            }
            return screenRef
        }

        private func resolveWindow(_ call: LoomCall?) -> Window {
            if let screen = resolveScreen(call), let win = screen.window {
                return win
            }
            return context.window
        }

        private func closeModal(noMorph: Bool = false) {
            if noMorph, let modal = screenRef?.hostModal?.modal {
                modal.close(animationType: .noMorph)
            } else {
                _ = screenRef?.handle("closeNow")
            }
        }

        func trackMode(_ rawValue: String, call: LoomCall) {
            guard let screen = resolveScreen(call),
                  let analytics = AnalyticsScreen(rawValue: rawValue),
                  lastAnalyticsScreen != analytics else { return }
            lastAnalyticsScreen = analytics
            if screen.analyticsScreen != analytics {
                screen.analyticsScreen = analytics
                if screen.isLoaded(), screen.view.window != nil {
                    Analytics.shared.screens.show(ObjectIdentifier(screen), screen: analytics)
                }
            }
        }

        func dismiss(event: String, call: LoomCall) {
            _ = resolveScreen(call)
            if case .failed = state.craftingState {
                call.send(event, [])
                return
            }
            switch state.source {
            case let .previewWear(owner, gift):
                wearAction.reset()
                updateState { current in
                    current.source = .quickLook(owner, gift)
                    current.converted = true
                }
            case let .aboutCraft(gift, _), let .crafting(gift):
                updateState { current in
                    current.source = .quickLook(current.owner, gift)
                    current.converted = true
                }
            default:
                call.send(event, [])
            }
        }

        func toggleName() {
            updateState { current in
                current.nameEnabled = !current.nameEnabled
            }
        }

        func toggleProfileVisibility() {
            guard let visibility = state.acceptsOnchainGift ? nil : state.profileVisibility else { return }
            let added = !visibility.saved
            giftsContext.updateStarGiftAddedToProfile(reference: visibility.reference, added: added)
            updateState { current in
                current.savedToProfileOverride = added
            }
        }

        func startCrafting() {
            updateState { current in
                if let gift = current.source.craftGift {
                    current.source = .crafting(gift)
                }
            }
        }

        private func canUseAsFirstCraftSource(_ gift: StarGift.UniqueGift) -> Bool {
            gift.giftAddress == nil || context.appConfiguration.getBoolValue("stargifts_craft_minted_first_source", orElse: false)
        }

        private func validateCraftGift(_ gift: ProfileGiftsContext.State.StarGift, at slotIndex: Int, window: Window) -> Bool {
            guard let uniqueGift = gift.gift.unique, gift.reference != nil else { return false }
            if slotIndex == 0, !canUseAsFirstCraftSource(uniqueGift) {
                alert(for: window, header: L.starGift.nftCantChooseFirst, info: L.starGift.nftCantChooseFirstInfo)
                return false
            }
            return true
        }

        private func selectCraftGift(_ gift: ProfileGiftsContext.State.StarGift, at slotIndex: Int, restarting: Bool = false) {
            updateState { current in
                if restarting {
                    if case let .craftSuccess(g) = current.source {
                        current.source = .crafting(g)
                    }
                    current.craftingState = .idle
                    current.craftSelectedSlots = [nil, nil, nil, nil]
                }
                current.craftSelectedSlots[slotIndex] = gift
                if slotIndex == 0 {
                    current.craftInitialGiftRef = gift.reference
                }
            }
        }

        func openCraftAboutFromCurrent(call: LoomCall) {
            guard let gift = state.gift.unique else { return }
            openCraftAbout(gift: gift, window: resolveWindow(call))
        }

        private func openCraftAbout(gift: StarGift.UniqueGift, window: Window) {
            if !canUseAsFirstCraftSource(gift) {
                alert(for: window, header: L.starGift.nftCantChooseFirst, info: L.starGift.nftCantChooseFirstInfo)
                return
            }

            let initialGift = craftGiftsContext?.currentState?.gifts.first(where: { $0.gift.id == gift.id })
            updateState { current in
                current.craftSelectedSlots[0] = initialGift ?? .placeholder(gift: gift)
                current.craftInitialGiftRef = initialGift?.reference
            }

            if craftGiftsContext == nil {
                let newContext = CraftGiftsContext(account: context.account, giftId: gift.giftId)
                craftGiftsContext = newContext

                var isFirst = true
                craftContextDisposables.add((newContext.state |> deliverOnMainQueue).startStrict(next: { [weak self] giftsState in
                    if isFirst, let found = giftsState.gifts.first(where: { $0.gift.id == gift.id }) {
                        isFirst = false
                        self?.updateState { current in
                            current.craftSelectedSlots[0] = found
                            current.craftInitialGiftRef = found.reference
                        }
                    }
                }))

                craftContextDisposables.add((context.engine.payments.getStarGiftUpgradeAttributes(giftId: gift.giftId) |> deliverOnMainQueue).startStrict(next: { [weak self] attributes in
                    if let attributes {
                        self?.updateState { current in
                            current.craftVariantsCount = attributes.count
                        }
                    }
                }))

                craftContextDisposables.add((context.engine.payments.cachedStarGifts() |> deliverOnMainQueue).startStrict(next: { [weak self] cachedGifts in
                    if let cachedGifts {
                        let found = cachedGifts.first(where: { $0.id == gift.giftId })
                        self?.updateState { current in
                            current.craftCachedGift = found?.generic
                        }
                    }
                }))
            }

            let shownCount = FastSettings.craftAboutShownCountAndIncrement()
            if shownCount < 3 {
                updateState { current in
                    current.source = .aboutCraft(gift, fromManualShow: false)
                }
            } else {
                updateState { current in
                    current.source = .crafting(gift)
                }
            }
        }

        private func setOnchainSaleConfirming(_ confirming: Bool) {
            updateState { current in
                current.isConfirmingOnchainSale = confirming
            }
        }

        private func refreshOnchainGift(
            _ slug: String,
            window: Window,
            matches: ((StarGift.UniqueGift) -> Signal<Bool, NoError>)? = nil,
            indexed: ((StarGift.UniqueGift) -> Void)? = nil,
            refreshed: ((StarGift.UniqueGift) -> Void)? = nil
        ) {
            let request = context.engine.payments.getUniqueStarGift(slug: slug)
            |> map(Optional.init)
            |> `catch` { _ in Signal<StarGift.UniqueGift?, NoError>.single(nil) }
            let result: Signal<StarGift.UniqueGift?, NoError>
            if let matches {
                result = ((request |> then(Signal<StarGift.UniqueGift?, NoError>.complete() |> delay(2.0, queue: .mainQueue()))) |> restart)
                |> mapToSignal { updated -> Signal<StarGift.UniqueGift?, NoError> in
                    guard let updated else { return .complete() }
                    return matches(updated)
                    |> filter { $0 }
                    |> map { _ in updated }
                }
                |> take(1)
                |> timeout(60.0, queue: .mainQueue(), alternate: .single(nil))
            } else {
                result = request
            }
            let receive: (StarGift.UniqueGift?) -> Void = { [weak self, weak window] updated in
                if let indexed {
                    if let updated {
                        indexed(updated)
                    }
                    guard let self, self.wearAction.isActive else { return }
                }
                guard let self else { return }
                self.resaleContext?.reload()
                guard self.state.gift.unique?.slug == slug else { return }
                if matches != nil {
                    self.setOnchainSaleConfirming(false)
                }
                guard let updated else {
                    if matches != nil, self.screenRef?.window != nil, let window {
                        showModalText(for: window, text: L.starGift.nftControllerTransactionPending)
                    }
                    return
                }
                self.updateState { current in
                    current.gift = .unique(updated)
                    current.attributes = updated.attributes
                    switch current.source {
                    case let .quickLook(peer, _): current.source = .quickLook(peer, updated)
                    case let .previewWear(peer, _): current.source = .previewWear(peer, updated)
                    default: break
                    }
                }
                refreshed?(updated)
            }
            let delivery = result |> deliverOnMainQueue
            if indexed != nil {
                onchainRefresh.set(nil)
                _ = delivery.startStandalone(next: receive)
            } else {
                onchainRefresh.set(delivery.start(next: receive))
            }
        }

        private func performOnchainGiftAction(_ gift: StarGift.UniqueGift, action: StarGiftOnchainSaleAction, relist: Bool = false, window: Window) {
            AppActions.perform(.starsPerformOnchainGiftAction, context, (window, gift, action, { releaseHold in
                self.setOnchainSaleConfirming(true)
                let matches: (StarGift.UniqueGift) -> Signal<Bool, NoError>
                switch action {
                case let .buy(_, recipientId, _, _, _), let .buyStarsListing(_, recipientId, _, _, _):
                    let buyerId = recipientId?.toInt64() ?? self.context.peerId.toInt64()
                    let context = self.context
                    matches = { updated in
                        guard !updated.isListedOnchain else { return .single(false) }
                        if let ownerId = updated.owner?.peerId {
                            return .single(ownerId.toInt64() == buyerId)
                        }
                        if buyerId == context.peerId.toInt64() {
                            return .single(AppActions.perform(.starsCanManageOnchainGift, context, updated) == true)
                        }
                        guard case let .address(address) = updated.owner else { return .single(false) }
                        return context.engine.wallet.getUserAddresses(addresses: [address])
                        |> map { addresses in addresses.contains(where: { $0.userId?.toInt64() == buyerId }) }
                        |> `catch` { _ in .single(false) }
                    }
                case .cancel:
                    let context = self.context
                    matches = { updated in
                        .single(updated.id == gift.id && updated.slug == gift.slug && !updated.isListedOnchain
                            && (updated.owner?.peerId == context.peerId
                                || (!updated.isMySale && AppActions.perform(.starsCanManageOnchainGift, context, updated) == true)))
                    }
                case let .list(amount), let .changePrice(amount):
                    let context = self.context
                    matches = { updated in
                        .single(updated.isListedOnchain && updated.resell(.ton)?.amount.value == amount
                            && AppActions.perform(.starsCanManageOnchainGift, context, updated) == true)
                    }
                }
                let indexed: ((StarGift.UniqueGift) -> Void)?
                switch action {
                case .cancel:
                    let reference = self.state.purpose?.reference ?? .slug(slug: gift.slug)
                    let giftsContext = self.giftsContext
                    indexed = { updated in
                        giftsContext.updateUniqueGiftLocally(reference: reference, gift: updated, confirmed: true)
                        releaseHold()
                    }
                case .changePrice:
                    indexed = { _ in releaseHold() }
                default:
                    indexed = nil
                }
                self.refreshOnchainGift(gift.slug, window: window, matches: matches, indexed: indexed) { [weak self, weak window] updated in
                    if indexed == nil {
                        releaseHold()
                    }
                    guard let self, let window else { return }
                    switch action {
                    case let .buy(_, recipientId, _, _, _), let .buyStarsListing(_, recipientId, _, _, _):
                        self.closeModal()
                        let isGift = recipientId != nil && recipientId != self.context.peerId
                        let text = isGift ? L.starGift.nftControllerGiftDeliveredToRecipient : L.starGift.nftControllerGiftPurchased
                        showModalText(for: window, text: text)
                    case .list:
                        showModalText(for: window, text: L.starGift.nftControllerGiftListed)
                    case .changePrice:
                        showModalText(for: window, text: L.starGift.nftControllerListingPriceUpdated)
                    case .cancel:
                        if relist, self.screenRef?.window != nil {
                            showFragmentGiftPrice(context: self.context, window: window, initialAmount: gift.resell(.ton)?.amount.value) { [weak self, weak window] amount in
                                guard let self, let window else { return }
                                self.performOnchainGiftAction(updated, action: .list(amount: amount), window: window)
                            }
                        } else {
                            showModalText(for: window, text: L.starGift.nftControllerListingRemoved)
                        }
                    }
                }
            }, { [weak self, weak window] error in
                guard let self, let window else { return }
                switch error {
                case .priceChanged, .notForSale, .saleActive, .saleInactive, .notOwner, .itemNotFound:
                    self.refreshOnchainGift(gift.slug, window: window)
                default:
                    break
                }
            }))
        }

        private func buyResellGift(_ gift: StarGift.UniqueGift, peer: EnginePeer, starsForm: BotPaymentForm, tonForm: BotPaymentForm, window: Window) {
            var buyForSelected: CurrencyAmount.Currency = gift.resellForTonOnly ? .ton : .stars
            var modifyData: ((ModalAlertData) -> Void)? = nil
            let context = self.context
            let toPeerId = self.toPeerId
            let onPurchase = self.onPurchase

            var getData: () -> ModalAlertData = { .init(info: "") }
            getData = {
                let form = buyForSelected == .stars ? starsForm : tonForm
                let fullAmount = form.invoice.prices.first?.amount ?? 0
                let resellAmount = CurrencyAmount(amount: StarsAmount(value: fullAmount, nanos: 0), currency: buyForSelected)
                let resellStars = resellAmount.fullyFormatted
                let infoText = peer.id == context.peerId
                    ? L.star.nftGiftBuyConfirmSelf(gift.title, resellStars)
                    : L.star.nftGiftBuyConfirm(gift.title, resellStars, peer._asPeer().displayTitle)

                return ModalAlertData(
                    title: L.star.nftGiftConfirmTitle,
                    info: infoText,
                    description: nil,
                    ok: L.star.nftGiftConfirmOk(resellStars),
                    options: [],
                    mode: .confirm(text: L.modal.cancel, isThird: false),
                    header: TransferUniqueGiftHeader.header(gift: gift, toPeer: peer, context: context, transferType: .buy(onlyTon: gift.resellForTonOnly), buyForSelected: buyForSelected, onBuyChanged: { updated in
                        buyForSelected = updated
                        modifyData?(getData())
                    }),
                    footer: StarGiftAttributesFooter.footer(gift: gift)
                )
            }

            let topUpDisposable = MetaDisposable()
            actionsDisposable.add(topUpDisposable)

            var payStep: ((Updated_ChatTextInputState?, Bool) -> Void)? = nil
            payStep = { [weak self, weak window, weak giftsContext = self.giftsContext, weak resaleContext = self.resaleContext] message, isMessagePublic in
                guard let window else { return }
                let (text, entities) = giftPurchaseMessage(message)
                let hideName = !isMessagePublic
                let form = buyForSelected == .stars ? starsForm : tonForm
                let fullAmount = form.invoice.prices.first?.amount ?? 0

                let presentStarsTopUp: (Int64) -> Void = { required in
                    if let controller = Star_ListScreen(context: context, source: .buy(suffix: nil, amount: required)) {
                        showModal(with: controller, for: window)
                    }
                    topUpDisposable.set((context.starsContext.state
                    |> filter { ($0?.balance.value ?? 0) >= required }
                    |> take(1)
                    |> deliverOnMainQueue).startStrict(next: { [weak window] _ in
                        guard let window else { return }
                        showModalAlert(for: window, data: getData(), completion: { _ in
                            payStep?(message, isMessagePublic)
                        }, takeNewData: { f in
                            modifyData = f
                        })
                    }))
                }

                let balanceSignal: Signal<StarsAmount, NoError>
                if buyForSelected == .stars {
                    balanceSignal = context.starsContext.state |> take(1) |> map { $0?.balance ?? .init(value: 0, nanos: 0) }
                } else {
                    balanceSignal = context.tonContext.state |> take(1) |> map { $0?.balance ?? .init(value: 0, nanos: 0) }
                }

                _ = (balanceSignal |> deliverOnMainQueue).startStandalone(next: { [weak self, weak window] myBalance in
                    guard let window else { return }
                    if fullAmount > myBalance.value {
                        if buyForSelected == .ton {
                            LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(Int(fullAmount - myBalance.value))], presentation: .modal)
                        } else {
                            presentStarsTopUp(fullAmount)
                        }
                        return
                    }
                    let source: BotPaymentInvoiceSource = .starGiftResale(slug: gift.slug, toPeerId: toPeerId, ton: buyForSelected == .ton, hideName: hideName, text: text, entities: entities)

                    let performPayment: (Int64, Int64) -> Void = { [weak self, weak window] formId, paidAmount in
                        guard let window else { return }
                        let resellAmount = CurrencyAmount(amount: StarsAmount(value: paidAmount, nanos: 0), currency: buyForSelected).fullyFormatted
                        _ = showModalProgress(signal: context.engine.payments.sendStarsPaymentForm(formId: formId, source: source), for: window).startStandalone(next: { [weak self, weak window] result in
                            guard let window else { return }
                            switch result {
                            case let .done(_, _, purchasedGift):
                                context.starsContext.load(force: true)
                                context.tonContext.load(force: true)
                                context.starsSubscriptionsContext.load(force: true)
                                giftsContext?.removeStarGift(gift: .unique(gift))
                                resaleContext?.removeStarGift(gift: .unique(gift))

                                if peer.id == context.peerId {
                                    PlayConfetti(for: window, stars: true)
                                    showModalText(for: window, text: L.star.nftGiftBuySuccessSelf(gift.title, resellAmount))
                                } else {
                                    showModalText(for: window, text: L.star.nftGiftBuySuccess(gift.title, resellAmount, peer._asPeer().displayTitle))
                                    AppActions.perform(.starsOpenChat, context, (peer.id, nil))
                                }

                                let savedGift = purchasedGift.flatMap { $0.gift.id == gift.id ? $0 : nil }
                                onPurchase?(savedGift ?? .placeholder(gift: gift))
                                self?.closeModal()
                                topUpDisposable.set(nil)
                                payStep = nil
                            default:
                                break
                            }
                        }, error: { [weak window] error in
                            guard let window else { return }
                            let errorText: String
                            switch error {
                            case .alreadyPaid:
                                errorText = L.checkout.errorInvoiceAlreadyPaid
                            case .generic:
                                errorText = L.unscoped.unknownError
                            case .paymentFailed:
                                errorText = L.checkout.errorPaymentFailed
                            case .precheckoutFailed:
                                errorText = L.checkout.errorPrecheckoutFailed
                            case .starGiftOutOfStock:
                                errorText = L.gift.soldOutError
                            case .disallowedStarGift:
                                errorText = L.gift.sendDisallowError
                            case .starGiftUserLimit:
                                errorText = L.gift.optionsGiftBuyLimitReached
                            case let .serverProvided(value):
                                errorText = value
                            }
                            showModalText(for: window, text: errorText)
                            topUpDisposable.set(nil)
                            payStep = nil
                        })
                    }

                    _ = showModalProgress(signal: context.engine.payments.fetchBotPaymentForm(source: source, themeParams: nil), for: window).startStandalone(next: { [weak window] freshForm in
                        guard let window else { return }
                        let freshAmount = freshForm.invoice.prices.first?.amount ?? 0
                        if freshAmount > fullAmount {
                            let previousAmount = CurrencyAmount(amount: StarsAmount(value: fullAmount, nanos: 0), currency: buyForSelected).fullyFormatted
                            let updatedAmount = CurrencyAmount(amount: StarsAmount(value: freshAmount, nanos: 0), currency: buyForSelected).fullyFormatted
                            verifyAlert(for: window, header: L.star.nftGiftPriceChangedTitle, information: L.star.nftGiftPriceChangedInfo(previousAmount, updatedAmount), ok: L.star.nftGiftPriceChangedOK(updatedAmount), successHandler: { _ in
                                if freshAmount > myBalance.value {
                                    if buyForSelected == .ton {
                                        LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(Int(freshAmount - myBalance.value))], presentation: .modal)
                                    } else {
                                        presentStarsTopUp(freshAmount)
                                    }
                                } else {
                                    performPayment(freshForm.id, freshAmount)
                                }
                            })
                        } else {
                            performPayment(freshForm.id, freshAmount)
                        }
                    }, error: { [weak window] _ in
                        guard let window else { return }
                        showModalText(for: window, text: L.unscoped.unknownError)
                    })
                })
            }

            showModalAlert(for: window, data: getData(), completion: { [weak window] _ in
                if peer.id == context.peerId {
                    payStep?(nil, false)
                } else if let window, let controller = StarGift_AddMessage_Controller(context: context, gift: gift, toPeer: peer, send: { message, isPublic in
                    payStep?(message, isPublic)
                }) {
                    showModal(with: controller, for: window)
                }
            }, takeNewData: { f in
                modifyData = f
            })
        }

        func primary(event: String, call: LoomCall) {
            let screen = resolveScreen(call)
            let window = resolveWindow(call)
            guard wearAction.isActive, !state.isConfirmingOnchainSale else { return }
            withGiftModalSource(for: window) {
                let morphSource = ModalMorphContextSource.current
                if state.acceptsOnchainGift, let visibility = state.profileVisibility, !visibility.saved, case let .message(messageId) = visibility.reference {
                    setOnchainSaleConfirming(true)
                    _ = (context.engine.payments.acceptOnchainStarGift(messageId: messageId) |> deliverOnMainQueue).startStandalone(next: { [weak self, weak window] accepted in
                        guard let self, self.wearAction.isActive else { return }
                        self.setOnchainSaleConfirming(false)
                        if accepted {
                            self.giftsContext.reload()
                            call.send(event, [])
                        } else if let window {
                            showModalText(for: window, text: L.unscoped.unknownError)
                        }
                    })
                    return
                }

                switch state.source {
                case .preview:
                    call.send(event, [])
                case let .quickLook(peer, gift):
                    if gift.usesOnchainSale {
                        if !state.canBuyOnchainGift(gift, context: context) {
                            call.send(event, [])
                        } else if let price = gift.resell(.ton)?.amount.value, price > 0 {
                            if toPeerId == context.peerId {
                                performOnchainGiftAction(gift, action: .buy(expectedAmount: price, peerId: nil, hideName: true, text: nil, entities: nil), window: window)
                            } else if onchainGiftComposer == nil, !loadingOnchainGiftRecipient {
                                loadingOnchainGiftRecipient = true
                                _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: toPeerId)) |> deliverOnMainQueue).startStandalone(next: { [weak self, weak screen, weak window] recipient in
                                    guard let self else { return }
                                    self.loadingOnchainGiftRecipient = false
                                    guard let screen, screen.isLoaded(), screen.view.window != nil, self.wearAction.isActive, let window else { return }
                                    guard let recipient else {
                                        showModalText(for: window, text: L.unscoped.unknownError)
                                        return
                                    }
                                    let draft = self.onchainGiftDraft?.slug == gift.slug ? self.onchainGiftDraft : nil
                                    if let composer = StarGift_AddMessage_Controller(context: self.context, gift: gift, toPeer: recipient, initialText: draft?.text ?? .init(), isPublic: draft?.isPublic ?? false, send: { [weak self, weak screen, weak window] message, isPublic in
                                        guard let self, let screen, screen.isLoaded(), screen.view.window != nil, self.wearAction.isActive, let window else { return }
                                        self.onchainGiftDraft = (gift.slug, message, isPublic)
                                        let (text, entities) = giftPurchaseMessage(message)
                                        self.performOnchainGiftAction(gift, action: .buy(expectedAmount: price, peerId: recipient.id, hideName: !isPublic, text: text, entities: entities), window: window)
                                    }) {
                                        self.onchainGiftComposer = composer
                                        showModal(with: composer, for: window)
                                    }
                                })
                            }
                        } else {
                            refreshOnchainGift(gift.slug, window: window)
                        }
                        return
                    }

                    var giftReference: StarGiftReference?
                    if let purpose = state.purpose, case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, reference, _, _, _, _, _, _, _, _, _, _, _) = purpose {
                        giftReference = reference
                    }
                    if giftReference != nil {
                        let resolvedPeer = peer ?? state.owner
                        let canManage = resolvedPeer.map { $0._asPeer().groupAccess.canManageGifts || $0.id == context.peerId } ?? false
                        if canManage, let next = state.takeNextUpgradeGift, let resolvedPeer, let reference = next.reference {
                            let formSignal = context.engine.payments.fetchBotPaymentForm(source: .starGiftUpgrade(keepOriginalInfo: false, reference: reference), themeParams: nil)
                            _ = showModalProgress(signal: combineLatest(
                                context.engine.payments.starGiftUpgradePreview(giftId: next.gift.id) |> castError(BotPaymentFormRequestError.self),
                                formSignal |> map(Optional.init) |> `catch` { error in
                                    switch error {
                                    case .noPaymentNeeded:
                                        return .single(nil)
                                    default:
                                        return .fail(error)
                                    }
                                }
                            ) |> deliverOnMainQueue, for: window).startStandalone(next: { [weak self] attributes, form in
                                if let attributes {
                                    self?.updateState { current in
                                        current.gift = next.gift
                                        current.source = .upgrade(resolvedPeer, attributes, reference)
                                        current.attributes = attributes.attributes
                                        current.purpose = nil
                                        current.converted = false
                                        current.upgradeForm = form
                                        current.canUpgradeNext = false
                                    }
                                }
                            })
                        } else {
                            call.send(event, [])
                        }
                    } else if gift.resell != nil, StarsHooks.shared.allowsGiftResaleListing(gift) {
                        let peerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: toPeerId)) |> deliverOnMainQueue
                        let starsFormSignal: Signal<BotPaymentForm?, BotPaymentFormRequestError>
                        if gift.resellForTonOnly {
                            starsFormSignal = .single(nil)
                        } else {
                            starsFormSignal = context.engine.payments.fetchBotPaymentForm(source: .starGiftResale(slug: gift.slug, toPeerId: toPeerId, ton: false, hideName: true, text: nil, entities: nil), themeParams: nil) |> map(Optional.init)
                        }
                        let tonFormSignal: Signal<BotPaymentForm?, BotPaymentFormRequestError>
                        if StarsHooks.shared.restrictGiftResaleToStars {
                            tonFormSignal = .single(nil)
                        } else {
                            tonFormSignal = context.engine.payments.fetchBotPaymentForm(source: .starGiftResale(slug: gift.slug, toPeerId: toPeerId, ton: true, hideName: true, text: nil, entities: nil), themeParams: nil) |> map(Optional.init)
                        }

                        _ = showModalProgress(signal: combineLatest(peerSignal |> castError(BotPaymentFormRequestError.self), starsFormSignal, tonFormSignal) |> deliverOnMainQueue, for: window).start(next: { [weak self, weak window] peer, starsForm, tonForm in
                            guard let self, let peer, let window, let form = starsForm ?? tonForm else { return }
                            ModalMorphContextSource.withSource(morphSource) {
                                self.buyResellGift(gift, peer: peer, starsForm: form, tonForm: tonForm ?? form, window: window)
                            }
                        }, error: { [weak window] _ in
                            guard let window else { return }
                            showModalText(for: window, text: L.unscoped.unknownError)
                        })
                    } else {
                        call.send(event, [])
                    }
                case let .previewWear(peer, gift):
                    guard let screen, screen.isLoaded(), let targetWindow = screen.view.window as? Window else { return }
                    guard let owner = state.owner, owner.id == peer.id, state.gift.unique?.id == gift.id else {
                        showModalText(for: targetWindow, text: L.unscoped.unknownError)
                        return
                    }
                    let canPresent: () -> Bool = { [weak self, weak screen, weak targetWindow] in
                        guard let self, let screen, let targetWindow, screen.isLoaded(), screen.view.window === targetWindow else { return false }
                        guard case let .previewWear(currentPeer, currentGift) = self.state.source else { return false }
                        return currentPeer.id == peer.id && currentGift.id == gift.id && self.state.owner?.id == peer.id && self.state.gift.unique?.id == gift.id
                    }
                    wearAction.perform(context: context, peer: owner, gift: gift, window: targetWindow, canPresent: canPresent, completion: { [weak self, weak screen, weak targetWindow] outcome in
                        guard let self, let screen, let targetWindow, self.wearAction.isActive else { return }
                        switch outcome {
                        case .applied:
                            self.updateState { current in
                                current.source = .quickLook(peer, gift)
                                current.converted = true
                            }
                            guard self.wearAction.isActive, screen.isLoaded(), screen.view.window === targetWindow else { return }
                            if case let .quickLook(currentPeer, currentGift) = self.state.source,
                               currentPeer?.id == peer.id, currentGift.id == gift.id,
                               self.state.owner?.id == peer.id, self.state.gift.unique?.id == gift.id {
                                PlayConfetti(for: targetWindow)
                            }
                        case .failed:
                            showModalText(for: targetWindow, text: L.unscoped.unknownError)
                        case .premiumRequired:
                            showModalText(for: targetWindow, text: L.gift.uniqueNeedsPremium, callback: { [weak self, weak targetWindow] _ in
                                guard let self, let targetWindow, self.wearAction.isActive, canPresent() else { return }
                                prem(with: PremiumBoardingController(context: self.context, source: .emoji_status, openFeatures: true), for: targetWindow)
                            })
                        case let .boostRequired(channel, stats, myStatus):
                            ModalMorphContextSource.withSource(morphSource) {
                                AppActions.perform(.starsOpenBoostForWear, self.context, (channel, stats, myStatus, targetWindow))
                            }
                        }
                    })
                case let .upgrade(_, _, reference):
                    guard let starsState = state.starsState else { return }
                    let isPrepaidUpgrade = (state.purpose?.upgradeStars ?? 0) > 0
                    if !isPrepaidUpgrade, state.upgradeForm != nil, let upgradeStars = state.gift.generic?.upgradeStars, starsState.balance.value < upgradeStars {
                        if let controller = Star_ListScreen(context: context, source: .buy(suffix: nil, amount: upgradeStars)) {
                            showModal(with: controller, for: window)
                        }
                        return
                    }
                    let signal = giftsContext.upgradeStarGift(formId: isPrepaidUpgrade ? nil : state.upgradeForm?.id, reference: reference, keepOriginalInfo: state.nameEnabled) |> deliverOnMainQueue
                    _ = showModalProgress(signal: signal, for: window).startStandalone(next: { [weak self, weak window] converted in
                        self?.updateState { current in
                            current.gift = converted.gift
                            current.purpose = .starGift(
                                gift: converted.gift, convertStars: converted.convertStars, text: converted.text, entities: converted.entities,
                                nameHidden: converted.nameHidden, savedToProfile: converted.savedToProfile, converted: true, fromProfile: false,
                                upgraded: true, prepaidUpgradeHash: nil, transferStars: converted.transferStars, canExportDate: converted.canExportDate,
                                reference: converted.reference, sender: nil, saverId: nil, canTransferDate: converted.canTransferDate,
                                canResaleDate: converted.canResaleDate, dropOriginalDetailsStars: converted.dropOriginalDetailsStars,
                                canUpgrade: converted.canUpgrade, number: converted.number, isRefunded: false, canCraftAt: converted.canCraftAt,
                                craftChancePermille: converted.gift.unique?.craftChancePermille, upgradeStars: nil
                            )
                            current.canUpgradeNext = true
                            current.converted = true
                            current.upgradeForm = nil
                            current.ignoreUpgradeGifts.insert(reference)
                            if case let .unique(uniqueGift) = converted.gift {
                                current.source = .quickLook(nil, uniqueGift)
                                current.attributes = uniqueGift.attributes
                            }
                        }
                        if let window {
                            PlayConfetti(for: window)
                        }
                    }, error: { [weak window] error in
                        guard let window else { return }
                        switch error {
                        case .generic, .alreadyUpgraded:
                            showModalText(for: window, text: L.unscoped.unknownError)
                        }
                    })
                case let .giftUpgrade(peer, _, prepaidUpgradeHash):
                    guard let starsState = state.starsState else { return }
                    if let upgradeStars = state.gift.generic?.upgradeStars, starsState.balance.value < upgradeStars {
                        if let controller = Star_ListScreen(context: context, source: .buy(suffix: nil, amount: upgradeStars)) {
                            showModal(with: controller, for: window)
                        }
                        return
                    }
                    let invoiceSource: BotPaymentInvoiceSource = .starGiftPrepaidUpgrade(peerId: peer.id, hash: prepaidUpgradeHash)
                    let signal = context.engine.payments.fetchBotPaymentForm(source: invoiceSource, themeParams: nil)
                    |> mapToSignal { [context] form in
                        context.engine.payments.sendStarsPaymentForm(formId: form.id, source: invoiceSource) |> mapError { _ in BotPaymentFormRequestError.generic }
                    }
                    |> deliverOnMainQueue
                    _ = showModalProgress(signal: signal, for: window).startStandalone(next: { [weak self, weak window] _ in
                        guard let self else { return }
                        AppActions.perform(.starsOpenChat, self.context, (peer.id, nil))
                        call.send(event, [])
                        if let window {
                            PlayConfetti(for: window)
                        }
                    }, error: { [weak window] _ in
                        guard let window else { return }
                        showModalText(for: window, text: L.unscoped.unknownError)
                    })
                case .aboutCraft, .crafting:
                    break
                case .craftSuccess:
                    guard let cachedGift = state.craftCachedGift, let craftCtx = craftGiftsContext else {
                        call.send(event, [])
                        return
                    }
                    if let marketplace = StarGift_MarketplaceController(context: context, peerId: context.peerId, gift: cachedGift, craftGiftsContext: craftCtx, excludedReferences: [], validateGift: { [weak self, weak window] gift in
                        guard let self, let window else { return false }
                        return self.validateCraftGift(gift, at: 0, window: window)
                    }, selectGift: { [weak self] gift in
                        self?.selectCraftGift(gift, at: 0, restarting: true)
                    }) {
                        showModal(with: marketplace, for: window)
                    }
                }
            }
        }

        func openProfileMenu(call: LoomCall) {
            guard case .quickLook = state.source, let profileGiftMenu, let view = call.origin as? LoomView else { return }
            let profileItems = profileGiftMenu()
            guard !profileItems.isEmpty else { return }
            prepareStarGiftDetailMenu(profileItems, perform: { [weak self] action in
                guard let self else { return }
                let analyticsContext = Analytics.shared.captureContext(engine: self.context.engine, peerId: self.context.peerId, inherited: self.resolveScreen(call)?.analyticsContext ?? Analytics.shared.unresolvedContext())
                let presentation = analyticsContext.beginPresentation()
                defer { withExtendedLifetime(presentation) {} }
                self.closeModal()
                action()
            })
            let pinItem = starGiftDetailPinMenuItem(owner: state.gift.unique?.owner, accountPeerId: context.peerId, isCreator: state.owner?._asPeer().groupAccess.isCreator == true, pinnedInfo: state.pinnedInfo, savedToProfile: state.profileVisibility?.saved, togglePin: { [weak self] in
                self?.performAction(id: "pin", event: "", call: call)
            })
            var items = starGiftDetailMenuItems(profileItems, includeDetailPin: giftsContext.collectionId != nil, pinItem: pinItem)
            let additionalIds: Set<String> = ["sell", "unlist", "editPrice", "makeOffer"]
            let additional = buildMenuItems(uniqueGift: state.gift.unique).compactMap { value -> ContextMenuItem? in
                guard case let .record(record) = value, let id = record["id"]?.asString, additionalIds.contains(id), let title = record["title"]?.asString else { return nil }
                let icon = record["icon"]?.asString.flatMap(LocalAnimatedSticker.init(rawValue:))
                return ContextMenuItem(title, handler: { [weak self] in
                    self?.performAction(id: id, event: "", call: call)
                }, itemImage: icon?.value)
            }
            if !items.isEmpty, !additional.isEmpty { items.append(ContextSeparatorItem()) }
            items.append(contentsOf: additional)
            view.showMenu(items)
        }

        func performAction(id: String, event: String, call: LoomCall) {
            let window = resolveWindow(call)
            let uniqueGift = state.gift.unique
            switch id {
            case "transfer":
                withGiftModalSource(for: window) {
                    performTransfer(event: event, call: call, window: window)
                }
            case "wear":
                guard let uniqueGift else { return }
                toggleWear(uniqueGift)
            case "sell":
                guard let uniqueGift else { return }
                withGiftModalSource(for: window) {
                    performSell(uniqueGift, updatePrice: false, window: window)
                }
            case "unlist":
                guard let uniqueGift else { return }
                withGiftModalSource(for: window) {
                    performSell(uniqueGift, updatePrice: false, window: window)
                }
            case "editPrice":
                guard let uniqueGift else { return }
                withGiftModalSource(for: window) {
                    performSell(uniqueGift, updatePrice: true, window: window)
                }
            case "share":
                guard let uniqueGift else { return }
                withGiftModalSource(for: window) {
                    AppActions.perform(.starsShareLink, context, (uniqueGift.link(context), window))
                }
            case "pin":
                if let pinnedInfo = state.pinnedInfo {
                    giftsContext.updateStarGiftPinnedToTop(reference: pinnedInfo.reference, pinnedToTop: !pinnedInfo.pinnedInfo)
                    let nextPinned = !pinnedInfo.pinnedInfo
                    updateState { current in
                        current.pinnedInfo = .init(pinnedInfo: nextPinned, reference: pinnedInfo.reference)
                    }
                    showModalText(for: window, text: nextPinned ? L.gift.tooltipPinned : L.gift.tooltipUnpinned)
                }
            case "copyLink":
                guard let uniqueGift else { return }
                copyToClipboard(uniqueGift.link(context))
                showModalText(for: window, text: L.context.alertCopied)
            case "setAsTheme":
                guard let uniqueGift else { return }
                withGiftModalSource(for: window) {
                    performSetAsTheme(uniqueGift, event: event, call: call, window: window)
                }
            case "toggleVisibility":
                toggleProfileVisibility()
            case "craft":
                guard let uniqueGift else { return }
                if state.source.craftGift != nil {
                    startCrafting()
                } else {
                    openCraftAbout(gift: uniqueGift, window: window)
                }
            case "moveToGifts":
                guard !StarsHooks.shared.restrictGiftResaleToStars, let uniqueGift else { return }
                (AppActions.perform(.starsGiftMoveToGiftsAction, context, (context.window, uniqueGift)) ?? nil)?()
            case "makeOffer":
                guard let uniqueGift else { return }
                withGiftModalSource(for: window) {
                    if !StarsHooks.shared.restrictGiftResaleToStars, AppActions.perform(.starsCanMakeOnchainGiftOffer, context, uniqueGift) == true {
                        let submit: (Int64, Int32, StarGiftOnchainOfferFundingForm?) -> Void = { [context, weak window] amount, duration, fundingForm in
                            guard let window, AppActions.perform(.starsSendOnchainGiftOffer, context, (window, uniqueGift, amount, duration, fundingForm)) != nil else {
                                fundingForm?.finishPreparation()
                                return
                            }
                        }
                        if let controller = LoomScreens.modal(
                            "stars.onchain_offer",
                            context: context,
                            state: StarGiftOnchainOfferLoomLibrary.state(gift: uniqueGift),
                            native: [
                                "window": window,
                                "gift": uniqueGift,
                                "submit": submit,
                            ]
                        ) {
                            showModal(with: controller, for: window)
                        }
                    } else if let peer = state.owner {
                        let resultToken = UUID().uuidString
                        let restrictsTrading = StarsHooks.shared.restrictGiftResaleToStars
                        if let controller = LoomScreens.controller(
                            "stars.gift_offer",
                            context: context,
                            state: [
                                "currency": .string(restrictsTrading ? "XTR" : CurrencyAmount.Currency.stars.stringValue),
                                "restrictsTrading": .bool(restrictsTrading),
                            ],
                            native: [
                                "peer": peer,
                                "gift": uniqueGift,
                                "resultToken": resultToken,
                            ],
                            onResult: { [context, weak window] result in
                                guard let window,
                                      let (amount, duration, stars) = StarGiftOfferLoomLibrary.result(result, token: resultToken),
                                      !restrictsTrading || amount.currency == .stars else { return }
                                _ = showModalProgress(signal: context.engine.payments.sendStarGiftOffer(peerId: peer.id, slug: uniqueGift.slug, amount: amount, duration: duration, allowPaidStars: stars?.value), for: window).startStandalone()
                            }
                        ) as? ModalViewController {
                            showModal(with: controller, for: window)
                        }
                    }
                }
            default:
                break
            }
        }

        private func showLockedGiftAction(window: Window, onDeinit: @escaping () -> Void = {}) {
            let title = L.starGift.actionLockedTitle
            let text = L.starGift.actionLockedText
            if StarsHooks.shared.restrictGiftResaleToStars {
                alert(for: window, header: title, info: text, onDeinit: onDeinit)
            } else {
                verifyAlert(for: window, header: title, information: text, ok: L.starGift.actionLockedOpen, successHandler: { _ in
                    LinkHooks.shared.openExternalLink(L.starGift.actionLockedURL, false)
                }, onDeinit: onDeinit)
            }
        }

        private func performTransfer(event: String, call: LoomCall, window: Window) {
            let analyticsContext = Analytics.shared.captureContext(
                engine: context.engine,
                peerId: context.peerId,
                inherited: screenRef?.analyticsContext ?? Analytics.shared.unresolvedContext()
            )
            let presentation = analyticsContext.beginPresentation()
            defer { withExtendedLifetime(presentation) {} }

            if let gift = state.gift.unique, gift.hostPeerId != nil, gift.giftAddress != nil {
                let lockedPresentation = analyticsContext.beginPresentation()
                showLockedGiftAction(window: window, onDeinit: { lockedPresentation.end() })
                return
            }

            var canExportDate: Int32?
            var transferStars: Int64?
            var convertStars: Int64?
            var canTransferDate: Int32?
            var reference: StarGiftReference?
            if case let .starGift(_, _convertStars, _, _, _, _, _, _, _, _, _transferStars, _canExportDate, _reference, _, _, _, _canTransferDate, _, _, _, _, _, _, _) = state.purpose {
                canExportDate = _canExportDate
                transferStars = _transferStars
                convertStars = _convertStars
                reference = _reference
                canTransferDate = _canTransferDate
            }

            if let canTransferDate, canTransferDate > context.timestamp {
                let unavailablePresentation = analyticsContext.beginPresentation()
                alert(for: window, header: L.gift.transferUnavailableTitle, info: L.gift.transferUnavailableText(stringForFullDate(timestamp: canTransferDate)), onDeinit: { unavailablePresentation.end() })
                return
            }

            guard let reference, let unique = state.gift.unique else { return }
            guard let controller = giftTransferController(
                context: context,
                window: window,
                analyticsContext: analyticsContext,
                gift: unique,
                reference: reference,
                giftsContext: giftsContext,
                canExportDate: canExportDate,
                transferStars: transferStars,
                transfer: { [weak self, weak window] peer, dismiss in
                    guard let self, let window else { return }
                    let transferContext = analyticsContext.restricting(peerId: peer.id)
                    let presentation = transferContext.beginPresentation()
                    defer { withExtendedLifetime(presentation) {} }
                    if let convertStars, let starsState = self.state.starsState, starsState.balance.value < convertStars {
                        AppActions.perform(.featureShowStarsPurchase, self.context, (window, .stars, nil, convertStars, transferContext))
                        return
                    }
                    dismiss()
                    _ = transferContext.preservingPresentation(starGiftTransferOutcome(self.giftsContext.transferStarGift(prepaid: transferStars == nil, reference: reference, peerId: peer.id))).startStandalone(next: { [context = self.context] outcome in
                        switch outcome {
                        case .transferred:
                            _ = transferContext.preservingPresentation(showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 1.5)).start()
                        case let .failed(error):
                            presentStarGiftTransferFailure(error, window: context.window)
                        }
                    })
                    if !event.isEmpty {
                        call.send(event, [])
                    } else {
                        self.closeModal()
                    }
                }
            ) else { return }
            showModal(with: controller, for: window)
        }

        private func performSell(_ gift: StarGift.UniqueGift, updatePrice: Bool, window: Window) {
            if gift.usesOnchainSale {
                guard !state.isConfirmingOnchainSale, !StarsHooks.shared.restrictGiftResaleToStars else { return }
                guard AppActions.perform(.starsCanManageOnchainGift, context, gift) == true else {
                    showLockedGiftAction(window: window)
                    return
                }
                if gift.isListedOnchain {
                    if gift.canChangeOnchainSalePrice, updatePrice {
                        let title = L.starGift.nftControllerChangePrice
                        showFragmentGiftPrice(context: context, window: window, initialAmount: gift.resell(.ton)?.amount.value, title: title, isChangingPrice: true) { [weak self, weak window] amount in
                            guard let self, let window, amount != gift.resell(.ton)?.amount.value else { return }
                            self.performOnchainGiftAction(gift, action: .changePrice(amount: amount), window: window)
                        }
                    } else {
                        performOnchainGiftAction(gift, action: .cancel, relist: updatePrice, window: window)
                    }
                } else {
                    let title = L.starGift.nftControllerListOnBlockchain
                    showFragmentGiftPrice(context: context, window: window, initialAmount: nil, title: title) { [weak self, weak window] amount in
                        guard let self, let window else { return }
                        self.performOnchainGiftAction(gift, action: .list(amount: amount), window: window)
                    }
                }
                return
            }

            if AppActions.perform(.starsCanManageOnchainGift, context, gift) == true {
                let updateListing: (CurrencyAmount?) -> Void = { [weak self, weak window] price in
                    guard let self, let window else { return }
                    let request = self.context.engine.payments.updateStarGiftResalePrice(reference: .slug(slug: gift.slug), price: price)
                    _ = showModalProgress(signal: request, for: window).startStandalone(error: { [weak window] _ in
                        guard let window else { return }
                        alert(for: window, info: L.unscoped.unknownError)
                    }, completed: { [weak self, weak window] in
                        guard let self, let window else { return }
                        self.refreshOnchainGift(gift.slug, window: window)
                    })
                }
                if gift.resell != nil, !updatePrice {
                    verifyAlert(for: window, header: L.gift.unlistConfirmTitle, information: L.gift.unlistConfirmText, ok: L.gift.unlistConfirmOk, successHandler: { _ in
                        updateListing(nil)
                    })
                } else if let controller = StarGift_Sell_Controller(context: context, resellPrice: gift.resellAmounts, defaultCurrency: gift.resellForTonOnly ? .ton : .stars, gift: gift, callback: updateListing) {
                    showModal(with: controller, for: window)
                }
                return
            }

            guard state.canManage else { return }
            if let unique = state.gift.unique, unique.hostPeerId != nil, unique.giftAddress != nil {
                showLockedGiftAction(window: window)
                return
            }

            if case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, reference, _, _, _, canResaleDate, _, _, _, _, _, _, _) = state.purpose {
                if gift.resellStars(context) != nil, !updatePrice, let reference {
                    verifyAlert(for: window, header: L.gift.unlistConfirmTitle, information: L.gift.unlistConfirmText, ok: L.gift.unlistConfirmOk, successHandler: { [weak self, weak window] _ in
                        guard let self, let window else { return }
                        let ownProfile = self.giftsContext.peerId == self.context.peerId && gift.owner?.peerId == self.context.peerId
                        let request = self.giftsContext.updateStarGiftResellPrice(reference: reference, price: nil, id: gift.id)
                        |> beforeCompleted { [weak self] in
                            guard let self, ownProfile, let latest = self.state.gift.unique,
                                  latest.id == gift.id, latest.owner?.peerId == self.context.peerId, !latest.usesOnchainSale else { return }
                            let unlisted = latest.withResellAmounts(nil).withResellForTonOnly(false)
                            self.giftsContext.updateUniqueGiftLocally(reference: reference, gift: unlisted, confirmed: true)
                        }
                        |> `catch` { [weak self] error -> Signal<Never, UpdateStarGiftPriceError> in
                            guard let self, ownProfile, !gift.slug.isEmpty, case .generic = error else { return .fail(error) }
                            return self.context.engine.payments.getUniqueStarGift(slug: gift.slug)
                            |> map { g -> StarGift.UniqueGift? in g }
                            |> `catch` { _ in Signal<StarGift.UniqueGift?, NoError>.single(nil) }
                            |> castError(UpdateStarGiftPriceError.self)
                            |> mapToSignal { [weak self] updated -> Signal<Never, UpdateStarGiftPriceError> in
                                guard let self, let updated, updated.id == gift.id, updated.slug == gift.slug,
                                      updated.owner?.peerId == self.context.peerId, updated.resellAmounts?.isEmpty != false,
                                      !updated.isListedOnchain, !updated.isMySale else { return .fail(error) }
                                self.giftsContext.updateUniqueGiftLocally(reference: reference, gift: updated, confirmed: true)
                                return .complete()
                            }
                        }
                        _ = showModalProgress(signal: request, for: window).startStandalone()
                    })
                } else if let reference {
                    if let canResaleDate, canResaleDate > context.timestamp {
                        alert(for: window, header: L.gift.resaleUnavailableTitle, info: L.gift.resaleUnavailableText(stringForFullDate(timestamp: canResaleDate)))
                        return
                    }
                    if let controller = StarGift_Sell_Controller(context: context, resellPrice: gift.resellAmounts, defaultCurrency: gift.resellForTonOnly ? .ton : .stars, gift: gift, callback: { [weak self, weak window] value in
                        guard let self, let window else { return }
                        if !updatePrice {
                            let data = ModalAlertData(
                                title: nil,
                                info: L.gift.sellConfirmText(gift.title, value.fullyFormatted),
                                description: nil,
                                ok: L.gift.sellConfirmTitle,
                                options: [],
                                mode: .confirm(text: L.modal.cancel, isThird: false),
                                header: StarGiftSaleConfirmationHeader.header(gift: gift, owner: .init(self.context.myPeer!), context: self.context),
                                footer: StarGiftAttributesFooter.footer(gift: gift)
                            )
                            showModalAlert(for: window, data: data, completion: { [weak self, weak window] _ in
                                guard let self, let window else { return }
                                _ = showModalProgress(signal: self.giftsContext.updateStarGiftResellPrice(reference: reference, price: value, id: gift.id), for: window).startStandalone(error: { [weak window] error in
                                    guard let window else { return }
                                    if case let .starGiftResellTooEarly(ts) = error {
                                        showModalText(for: window, text: L.gift.resaleUnavailableText(stringForFullDate(timestamp: ts)))
                                    }
                                }, completed: { [weak window] in
                                    guard let window else { return }
                                    showModalText(for: window, text: L.gift.resaleSetSuccess)
                                })
                            })
                        } else {
                            _ = showModalProgress(signal: self.giftsContext.updateStarGiftResellPrice(reference: reference, price: value, id: gift.id), for: window).startStandalone(completed: { [weak window] in
                                guard let window else { return }
                                showModalText(for: window, text: L.gift.resalePriceUpdate)
                            })
                        }
                    }) {
                        showModal(with: controller, for: window)
                    }
                }
            }
        }

        private func toggleWear(_ gift: StarGift.UniqueGift) {
            wearAction.reset()
            let weared = state.weared
            let owner = state.owner
            if weared, let owner, let file = gift.file {
                StarsHooks.shared.setReactionStatus(context, file, owner._asPeer(), context.timestamp, gift)
            } else if let owner {
                updateState { current in
                    switch current.source {
                    case .previewWear:
                        current.source = .quickLook(owner, gift)
                        current.converted = true
                    default:
                        if current.weared {
                            current.source = .quickLook(owner, gift)
                            current.converted = true
                        } else {
                            current.source = .previewWear(owner, gift)
                            current.converted = false
                        }
                    }
                }
            }
        }

        private func performSetAsTheme(_ gift: StarGift.UniqueGift, event: String, call: LoomCall, window: Window) {
            _ = (AppActions.perform(.starsSelectContact, context, (window, L.selectPeers.titleSelectChat, { [context, weak window] peerIds in
                if gift.themePeerId == peerIds.first {
                    return .single(true)
                } else if let themePeerId = gift.themePeerId {
                    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: themePeerId))
                    |> deliverOnMainQueue
                    |> mapToSignal { [weak window] peer in
                        guard let peer, let window else { return .single(false) }
                        return verifyAlertSignal(
                            for: window,
                            header: "",
                            information: L.chatTheme.uniqueGiftReplaceConfirm(peer._asPeer().displayTitle),
                            ok: L.modal.yes,
                            headerItem: TransferUniqueGiftHeader.header(gift: gift, toPeer: peer, context: context, transferType: .resetTheme)
                        ) |> map { $0 != nil }
                    }
                } else {
                    return .single(true)
                }
            })) ?? .single([])).start(next: { [weak self] peerIds in
                guard let self, let peerId = peerIds.first else { return }
                let signal = self.context.engine.themes.setChatTheme(peerId: peerId, chatTheme: .gift(.unique(gift), [])) |> deliverOnMainQueue
                self.actionsDisposable.add(signal.start(completed: { [weak self] in
                    guard let self else { return }
                    if !event.isEmpty {
                        call.send(event, [])
                    } else {
                        self.closeModal()
                    }
                    AppActions.perform(.starsOpenChat, self.context, (peerId, nil))
                }))
            })
        }

        func showModels(sectionName: String, call: LoomCall) {
            let window = resolveWindow(call)
            let section: StarGift_Builder_Section
            switch sectionName {
            case "symbols": section = .symbols
            case "backdrops": section = .backdrops
            default: section = .models
            }
            let gift = state.gift
            let rarity = gift.unique?.attributes.first(where: { $0.attributeType == .model })?.rarity
            var onlyCraftedModels = true
            if case .permille = rarity {
                onlyCraftedModels = false
            }
            withGiftModalSource(for: window) {
                if let modal = StarGift_ModelBuilderController(context: context, gift: gift, giftId: gift.giftId, defaultMode: section, onlyCraftedModels: onlyCraftedModels) { showModal(with: modal, for: window) }
            }
        }

        func openValue(call: LoomCall) {
            guard let uniqueGift = state.gift.unique else { return }
            let window = resolveWindow(call)
            withGiftModalSource(for: window) {
                let morphSource = ModalMorphContextSource.current
                let signal = context.engine.payments.cachedStarGifts() |> take(1)
                let valueSignal = context.engine.payments.getUniqueStarGiftValueInfo(slug: uniqueGift.slug)
                _ = showModalProgress(signal: combineLatest(queue: .mainQueue(), signal, valueSignal), for: window).start(next: { [context, weak window] gifts, value in
                    guard let window else { return }
                    let gift = gifts?.first(where: { $0.generic?.id == uniqueGift.giftId })?.generic
                    if let gift, let value, let controller = LoomScreens.modal("stars.nft_value", context: context, native: [
                        "gift": gift,
                        "uniqueGift": uniqueGift,
                        "valueInfo": value,
                    ]) {
                        showModal(with: controller, for: window, morphSource: morphSource)
                    }
                })
            }
        }

        private func openPeer(_ peer: EnginePeer, toChat: Bool) {
            closeModal(noMorph: true)
            if toChat {
                AppActions.perform(.starsOpenChat, context, (peer.id, nil))
            } else {
                AppActions.perform(.starsOpenPeerInfo, context, peer.id)
            }
        }

        func openSender(call: LoomCall) {
            _ = resolveScreen(call)
            if let sender = state.headerGiftMessage?.sender {
                openPeer(sender, toChat: false)
            }
        }

        func openAuthorMenu(call: LoomCall) {
            guard let author = state.author, let screen = resolveScreen(call) else { return }
            let data = context.engine.data.subscribe(
                TelegramEngine.EngineData.Item.Peer.Peer(id: author.id),
                TelegramEngine.EngineData.Item.Peer.AboutText(id: author.id)
            ) |> take(1) |> deliverOnMainQueue
            _ = data.start(next: { [weak self, weak screen] result in
                guard let self, let screen, let peer = result.0 else { return }
                var items: [ContextMenuItem] = []
                if let avatarItem = AppActions.perform(.starsMakeAvatarMenuItem, self.context, peer._asPeer()) ?? nil {
                    items.append(avatarItem)
                }
                items.append(ContextMenuItem(peer._asPeer().displayTitle, handler: { [weak self] in
                    self?.openPeer(peer, toChat: true)
                }, itemImage: MenuAnimation.menu_open_profile.value))
                if let username = peer.addressName {
                    items.append(ContextMenuItem("\(username)", handler: { [weak self] in
                        self?.openPeer(peer, toChat: true)
                    }, itemImage: MenuAnimation.menu_atsign.value))
                }
                if case let .known(about) = result.1, let about, !about.isEmpty {
                    items.append(ContextMenuItem(about, handler: { [weak self] in
                        self?.openPeer(peer, toChat: true)
                    }, itemImage: MenuAnimation.menu_bio.value, removeTail: false, overrideWidth: 200))
                }
                screen.showMenu(items)
            })
        }

        private func explorerLink(for address: String) -> String {
            guard !address.isEmpty else { return "" }
            return context.appConfiguration.getStringValue("ton_blockchain_explorer_url", orElse: "https://tonviewer.com/") + address
        }

        func openTablePeer(target: String, call: LoomCall) {
            _ = resolveScreen(call)
            if target == "owner", let owner = state.owner {
                openPeer(owner, toChat: false)
            } else if target.hasPrefix("peer:"), let raw = Int64(target.dropFirst(5)), let peer = state.peerMap[PeerId(raw)] {
                openPeer(peer, toChat: false)
            }
        }

        func deleteOriginalInfo(call: LoomCall) {
            guard let uniqueGift = state.gift.unique,
                  let price = state.dropDetailsStars,
                  let reference = state.purpose?.reference,
                  let string = makeGiftOriginalInfoString(uniqueGift, peerMap: state.peerMap, context: context) else { return }
            let window = resolveWindow(call)
            withGiftModalSource(for: window) {
                let data = ModalAlertData(
                    title: L.starGift.removeDescriptionTitle,
                    info: L.starGift.removeDescriptionInfo,
                    description: nil,
                    ok: L.starGift.removeDescriptionConfirm(L.star.listItemCount(Int(price))),
                    options: [],
                    mode: .confirm(text: L.modal.cancel, isThird: false),
                    footer: StarGiftOriginalDetailsFooter.footer(context: self.context, text: string)
                )
                showModalAlert(for: window, data: data, completion: { [weak self, weak window] _ in
                    guard let self, let window else { return }
                    _ = self.context.engine.payments.dropStarGiftOriginalDetails(reference: reference).start()
                    self.updateState { current in
                        current.droppedInfo = true
                    }
                    _ = showModalSuccess(for: window, icon: theme.icons.successModalProgress, delay: 2.0).start()
                })
            }
        }

        func openOnSale(call: LoomCall) {
            guard let uniqueGift = state.gift.unique else { return }
            let window = resolveWindow(call)
            withGiftModalSource(for: window) {
                performSell(uniqueGift, updatePrice: true, window: window)
            }
        }

        private func shapeHeaderTitle(_ title: NSAttributedString, width: CGFloat, hosted: Bool) -> (CGSize, Value) {
            let palette = paletteIdentity()
            if let cached = shapedHeaderTitle, cached.text == title, cached.palette == palette, cached.width == width, cached.hosted == hosted {
                return (cached.size, cached.spans)
            }
            let layout = TextSystem.shapeAttributedText(title, maxWidth: width, alignment: .natural)
            let size = layout?.size ?? .zero
            let titleKey = "headerTitle"
            let spans: Value
            if let layout, hosted {
                let generation = hostTextRegistry.register(titleKey, layout.withPaletteIdentity(palette))
                spans = .list([.record(["text": .string(title.string), "host": .string(titleKey), "gen": .int(Int(generation))])])
            } else {
                hostTextRegistry.unregister(titleKey)
                spans = .list([])
            }
            shapedHeaderTitle = (title, palette, width, hosted, size, spans)
            return (size, spans)
        }

        private func shapeOnSaleCaption(_ title: String, currency: String, icon: String, width: CGFloat) -> (height: CGFloat, value: Value) {
            let font = NSFont.normal(.short)
            if let cached = shapedOnSaleCaption, cached.font == font, cached.currency == currency, cached.icon == icon,
               cached.width == width, cached.title.utf16.elementsEqual(title.utf16) {
                return (cached.height, cached.value)
            }

            let text = NSMutableAttributedString(string: title, attributes: [.font: font, .foregroundColor: NSColor.white])
            let marker = (title as NSString).range(of: clown)
            if marker.location != NSNotFound {
                text.addAttribute(.foregroundColor, value: NSColor.clear, range: marker)
                text.addAttribute(TextInputAttributes.embedded, value: icon, range: marker)
                text.addAttribute(TGUIKitAccessibility.spokenTextAttribute, value: currency, range: marker)
            }
            let label = TGUIKitAccessibility.spokenText(text)
            text.removeAttribute(TextInputAttributes.embedded, range: NSRange(location: 0, length: text.length))

            let shape = TextSystem.shapeAttributedParagraph(text, width: width)
            let origins = shape.lines.map {
                CGPoint(x: CTLineGetPenOffsetForFlush($0.line, 0.5, shape.size.width), y: $0.frame.minY)
            }
            let layout = LoomHostTextLayout(lines: shape.lines.map(\.line), origins: origins, size: shape.size,
                                            lineHeight: shape.lineHeight, string: text, paletteIdentity: 0, supported: true)
            let height = max(20, shape.size.height + 4)
            let captionTop = round((height - shape.size.height) / 2)
            var fields: [String: Value] = [
                "width": .double(shape.size.width),
                "height": .double(shape.size.height),
                "top": .double(captionTop),
                "label": .string(label)
            ]
            if let layout {
                let generation = hostTextRegistry.register("onSaleCaption", layout.withFixedColors())
                fields["spans"] = .list([.record(["text": .string(title), "host": .string("onSaleCaption"), "gen": .int(Int(generation))])])
                if let rect = layout.embeddedRect(for: marker), rect.width > 10 {
                    let iconFrame = rect.insetBy(dx: 3, dy: 3).offsetBy(dx: 8, dy: captionTop)
                    fields["icon"] = .record([
                        "name": .string(icon),
                        "x": .double(iconFrame.minX),
                        "y": .double(iconFrame.minY),
                        "width": .double(iconFrame.width),
                        "height": .double(iconFrame.height)
                    ])
                }
            }
            let value = Value.record(fields)
            shapedOnSaleCaption = (title, font, currency, icon, width, height, value)
            return (height, value)
        }

        func buildStateValue() -> Value {
            let modalWidth: CGFloat = 340
            let okText = state.okText(context)
            let okHidden = okText.isEmpty
            let uniqueGift = state.gift.unique
            let canManageListing = uniqueGift.map {
                $0.isListedOnchain && AppActions.perform(.starsCanManageOnchainGift, context, $0) == true
            } ?? false

            let backdrop = uniqueGift?.backdrop
            let headerTintColor = state.isStandaloneOnchainPreview ? backdrop?.last : backdrop?.first
            let darkIcon = (headerTintColor?.lightness ?? 1.0) > 0.8

            let titleAttr = state.headerTitle
            let (titleSize, titleHostSpans) = shapeHeaderTitle(titleAttr, width: modalWidth - 40, hosted: state.source.modeName != "previewWear")

            var hasVariants = false
            var variantsSpans: [Value] = []
            var hasOnSale = false
            var onSaleCaption: Value = .null
            var onSalePillHeight: CGFloat = 20
            var infoText = ""
            var infoSpans: Value = .null
            var hasInfoLink = false
            var hasAuthorMenu = false
            var authorPillColor = ""

            if case .upgrade = state.source, let generic = state.gift.generic, generic.upgradeVariantsCount != nil {
                hasVariants = true
                let giftFile = generic.file
                emojiFiles[giftFile.fileId.id] = giftFile
                let raw = L.starGift.viewAllVariants(clown_space)
                let font = NSFont.medium(.title)
                let color = darkPalette.background
                let parts = raw.components(separatedBy: clown)
                for (i, part) in parts.enumerated() {
                    if i > 0 {
                        variantsSpans.append(StarGiftLoomFormat.span(clown, font: font, color: color, emoji: "starGiftNft.gift.\(giftFile.fileId.id)"))
                    }
                    let chevronParts = part.components(separatedBy: ">")
                    for (j, seg) in chevronParts.enumerated() {
                        if j > 0 {
                            variantsSpans.append(StarGiftLoomFormat.span(clown, font: font, color: color, emoji: "starGiftNft.chevron.dark"))
                        }
                        if !seg.isEmpty {
                            variantsSpans.append(StarGiftLoomFormat.span(seg, font: font, color: color))
                        }
                    }
                }
            } else if let uniqueGift, state.canManage || canManageListing,
                      let resell = uniqueGift.usesOnchainSale ? uniqueGift.resell(.ton) : uniqueGift.resell {
                hasOnSale = true
                let usesTon = resell.currency == .ton
                let amount = usesTon ? formatTonAmountText(resell.amount.value, maxDecimalPositions: nil) : resell.formatted
                let currency = usesTon ? TON : L.voiceOver.commonStars
                let icon = usesTon ? "starGiftNft:onSaleCurrency:ton" : "starGiftNft:onSaleCurrency:stars"
                let caption = shapeOnSaleCaption(L.star.nftOnSaleFor(clown_space + amount),
                                                 currency: currency, icon: icon, width: max(1, modalWidth - 36))
                onSaleCaption = caption.value
                onSalePillHeight = caption.height

                if let sender = state.headerGiftMessage?.sender {
                    infoSpans = Self.senderInfoSpans(sender)
                    hasInfoLink = true
                }
            } else {
                if let sender = state.headerGiftMessage?.sender {
                    infoSpans = Self.senderInfoSpans(sender)
                    hasInfoLink = true
                } else {
                    infoText = state.headerInfo
                    if state.author != nil {
                        hasAuthorMenu = true
                        if case .preview = state.source, let patternColor = currentPatternColor() {
                            authorPillColor = StarGiftLoomFormat.hex(patternColor.withAlphaComponent(0.4))
                        }
                    }
                }
            }

            let stacksOnSaleAboveInfo = hasOnSale && state.headerGiftMessage?.sender != nil

            var giftMessageValue: Value = .null
            var giftMessageHeight: CGFloat = 0
            if let message = state.headerGiftMessage {
                let attr = (AppActions.perform(.starsApplyMessageEntities, context, (message.entities ?? [], message.text, 13, { _, _, _, _ in }, .white, true, true)) ?? NSAttributedString()).mutableCopy() as! NSMutableAttributedString
                InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: message.entities ?? [], isPremium: context.isPremium)
                let layout = messageText.layout(attr, width: max(1, modalWidth - 80 - GiftMessageLoomText.widthInsets),
                                                minimumHeight: GiftMessage.avatarSize)
                giftMessageHeight = GiftMessage.topSpacing + layout.bubble.height + GiftMessage.bottomSpacing
                var fields = layout.fields
                fields["avatar"] = .string(message.sender.map { LoomPeerAvatars.name($0.id) } ?? "")
                giftMessageValue = .record(fields)
            } else {
                messageText.clear()
            }

            var actionsList: [Value] = []
            if case .quickLook = state.source {
                let actionDark = (uniqueGift?.backdrop?.first?.lightness ?? 1.0) > 0.8
                let actionColor: NSColor = actionDark ? .black : .white
                let iconSuffix = actionDark ? "dark" : "light"
                let useGlass = System.liquidGlass && uniqueGift?.backdrop?.first != nil
                let fillHex = StarGiftLoomFormat.hex((actionDark ? NSColor(0x000000) : NSColor(0xffffff)).withAlphaComponent(0.2))

                func makeAction(id: String, title: String, iconKind: String, locked: Bool = false) -> Value {
                    var spans: [Value] = []
                    let font = NSFont.normal(.text)
                    let textColor = actionColor.withAlphaComponent(0.8)
                    if locked {
                        spans.append(StarGiftLoomFormat.span(clown, font: font, color: textColor, emoji: "starGiftNft.lock.\(iconSuffix)"))
                        spans.append(StarGiftLoomFormat.span(title + " ", font: font, color: textColor))
                    } else {
                        spans.append(StarGiftLoomFormat.span(title, font: font, color: textColor))
                    }
                    return .record([
                        "id": .string(id),
                        "icon": .string("starGiftNftIcon:\(iconKind):\(iconSuffix)"),
                        "titleSpans": .list(spans),
                        "label": .string(title),
                        "useGlass": .bool(useGlass),
                        "fill": .string(fillHex),
                    ])
                }

                if let uniqueGift, canManageListing {
                    if !state.isConfirmingOnchainSale {
                        if !StarsHooks.shared.restrictGiftResaleToStars {
                            actionsList.append(makeAction(id: "editPrice", title: L.starGift.nftControllerChangePrice, iconKind: "sell"))
                        }
                        if uniqueGift.giftAddress != nil, uniqueGift.hostPeerId == context.peerId, state.owner?.id == context.peerId {
                            actionsList.append(makeAction(id: "wear", title: state.weared ? L.star.nftTakeOff : L.star.nftWear, iconKind: "wear"))
                        }
                        if !StarsHooks.shared.restrictGiftResaleToStars {
                            actionsList.append(makeAction(id: "unlist", title: L.starGift.nftControllerRemoveListing, iconKind: "unlist"))
                        }
                    }
                } else if let uniqueGift, !uniqueGift.isMySale, let owner = state.owner,
                          owner.id == context.peerId || owner._asPeer().groupAccess.canManageGifts || owner.id == uniqueGift.hostPeerId {
                    actionsList.append(makeAction(id: "transfer", title: L.star.nftTransfer, iconKind: "transfer", locked: uniqueGift.hostPeerId != nil))
                    actionsList.append(makeAction(id: "wear", title: state.weared ? L.star.nftTakeOff : L.star.nftWear, iconKind: "wear"))
                    if case .starGift = state.purpose {
                        if !uniqueGift.usesOnchainSale || !StarsHooks.shared.restrictGiftResaleToStars {
                            let isListed = uniqueGift.usesOnchainSale ? uniqueGift.isListedOnchain : uniqueGift.resellStars(context) != nil
                            actionsList.append(makeAction(id: isListed ? "unlist" : "sell", title: isListed ? L.star.nftUnlist : L.star.nftSell, iconKind: isListed ? "unlist" : "sell", locked: !uniqueGift.usesOnchainSale && uniqueGift.hostPeerId != nil))
                        }
                    } else {
                        actionsList.append(makeAction(id: "share", title: L.star.nftShare, iconKind: "share"))
                    }
                }
            }

            var headerHeight: CGFloat = 30 + 100 + 20 + titleSize.height + 5 + 20 + 10 + giftMessageHeight
            if stacksOnSaleAboveInfo {
                headerHeight += onSalePillHeight + 6
            } else if hasOnSale {
                headerHeight += onSalePillHeight - 20
            }
            if !actionsList.isEmpty {
                headerHeight += 70
            }

            let menuItems = buildMenuItems(uniqueGift: uniqueGift)
            let showCraftButton: Bool = {
                guard uniqueGift != nil, !state.source.isWearing else { return false }
                if case .aboutCraft = state.source { return false }
                return state.canManage && state.gift.unique?.craftChancePermille != nil
            }()

            let avatarKey: String
            let wearTooltip: String
            if case let .previewWear(peer, gift) = state.source {
                avatarKey = LoomPeerAvatars.name(peer.id)
                wearTooltip = "\(gift.title) #\(gift.number)"
            } else {
                avatarKey = ""
                wearTooltip = ""
            }

            let headerFields: [String: Value] = [
                "height": .double(Double(headerHeight)),
                "titleSpans": StarGiftLoomFormat.spans(titleAttr, defaultColor: .white, emojiFiles: &emojiFiles),
                "titleHostSpans": titleHostSpans,
                "titleWidth": .double(Double(titleSize.width)),
                "titleHeight": .double(Double(titleSize.height)),
                "infoText": .string(infoText),
                "infoSpans": infoSpans,
                "hasInfoLink": .bool(hasInfoLink),
                "hasAuthorMenu": .bool(hasAuthorMenu),
                "authorPillColor": .string(authorPillColor),
                "hasVariants": .bool(hasVariants),
                "variantsSpans": .list(variantsSpans),
                "hasOnSale": .bool(hasOnSale),
                "onSaleCaption": onSaleCaption,
                "onSalePillHeight": .double(Double(onSalePillHeight)),
                "stacksOnSaleAboveInfo": .bool(stacksOnSaleAboveInfo),
                "giftMessage": giftMessageValue,
                "giftMessageHeight": .double(Double(giftMessageHeight)),
                "backdropKey": .string(currentBackgroundContent().map { backdrops.backdrop($0, style: .header(patternCenterY: 96), fades: backdropRev > 0) } ?? ""),
                "modelKey": .string(currentModelFile() != nil ? "starGiftNft:model" : ""),
                "modelRev": .int(modelRev),
                "avatarKey": .string(avatarKey),
                "wearTooltip": .string(wearTooltip),
                "glassTint": .string(headerTintColor.map(StarGiftLoomFormat.hex) ?? ""),
                "craftGlassTint": .string(uniqueGift?.backdrop?.first.map(StarGiftLoomFormat.hex) ?? ""),
                "darkIcon": .bool(darkIcon),
                "showCraftButton": .bool(showCraftButton),
                "actions": .list(actionsList),
                "menuItems": .list(menuItems),
            ]
            let headerValue: Value = .record(headerFields)

            let showTopBlockchainInfo = !state.source.isCrafting && state.gift.unique?.giftAddress != nil && state.gift.unique?.hostPeerId != nil
            let visibility = state.profileVisibility
            let showProfileVisibility = !state.source.isCrafting && state.converted && visibility != nil && !state.acceptsOnchainGift && state.takeNextUpgradeGift == nil
            let showBottomBlockchainInfo: Bool = {
                guard !state.source.isCrafting, state.converted, !state.isStandaloneOnchainPreview,
                      let gift = state.gift.unique, gift.giftAddress != nil, gift.hostPeerId == nil,
                      case .address = gift.owner else { return false }
                return true
            }()

            let tableValue = state.converted && !state.source.isCrafting ? buildTableValue(modalWidth: modalWidth) : .record(["leftWidth": .double(80), "rows": .list([])])

            let hasToggle: Bool = {
                switch state.source {
                case .giftUpgrade: return false
                default: return !state.isPreview
                }
            }()
            let toggleHasComment = !(state.transaction?.title == nil || state.transaction?.title?.isEmpty == true)
            let fromManualShow: Bool = {
                if case let .aboutCraft(_, manual) = state.source { return manual }
                return false
            }()

            return .record([
                "ready": .bool(true),
                "mode": .string(state.source.modeName),
                "hasProfileMenu": .bool(state.source.modeName == "quickLook" && profileGiftMenu != nil),
                "converted": .bool(state.converted),
                "acceptsOnchainGift": .bool(state.acceptsOnchainGift),
                "isConfirmingOnchainSale": .bool(state.isConfirmingOnchainSale),
                "fromManualShow": .bool(fromManualShow),
                "nameEnabled": .bool(state.nameEnabled),
                "hasToggle": .bool(hasToggle),
                "toggleHasComment": .bool(toggleHasComment),
                "analytics": .string(state.source.analyticsScreen.rawValue),
                "okText": .string(okText),
                "okHidden": .bool(okHidden),
                "hasUniqueGift": .bool(uniqueGift != nil),
                "header": headerValue,
                "explorerLink": .string(state.gift.unique?.giftAddress.map(explorerLink(for:)) ?? ""),
                "showTopBlockchainInfo": .bool(showTopBlockchainInfo),
                "showBottomBlockchainInfo": .bool(showBottomBlockchainInfo),
                "showProfileVisibility": .bool(showProfileVisibility),
                "profileSaved": .bool(visibility?.saved ?? false),
                "table": tableValue,
            ])
        }

        private static func senderInfoSpans(_ sender: EnginePeer) -> Value {
            let senderName = sender._asPeer().displayTitle
            let raw = L.chat.serviceStarGiftFrom(senderName)
            let attr = NSMutableAttributedString()
            attr.append(string: raw, color: NSColor.white.withAlphaComponent(0.8), font: .normal(.text))
            let range = attr.string.nsstring.range(of: senderName, options: .backwards)
            if range.location != NSNotFound {
                attr.addAttribute(.foregroundColor, value: NSColor.white, range: range)
                attr.addAttribute(.font, value: NSFont.medium(.text), range: range)
            }
            var dummy: [Int64: TelegramMediaFile] = [:]
            return StarGiftLoomFormat.spans(attr, defaultColor: NSColor.white.withAlphaComponent(0.8), emojiFiles: &dummy)
        }

        private func buildMenuItems(uniqueGift: StarGift.UniqueGift?) -> [Value] {
            guard let uniqueGift, !state.source.isWearing else { return [] }
            var items: [Value] = []
            func item(id: String, title: String, icon: LocalAnimatedSticker?) -> Value {
                var r: [String: Value] = ["id": .string(id), "title": .string(title)]
                if let icon { r["icon"] = .string(icon.rawValue) }
                return .record(r)
            }
            let owner = state.owner?._asPeer()
            let visibility = state.profileVisibility
            if case let .peerId(peerId) = uniqueGift.owner,
               peerId == context.peerId || owner?.groupAccess.isCreator == true,
               let pinnedInfo = state.pinnedInfo, visibility?.saved != false {
                items.append(item(id: "pin", title: pinnedInfo.pinnedInfo ? L.message.contextUnpin : L.message.contextPin, icon: pinnedInfo.pinnedInfo ? .menu_unpin : .menu_pin))
            }
            items.append(item(id: "copyLink", title: L.modal.copyLink, icon: .menu_copy_link))
            items.append(item(id: "share", title: L.story.myInputShare, icon: .menu_share))

            if case let .peerId(peerId) = uniqueGift.owner, peerId == context.peerId, uniqueGift.flags.contains(.isThemeAvailable) {
                items.append(item(id: "setAsTheme", title: L.gift.contextMenuSetAsTheme, icon: .menu_change_colors))
            }
            if !uniqueGift.isMySale, case let .peerId(peerId) = uniqueGift.owner, peerId == context.peerId || owner?.groupAccess.isCreator == true {
                if let visibility, !state.acceptsOnchainGift {
                    items.append(item(id: "toggleVisibility", title: visibility.saved ? L.gift.viewContextHideFromProfile : L.gift.viewContextShowOnProfile, icon: visibility.saved ? .menu_eye_slash : .menu_eye))
                }
                items.append(item(id: "transfer", title: L.gift.transferConfirmationTransferFree, icon: .menu_replace))
                if uniqueGift.craftChancePermille != nil {
                    items.append(item(id: "craft", title: L.starGift.craftMenuItem, icon: .menu_craft))
                }
            }
            let onchainSale = uniqueGift.usesOnchainSale
            if !state.isConfirmingOnchainSale, !onchainSale || !StarsHooks.shared.restrictGiftResaleToStars, AppActions.perform(.starsCanManageOnchainGift, context, uniqueGift) == true {
                if !onchainSale {
                    let isListed = uniqueGift.resell != nil
                    items.append(item(id: isListed ? "unlist" : "sell", title: isListed ? L.star.nftUnlist : L.star.nftSell, icon: .menu_fragment_list))
                    if isListed {
                        items.append(item(id: "editPrice", title: L.star.nftPriceEdit, icon: .menu_edit))
                    }
                } else if uniqueGift.isListedOnchain {
                    let fixedSale = uniqueGift.canChangeOnchainSalePrice
                    let changeTitle = fixedSale ? L.starGift.nftControllerChangePrice : L.starGift.nftControllerChangeFragmentPrice
                    let removeTitle = fixedSale ? L.starGift.nftControllerRemoveListing : L.starGift.nftControllerRemoveFromFragment
                    items.append(item(id: "editPrice", title: changeTitle, icon: .menu_edit))
                    items.append(item(id: "unlist", title: removeTitle, icon: .menu_fragment_list))
                } else if !uniqueGift.isMySale {
                    items.append(item(id: "sell", title: L.starGift.nftControllerListOnBlockchain, icon: .menu_fragment_list))
                }
            }
            if !onchainSale, !StarsHooks.shared.restrictGiftResaleToStars, (AppActions.perform(.starsGiftMoveToGiftsAction, context, (context.window, uniqueGift)) ?? nil) != nil {
                items.append(item(id: "moveToGifts", title: L.gift.transferMoveToGifts, icon: .menu_replace))
            }
            if !StarsHooks.shared.restrictGiftResaleToStars, AppActions.perform(.starsCanMakeOnchainGiftOffer, context, uniqueGift) == true {
                items.append(item(id: "makeOffer", title: L.starGift.nftOfferToBuy, icon: .menu_paid))
            } else if !uniqueGift.isMySale, !state.canManage, state.owner != nil {
                items.append(item(id: "makeOffer", title: L.starGift.nftOfferToBuy, icon: .menu_paid))
            }
            return items
        }

        private func buildTableValue(modalWidth: CGFloat) -> Value {
            var rows: [Value] = []
            var leftLabels: [String] = []
            let isBlockchainTelegram = state.gift.unique?.hostPeerId != nil && state.gift.unique?.giftAddress != nil

            func makeBadge(text: String, color: NSColor?, action: String) -> Value {
                let c = color ?? theme.colors.accent
                return .record([
                    "text": .string(text),
                    "color": .string(StarGiftLoomFormat.hex(c)),
                    "bg": .string(StarGiftLoomFormat.hex(c.withAlphaComponent(0.2))),
                    "action": .string(action),
                ])
            }

            func makeRow(
                id: String,
                left: String,
                value: String = "",
                valueColor: String = "text",
                spans: Value = .null,
                maxLines: Int = 0,
                leftAvatar: String = "",
                rightStatus: String = "",
                rightStatusWidth: Int = 0,
                badge: Value = .null,
                canDelete: Bool = false,
                minHeight: Int = 40
            ) -> Value {
                if !left.isEmpty {
                    leftLabels.append(left)
                }
                return .record([
                    "id": .string(id),
                    "left": .string(left),
                    "value": .string(value),
                    "valueColor": .string(valueColor),
                    "spans": spans,
                    "maxLines": .int(maxLines),
                    "leftAvatar": .string(leftAvatar),
                    "rightStatus": .string(rightStatus),
                    "rightStatusWidth": .int(rightStatusWidth),
                    "badge": badge,
                    "canDelete": .bool(canDelete),
                    "minHeight": .int(minHeight),
                ])
            }

            if isBlockchainTelegram, let address = state.gift.unique?.giftAddress {
                let text = address.prefixWithDots(20, mode: .middle)
                let spans: Value = .list([StarGiftLoomFormat.span(text, font: .medium(.text), color: theme.colors.accentIcon, link: explorerLink(for: address))])
                rows.append(makeRow(id: "blockchainOwner", left: L.gift.uniqueOwner, spans: spans))
            }

            let ownerLabel = isBlockchainTelegram ? L.gift.uniqueTelegram : L.gift.uniqueOwner
            let ownerMaxLines = state.isTonOwner ? 3 : 1
            if let peer = state.owner {
                let title = String(decoding: peer._asPeer().displayTitle.utf16.prefix(400_000), as: UTF16.self)
                let spans: Value = .list([StarGiftLoomFormat.span(title, font: .medium(.text), color: theme.colors.accentIcon, link: "owner")])
                let statusSize = PremiumStatusControl.controlSize(peer._asPeer(), false, left: false)
                let statusKey = statusSize != nil ? "starGiftNft:status:\(peer.id.toInt64())" : ""
                rows.append(makeRow(
                    id: "owner",
                    left: ownerLabel,
                    spans: spans,
                    maxLines: ownerMaxLines,
                    leftAvatar: LoomPeerAvatars.name(peer.id),
                    rightStatus: statusKey,
                    rightStatusWidth: Int(statusSize?.width ?? 0)
                ))
            } else if let ownerName = state.ownerName {
                if state.isStandaloneOnchainPreview, let addressAttr = StarsHooks.shared.onchainGiftOwnerAddressLayout?(ownerName) {
                    let mutable = NSMutableAttributedString(attributedString: addressAttr)
                    mutable.addAttribute(.link, value: explorerLink(for: ownerName), range: NSRange(location: 0, length: mutable.length))
                    let spans = StarGiftLoomFormat.spans(mutable, defaultColor: theme.colors.accentIcon, emojiFiles: &emojiFiles)
                    rows.append(makeRow(id: "owner", left: ownerLabel, spans: spans, maxLines: ownerMaxLines))
                } else if state.isTonOwner {
                    let short = String(decoding: ownerName.prefixWithDots(20, mode: .middle).utf16.prefix(400_000), as: UTF16.self)
                    let spans: Value = .list([StarGiftLoomFormat.span(short, font: .medium(.text), color: theme.colors.accentIcon, link: explorerLink(for: ownerName))])
                    rows.append(makeRow(id: "owner", left: ownerLabel, spans: spans, maxLines: ownerMaxLines))
                } else {
                    rows.append(makeRow(id: "owner", left: ownerLabel, value: ownerName, valueColor: "text", maxLines: ownerMaxLines))
                }
            } else {
                rows.append(makeRow(id: "owner", left: ownerLabel, value: "—", valueColor: "secondary", maxLines: ownerMaxLines))
            }

            if let uniqueGift = state.gift.unique {
                for (index, attr) in uniqueGift.attributes.enumerated() {
                    switch attr {
                    case let .model(name, _, rarity, _):
                        rows.append(makeRow(id: "model.\(index)", left: L.gift.uniqueModel, value: name, badge: makeBadge(text: rarity.badgeText, color: rarity.badgeColor, action: "models")))
                    case let .pattern(name, _, rarity):
                        rows.append(makeRow(id: "pattern.\(index)", left: L.gift.uniqueSymbol, value: name, badge: makeBadge(text: rarity.badgeText, color: rarity.badgeColor, action: "symbols")))
                    case let .backdrop(name, _, _, _, _, _, rarity):
                        rows.append(makeRow(id: "backdrop.\(index)", left: L.gift.uniqueBackdrop, value: name, badge: makeBadge(text: rarity.badgeText, color: rarity.badgeColor, action: "backdrops")))
                    default:
                        break
                    }
                }

                let availText = L.star.transactionGiftUpgradeIssued(Int(uniqueGift.availability.issued).formattedWithSeparator, Int(uniqueGift.availability.total).formattedWithSeparator)
                rows.append(makeRow(id: "availability", left: L.star.transactionAvailability, value: availText))

                if let valueAmount = uniqueGift.valueAmount, let currency = uniqueGift.valueCurrency {
                    let formatted: String
                    if state.isStandaloneOnchainPreview {
                        let formatter = setupCurrencyNumberFormatter(currency: currency)
                        formatter.minimumFractionDigits = 0
                        let amount = NSDecimalNumber(mantissa: valueAmount.magnitude, exponent: -Int16(currencyDecimalDigits(currency)), isNegative: valueAmount < 0)
                        formatted = "~" + (formatter.string(from: amount) ?? formatCurrencyAmount(valueAmount, currency: currency))
                    } else {
                        formatted = formatCurrencyAmount(valueAmount, currency: currency)
                    }
                    rows.append(makeRow(id: "value", left: L.starGift.valueRowLabel, value: formatted, badge: makeBadge(text: L.starGift.valueRowBadge, color: nil, action: "value")))
                }

                if !state.droppedInfo, let original = makeGiftOriginalInfoString(uniqueGift, peerMap: state.peerMap, context: context) {
                    let spans = StarGiftLoomFormat.spans(original, defaultColor: theme.colors.text, linkTransform: { raw in
                        if let peerId = raw as? PeerId {
                            return "peer:\(peerId.toInt64())"
                        }
                        return raw as? String
                    }, emojiFiles: &emojiFiles)
                    rows.append(makeRow(id: "originalInfo", left: "", spans: spans, canDelete: state.dropDetailsStars != nil))
                }
            }

            if state.headerGiftMessage == nil, let text = state.purpose?.giftText, !text.isEmpty {
                let entities = state.purpose?.giftEntities
                let attr = (AppActions.perform(.starsApplyMessageEntities, context, (entities ?? [], text, theme.fontSize, { _, _, _, _ in }, theme.colors.text, theme.colors.isDark, true)) ?? NSAttributedString()).mutableCopy() as! NSMutableAttributedString
                InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: entities ?? [], isPremium: context.isPremium)
                let spans = StarGiftLoomFormat.spans(attr, defaultColor: theme.colors.text, emojiFiles: &emojiFiles)
                rows.append(makeRow(id: "giftText", left: "", spans: spans))
            }

            let availableWidth = modalWidth / 1.5 - 40
            var maxLeft: CGFloat = 0
            for label in leftLabels {
                let attributed = NSAttributedString.initialize(string: label, color: theme.colors.text, font: .normal(.text))
                let width = TextSystem.shapeAttributedText(attributed, maxWidth: availableWidth, alignment: .leading)?.size.width ?? 0
                maxLeft = max(maxLeft, width + 20)
            }

            return .record([
                "leftWidth": .double(Double(maxLeft)),
                "rows": .list(rows),
            ])
        }

        func makeCraftingData() -> GiftCraftingAreaData {
            GiftCraftingAreaData(
                context: context,
                selectedSlots: state.craftSelectedSlots,
                selectedCount: state.craftSelectedCount,
                successChance: state.craftSuccessChance,
                variantsCount: state.craftVariantsCount,
                giftFile: state.source.craftGift?.file,
                initialGiftRef: state.craftInitialGiftRef,
                backdropChances: state.craftBackdropChances,
                patternChances: state.craftPatternChances,
                craftingState: state.craftingState,
                dismiss: { [weak self] in
                    guard let self else { return }
                    if case .failed = self.state.craftingState {
                        self.closeModal()
                    } else if case let .crafting(gift) = self.state.source {
                        self.updateState { current in
                            current.source = .quickLook(current.owner, gift)
                            current.converted = true
                        }
                    }
                },
                craft: { [weak self] startAnimation, onSuccess, onFailure, onError in
                    self?.performCraft(startAnimation: startAnimation, onSuccess: onSuccess, onFailure: onFailure, onError: onError)
                },
                removeGift: { [weak self] gift in
                    self?.updateState { current in
                        if let index = current.craftSelectedSlots.firstIndex(where: { $0?.reference == gift.reference }) {
                            current.craftSelectedSlots[index] = nil
                        } else if let index = current.craftSelectedSlots.firstIndex(where: { $0 == nil }) {
                            current.craftSelectedSlots[index] = gift
                        }
                    }
                },
                showModels: { [weak self] in
                    guard let self, let gift = self.state.source.craftGift else { return }
                    let window = self.resolveWindow(nil)
                    withGiftModalSource(for: window) {
                        if let modal = StarGift_ModelBuilderController(context: self.context, gift: .unique(gift), giftId: gift.giftId, onlyCraftedModels: true) { showModal(with: modal, for: window) }
                    }
                },
                showMarketplace: { [weak self] slotIndex in
                    guard let self, let cachedGift = self.state.craftCachedGift, let craftCtx = self.craftGiftsContext else { return }
                    let window = self.resolveWindow(nil)
                    let excludedReferences = Set(self.state.craftSelectedGifts.compactMap { $0.reference })
                    withGiftModalSource(for: window) {
                        if let marketplace = StarGift_MarketplaceController(context: self.context, peerId: self.context.peerId, gift: cachedGift, craftGiftsContext: craftCtx, excludedReferences: excludedReferences, validateGift: { [weak self, weak window] gift in
                            guard let self, let window else { return false }
                            return self.validateCraftGift(gift, at: slotIndex, window: window)
                        }, selectGift: { [weak self] gift in
                            self?.selectCraftGift(gift, at: slotIndex)
                        }) {
                            showModal(with: marketplace, for: window)
                        }
                    }
                },
                showAbout: { [weak self] in
                    guard let self, let gift = self.state.source.craftGift else { return }
                    self.updateState { current in
                        current.source = .aboutCraft(gift, fromManualShow: true)
                    }
                },
                showBackdropChanceHint: { [weak self] name, percent in
                    guard let self else { return }
                    showModalText(for: self.resolveWindow(nil), text: L.starGift.craftBackdropChanceHint("\(percent)%", name))
                },
                showPatternChanceHint: { [weak self] name, percent in
                    guard let self else { return }
                    showModalText(for: self.resolveWindow(nil), text: L.starGift.craftPatternChanceHint("\(percent)%", name))
                },
                craftAnother: { [weak self] in
                    guard let self, let cachedGift = self.state.craftCachedGift, let craftCtx = self.craftGiftsContext else { return }
                    let window = self.resolveWindow(nil)
                    withGiftModalSource(for: window) {
                        if let marketplace = StarGift_MarketplaceController(context: self.context, peerId: self.context.peerId, gift: cachedGift, craftGiftsContext: craftCtx, excludedReferences: [], validateGift: { [weak self, weak window] gift in
                            guard let self, let window else { return false }
                            return self.validateCraftGift(gift, at: 0, window: window)
                        }, selectGift: { [weak self] gift in
                            self?.selectCraftGift(gift, at: 0, restarting: true)
                        }) {
                            showModal(with: marketplace, for: window)
                        }
                    }
                },
                showSuccess: { [weak self] uniqueGift in
                    guard let self else { return }
                    PlayConfetti(for: self.resolveWindow(nil))
                    self.updateState { current in
                        current.source = .craftSuccess(uniqueGift)
                        current.gift = .unique(uniqueGift)
                        current.attributes = uniqueGift.attributes
                    }
                }
            )
        }

        private func performCraft(
            startAnimation: @escaping () -> Void,
            onSuccess: @escaping (ProfileGiftsContext.State.StarGift) -> Void,
            onFailure: @escaping ([ProfileGiftsContext.State.StarGift]) -> Void,
            onError: @escaping () -> Void
        ) {
            guard let craftCtx = craftGiftsContext else { return }
            let window = resolveWindow(nil)
            guard let firstGift = state.craftSelectedSlots[0], let uniqueGift = firstGift.gift.unique else {
                onError()
                return
            }
            guard canUseAsFirstCraftSource(uniqueGift) else {
                onError()
                alert(for: window, header: L.starGift.nftCantChooseFirst, info: L.starGift.nftCantChooseFirstInfo)
                return
            }
            let selectedGifts = state.craftSelectedGifts
            let references = selectedGifts.compactMap { $0.reference }
            guard references.count == selectedGifts.count else {
                onError()
                return
            }
            var animationStarted = false
            let giftsContext = self.giftsContext
            _ = (craftCtx.craft(references: references) |> deliverOnMainQueue).startStandalone(next: { [weak giftsContext] result in
                if !animationStarted {
                    animationStarted = true
                    craftCtx.removeGifts(references: references)
                    startAnimation()
                }
                giftsContext?.removeStarGifts(references: references)
                giftsContext?.insertStarGifts(gifts: [result])
                onSuccess(result)
            }, error: { [weak self, weak window] error in
                guard let self, let window else { return }
                switch error {
                case .generic:
                    onError()
                    showModalText(for: window, text: L.unscoped.unknownError)
                case let .tooEarly(seconds):
                    onError()
                    showModalText(for: window, text: L.starGift.craftTooEarly(autoremoveLocalized(Int(seconds))))
                case .unavailable:
                    onError()
                    showModalText(for: window, text: L.starGift.craftUnavailable)
                case .craftFailed:
                    if !animationStarted {
                        animationStarted = true
                        craftCtx.removeGifts(references: references)
                        startAnimation()
                    }
                    self.giftsContext.removeStarGifts(references: references)
                    self.updateState { current in
                        current.craftingState = .failed(gifts: selectedGifts)
                    }
                    onFailure(selectedGifts)
                }
            })
        }

        func makeHostedLayer(_ name: String) -> LoomHostedLayer? {
            if name == "starGiftNft:model" {
                return NftModelHost(session: self)
            }
            if name.hasPrefix("starGiftNft:status:"), let raw = Int64(name.dropFirst(19)), let peer = statusPeers[PeerId(raw)] {
                return NftStatusHost(context: context, peer: peer)
            }
            return craftingAreaValue?.makeLayer(name)
        }

        func makeNativeControl(_ name: String) -> LoomNativeControl? {
            craftingAreaValue?.makeMedia(name)
        }

        func handlesImage(_ name: String) -> Bool {
            if name.hasPrefix("starGiftNftIcon:") { return true }
            if craftingAreaValue?.handlesImage(name) == true { return true }
            if name == "starGiftNft:messageBubble" || name.hasPrefix("starGiftNft:onSaleCurrency:") { return true }
            if name.hasPrefix("emoji:starGiftNft.") { return true }
            if name.hasPrefix("emoji:"), let id = Int64(name.dropFirst(6)), emojiFiles[id] != nil {
                return true
            }
            return false
        }

        func loadImage(_ name: String, size: CGSize, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if let craftingArea = craftingAreaValue, craftingArea.handlesImage(name) {
                craftingArea.loadImage(name, update: update)
                return nil
            }
            if name == "starGiftNft:messageBubble" {
                guard let image = Self.bubbleImage(size: size) else { return nil }
                update(image, false)
                return nil
            }
            if name.hasPrefix("starGiftNft:onSaleCurrency:") {
                let asset = name.hasSuffix(":ton") ? "Icon_Ton_Balance_Filled" : XTR_ICON
                update(NSImage(named: asset)?.precomposed(.white), false)
                return nil
            }
            if name.hasPrefix("starGiftNftIcon:") {
                let rest = String(name.dropFirst(16))
                let image = resolveIcon(rest)
                update(image, false)
                return nil
            }
            if name.hasPrefix("emoji:starGiftNft.") {
                let token = String(name.dropFirst(18))
                if token.hasPrefix("gift."), let id = Int64(token.dropFirst(5)), let file = emojiFiles[id] {
                    guard size.width > 0, size.height > 0 else { return nil }
                    return loadAnimatedEmoji(file: file, color: nil, size: size, update: update)
                }
                let image: CGImage?
                switch token {
                case "lock.light":
                    image = NSImage(named: "Icon_EmojiLock")?.precomposed(NSColor.white.withAlphaComponent(0.8))
                case "lock.dark":
                    image = NSImage(named: "Icon_EmojiLock")?.precomposed(NSColor.black.withAlphaComponent(0.8))
                case "chevron.dark":
                    image = NSImage(named: "Icon_GeneralNext")?.precomposed(darkPalette.background)
                default:
                    image = nil
                }
                update(image, false)
                return nil
            }
            if name.hasPrefix("emoji:"), let id = Int64(name.dropFirst(6)), let file = emojiFiles[id] {
                guard size.width > 0, size.height > 0 else { return nil }
                return loadAnimatedEmoji(file: file, color: nil, size: size, update: update)
            }
            return nil
        }

        private func loadAnimatedEmoji(file: TelegramMediaFile, color: NSColor?, size: CGSize, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            var holder: InlineStickerItemLayer?
            holder = InlineStickerItemLayer(
                account: context.account,
                inlinePacksContext: context.inlinePacksContext,
                emoji: .init(fileId: file.fileId.id, file: file, emoji: clown, color: color),
                size: size,
                playPolicy: .loop,
                textColor: color ?? .white,
                contentDidUpdate: { image in
                    update(image, false)
                }
            )
            holder?.isPlayable = true
            return LoomImageRequest {
                holder = nil
            }
        }

        private static func bubbleImage(size: CGSize) -> CGImage? {
            guard size.width > 0, size.height > 0 else { return nil }
            let (source, insets) = messageBubbleImageModern(
                incoming: true,
                fillColor: NSColor.white.withAlphaComponent(0.15),
                strokeColor: .clear,
                neighbors: .none
            )
            let scale = System.backingScale
            return generateImage(size, contextGenerator: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                LoomImageTransform.drawSlice(source, in: context, bounds: CGRect(origin: .zero, size: size), insets: insets, scale: scale)
            }, scale: scale)
        }

        private func resolveIcon(_ key: String) -> CGImage? {
            let parts = key.split(separator: ":")
            let name = String(parts.first ?? "")
            let color: NSColor = parts.count > 1 && parts[1] == "dark" ? .black : .white
            switch name {
            case "actions": return TelegramThemeHooks.shared.image(.iconChatActions).precomposed(color)
            case "anvil": return TelegramThemeHooks.shared.image(.iconNftAnvil).precomposed(color)
            case "transfer": return TelegramThemeHooks.shared.image(.iconNFTTransfer).precomposed(color)
            case "wear": return TelegramThemeHooks.shared.image(.iconNFTWear).precomposed(color)
            case "sell": return TelegramThemeHooks.shared.image(.iconNftSell).precomposed(color)
            case "unlist": return TelegramThemeHooks.shared.image(.iconNftUnlist).precomposed(color)
            case "share": return TelegramThemeHooks.shared.image(.iconNFTShare).precomposed(color)
            case "delete": return TelegramThemeHooks.shared.image(.menuDelete).precomposed(theme.colors.accent)
            case "wearBadge": return TelegramThemeHooks.shared.image(.iconNFTRadiantBadge).precomposed(theme.colors.accent)
            case "wearDesign": return TelegramThemeHooks.shared.image(.iconChannelFeatureCoverIcon).precomposed(theme.colors.accent)
            case "wearProof": return TelegramThemeHooks.shared.image(.iconNFTVerification).precomposed(theme.colors.accent)
            case "optionDiamond": return TelegramThemeHooks.shared.image(.iconOptionDiamond).precomposed(theme.colors.accent)
            case "optionDice": return TelegramThemeHooks.shared.image(.iconOptionDice).precomposed(theme.colors.accent)
            case "optionCraft": return TelegramThemeHooks.shared.image(.iconOptionCraft).precomposed(theme.colors.accent)
            default: return nil
            }
        }
    }

    private final class NftModelHost: LoomHostedLayer {
        private let host: GiftStickerHost
        var layer: CALayer { host.layer }
        private weak var session: Session?

        init(session: Session) {
            self.session = session
            self.host = GiftStickerHost(account: session.context.account, file: session.currentModelFile(), playPolicy: .loop)
        }

        func hosted(in view: NSView?) {
            host.hosted(in: view)
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            host.updateFile(session?.currentModelFile(), size: size)
        }
    }

    private final class NftStatusHost: LoomHostedLayer {
        let layer = CALayer()
        private let context: any AccountContextProtocol
        private let peer: EnginePeer
        private var statusLayer: PremiumStatusLayer?
        private weak var hostView: NSView?

        init(context: any AccountContextProtocol, peer: EnginePeer) {
            self.context = context
            self.peer = peer
        }

        func hosted(in view: NSView?) {
            self.hostView = view
            statusLayer?.visibilityView = view
            statusLayer?.hostDidMoveToWindow()
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            if statusLayer == nil, let created = PremiumStatusLayer.layer(
                peer._asPeer(),
                account: context.account,
                inlinePacksContext: context.inlinePacksContext,
                left: false,
                isSelected: false,
                cached: nil,
                animated: false
            ) {
                created.visibilityView = hostView
                layer.addSublayer(created)
                statusLayer = created
            }
            statusLayer?.frame = CGRect(origin: .zero, size: size)
        }
    }
}

public enum StarGiftSellLoomLibrary {
    struct Configuration {
        let initialState: [String: Value]
        let libraries: LoomLibraries
        let layers: LoomHostedLayerFactory
        let onResult: (Value) -> Void
    }

    static func make(
        context: any AccountContextProtocol,
        resellPrice: [CurrencyAmount]?,
        defaultCurrency: CurrencyAmount.Currency,
        gift: StarGift.UniqueGift,
        callback: @escaping (CurrencyAmount) -> Void
    ) -> Configuration {
        let restrictsTrading = StarsHooks.shared.restrictGiftResaleToStars
        let defaultCurrency: CurrencyAmount.Currency = restrictsTrading ? .stars : defaultCurrency
        let existingAmount = resellPrice?.first(where: { $0.currency == defaultCurrency })?.amount.value
        let initialText = existingAmount.map { amount in
            defaultCurrency == .ton ? fragmentGiftPriceInput(amount) : String(amount)
        } ?? ""

        let libraries = LoomLibraries([LoomTelegramLibraries.starGiftSell])
        libraries.implementSource("starGiftSell.floorPrice") { _, _, update in
            let disposable = (context.engine.payments.cachedStarGifts() |> deliverOnMainQueue).start(next: { gifts in
                let floor = gifts?.first(where: { $0.generic?.title == gift.title })?.generic?.availability?.minResaleStars
                update(floor.map { .int(Int($0)) } ?? .null)
            })
            return { disposable.dispose() }
        }
        libraries.implement("starGiftSell.filterTonInput") { args in
            .string(filterTonInput(args.first?.asString ?? ""))
        }
        libraries.implement("starGiftSell.convert") { args in
            let raw = args.first?.asString ?? ""
            let fromCurrency = args.count > 1 ? (args[1].asString ?? "stars") : "stars"
            return .string(convert(raw, fromCurrency: fromCurrency, context: context))
        }
        libraries.implement("starGiftSell.quote") { args in
            let raw = args.first?.asString ?? ""
            let currencyName = args.count > 1 ? (args[1].asString ?? "stars") : "stars"
            return quote(raw, currencyName: currencyName, context: context)
        }
        let layers: LoomHostedLayerFactory = { element in
            switch element.style.image {
            case "starGiftSell:star":
                return GiftStickerHost(account: context.account, file: LocalAnimatedSticker.star_currency_new.file, playPolicy: .loop)
            case "starGiftSell:ton":
                return GiftStickerHost(account: context.account, file: LocalAnimatedSticker.ton_logo.file, playPolicy: .loop)
            default:
                return nil
            }
        }

        return Configuration(
            initialState: [
                "amountText": .string(initialText),
                "currency": .string(defaultCurrency == .ton ? "ton" : "stars"),
                "restrictsTrading": .bool(restrictsTrading),
                "isUpdating": .bool(resellPrice != nil),
            ],
            libraries: libraries,
            layers: layers,
            onResult: { result in
                guard case let .record(fields) = result, let amount = fields["amount"]?.asInt, amount > 0,
                      let name = fields["currency"]?.asString, name == "stars" || (name == "ton" && !restrictsTrading) else { return }
                callback(.init(amount: .init(value: Int64(amount), nanos: 0), currency: name == "ton" ? .ton : .stars))
            }
        )
    }

    static func filterTonInput(_ raw: String) -> String {
        var result = ""
        var fractionalDigits: Int?
        for character in raw {
            if character >= "0" && character <= "9" {
                if let count = fractionalDigits {
                    guard count < 2 else { continue }
                    fractionalDigits = count + 1
                }
                result.append(character)
            } else if (character == "." || character == ",") && fractionalDigits == nil {
                fractionalDigits = 0
                result.append(".")
            }
        }
        return result
    }

    static func convert(_ raw: String, fromCurrency: String, context: any AccountContextProtocol) -> String {
        let usdRate = context.appConfiguration.getGeneralValueDouble("ton_usd_rate", orElse: 3)
        guard usdRate.isFinite, usdRate > 0, let value = Double(raw), value.isFinite, value >= 0 else { return "" }
        if fromCurrency == "ton" {
            let stars = (value * usdRate / 0.013).rounded(.towardZero)
            return Int64(exactly: stars).map { String($0) } ?? ""
        }
        let ton = ((value * 0.013 / usdRate) * 100).rounded() / 100
        return ton.isFinite ? String(ton) : ""
    }

    static func quote(_ raw: String, currencyName: String, context: any AccountContextProtocol) -> Value {
        let currency: CurrencyAmount.Currency = currencyName == "ton" ? .ton : .stars
        let value = Double(raw).flatMap { $0.isFinite ? $0 : nil } ?? 0
        let minResale: Double
        let maxResale: Double
        let usdRate: Double
        switch currency {
        case .stars:
            minResale = context.appConfiguration.getGeneralValueDouble("stars_stargift_resale_amount_min", orElse: 125)
            maxResale = context.appConfiguration.getGeneralValueDouble("stars_stargift_resale_amount_max", orElse: 100000)
            usdRate = context.appConfiguration.getGeneralValueDouble("star_usd_rate", orElse: 0.013)
        case .ton:
            minResale = context.appConfiguration.getGeneralValueDouble("ton_stargift_resale_amount_min", orElse: 1) / 1_000_000_000
            maxResale = context.appConfiguration.getGeneralValueDouble("ton_stargift_resale_amount_max", orElse: 10000) / 1_000_000_000
            usdRate = context.appConfiguration.getGeneralValueDouble("ton_usd_rate", orElse: 3)
        }
        let amount: Int64?
        switch currency {
        case .stars:
            amount = Int64(raw)
        case .ton:
            amount = fragmentGiftPriceNanotons(raw.hasPrefix(".") ? "0" + raw : raw)
        }
        let valid = amount.map { $0 > 0 } == true && value >= minResale && value <= maxResale
        let usdValue = value * usdRate
        let usd = value > 0 && usdValue.isFinite ? "~$\("\(usdValue)".prettyCurrencyNumberUsd)" : ""
        let commission = context.marketComission(currency)
        let projectedAmount = value * commission * (currency == .ton ? 1_000_000_000 : 1)
        let proceedsText: String
        if value > 0, let proceeds = Int64(exactly: projectedAmount.rounded(.towardZero)) {
            let amount = StarsAmount(value: proceeds, nanos: 0)
            proceedsText = CurrencyAmount(amount: amount, currency: currency).fullyFormatted
        } else {
            proceedsText = "\(commission * 100.0)%"
        }
        return .record([
            "amount": valid ? amount.map { .int(Int($0)) } ?? .null : .null,
            "usd": .string(usd),
            "proceeds": .string(proceedsText),
        ])
    }
}
