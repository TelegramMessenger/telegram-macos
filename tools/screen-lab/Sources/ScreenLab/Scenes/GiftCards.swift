import AppKit
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import InputDataUI
import LocalAnimations
import StarsUI
import TelegramUtils
import LoomCore
import LoomUI
import LoomTelegram
import LoomCompiler

enum GiftCardsScene {
    static func prepare() {
        LabStarsHooks.install()
        LabAccount.open()
        _ = bundle
    }

    static var nextGifts: [ProfileGiftsContext.State.StarGift]?

    static func gift(_ i: Int, pinned: Bool) -> ProfileGiftsContext.State.StarGift {
        let file = LocalAnimatedSticker.gift.file
        let kind: StarGift
        switch i % 3 {
        case 0:
            let palette: [(Int32, Int32)] = [(0x5b9bd5, 0x2e5a87), (0xd59b5b, 0x87552e), (0x6bc46b, 0x2e7a3e)]
            let colors = palette[(i / 3) % palette.count]
            kind = .unique(StarGift.UniqueGift(id: Int64(5000 + i), giftId: 1, title: "Collectible", number: Int32(i + 1), slug: "Collectible-\(i + 1)", owner: .address("lab"), attributes: [
                .model(name: "Model", file: file, rarity: .rare, crafted: false),
                .backdrop(name: "Backdrop", id: Int32(i), innerColor: colors.0, outerColor: colors.1, patternColor: 0x2a5a8a, textColor: 0xffffff, rarity: .rare),
            ], availability: .init(issued: 1, total: 1000), giftAddress: nil, resellAmounts: i % 6 == 0 ? [CurrencyAmount(amount: StarsAmount(value: 1500, nanos: 0), currency: .stars)] : [], resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil))
        default:
            kind = .generic(StarGift.Gift(id: Int64(i + 1), title: nil, file: file, price: Int64(100 * (i + 1)), convertStars: 50, availability: i % 3 == 1 ? .init(remains: 10, total: 500, resale: 0, minResaleStars: nil) : nil, soldOut: nil, flags: [], upgradeStars: nil, releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil))
        }
        return ProfileGiftsContext.State.StarGift(gift: kind, reference: nil, fromPeer: nil, date: Int32(1_700_000_000 + i), text: nil, entities: nil, nameHidden: false, savedToProfile: true, pinnedToTop: pinned, convertStars: 50, canUpgrade: false, canExportDate: nil, upgradeStars: nil, transferStars: nil, canTransferDate: nil, canResaleDate: nil, collectionIds: [], prepaidUpgradeHash: nil, upgradeSeparate: false, dropOriginalDetailsStars: nil, number: kind.unique?.number, isRefunded: false, canCraftAt: nil)
    }

    private static func gifts(_ variant: String, updated: Bool) -> [ProfileGiftsContext.State.StarGift] {
        (0 ..< (Int(variant) ?? 12)).map { gift($0, pinned: updated && $0 == 2) }
    }

    static let bundle: Bundle = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("screen-lab-giftcards-\(getpid())")
        let loom = dir.appendingPathComponent("Loom")
        try! FileManager.default.createDirectory(at: loom, withIntermediateDirectories: true)
        let document = try! LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        try! document.encoded().write(to: loom.appendingPathComponent("lab.giftcards.loomb"))
        return Bundle(url: dir)!
    }()

    static let source = """
    meta widthState = "width"
    import peerMediaGifts
    state width = 0
    state data = ["gifts": []] from peerMediaGifts.state()
    func giftRows(gifts, n) = count(gifts) == 0 ? [] : map(range(floor((count(gifts) + n - 1) / n)), i => slice(gifts, i * n, min(count(gifts), (i + 1) * n)))
    ZStack(alignment: .bottom) {
        let inset = data.liquidGlass ? 20 : 10
        ScrollView {
            SectionGap().frame(height: 8)
            List(spacing: 0) {
                for row, i in giftRows(data.gifts, 3) key i {
                    VStack(spacing: 0) {
                        GiftRow(gifts: row, width: width, perRow: 3, inset: inset)
                        SectionGap().frame(height: 10)
                    }
                }
            }
            SectionGap()
        }.background("background").fillWidth().fillHeight()
    }
    """

    private static func record(_ list: [ProfileGiftsContext.State.StarGift], cards: GiftCardsLoom, context: LabAccountContext) -> Value {
        var keys = Set<String>()
        let items: [Value] = list.enumerated().map { i, gift in
            let key = "\(i)"
            keys.insert(key)
            return cards.record(key: key, input: gift) {
                cards.record(GiftOptionsRowItem.Option.initialize(gift, context: context, profileGrid: true), key: key)
            }
        }
        cards.keep(keys)
        return .record(["gifts": .list(items), "liquidGlass": .bool(System.liquidGlass)])
    }

    static func loom(_ variant: String, scroll: Bool) -> ScreenSide {
        let context = LabAccount.context!
        let cards = GiftCardsLoom(context: context, fallback: nil)
        var push: ((Value) -> Void)?
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("peerMediaGifts.state") { _, _, update in
            push = update
            update(record(gifts(variant, updated: false), cards: cards, context: context))
            return {}
        }
        let controller = LoomScreens.make(.bundled(id: "lab.giftcards", bundle: bundle), environment: LabLoom.environment, account: context, libraries: libraries, layers: cards.layers, images: cards.images, hostTextRegistry: cards.hostTextRegistry)
        if scroll, let screen = controller as? LoomScreenController {
            return ScreenSide(controller: screen, content: screen, update: { [weak screen] in
                guard let view = screen?.loomView else { return }
                var list: Element?
                view.runtime.root.forEachDescendant { if list == nil, $0.kind == .scroll { list = $0 } }
                guard let list else { return }
                for _ in 0 ..< 60 {
                    view.scroll(list, by: 120)
                    view.window?.displayIfNeeded()
                    Measure.finishPass()
                }
                for _ in 0 ..< 6 {
                    view.scroll(list, by: -1200)
                    view.window?.displayIfNeeded()
                    Measure.finishPass()
                }
            })
        }
        return .loom(controller) { _ in
            push?(record(nextGifts ?? gifts(variant, updated: true), cards: cards, context: context))
        }
    }
}
