import AppKit
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import InputDataUI
import StarsUI
import LoomCore
import LoomUI
import LoomTelegram
import LoomCompiler

enum GiftGridScene {
    static func make(_ name: String, scroll: Bool) -> ScreenScene {
        return ScreenScene(
            name: name,
            summary: "E-218 profile gift cards as a LazyGrid of GiftCard cells (loom column) vs the chunked-List Loom grid of giftcards (legacy column); " + (scroll ? "update = scroll down 60 steps of 120 pt and back in 6 steps" : "update = the first gift is deleted, every following card moves one slot"),
            variants: scroll ? ["60", "240"] : ["12", "60"],
            windowSize: NSMakeSize(600, 900),
            legacy: { loom($0, source: GiftCardsScene.source, id: "lab.giftcards", scroll: scroll) },
            loom: { loom($0, source: gridSource, id: "lab.giftgrid", scroll: scroll) },
            prepare: GiftCardsScene.prepare
        )
    }

    static let scenes = [
        make("giftgrid", scroll: false),
        make("giftgridscroll", scroll: true),
    ]

    static let gridSource = """
    meta widthState = "width"
    import peerMediaGifts
    state width = 0
    state data = ["gifts": []] from peerMediaGifts.state()
    ZStack(alignment: .bottom) {
        let inset = data.liquidGlass ? 20 : 10
        let tile = max(0, floor((width - inset * 2 - 20) / 3))
        ScrollView {
            SectionGap().frame(height: 8)
            LazyGrid(columns: 3, spacing: 10, rowSpacing: 10) {
                for g in data.gifts key g.id {
                    GiftCard(g: g, width: tile, height: g.height).transition("bounce")
                }
            }.frame(width: tile * 3 + 20).margin(leading: inset)
            SectionGap().frame(height: 10)
            SectionGap()
        }.background("background").fillWidth().fillHeight()
    }
    """

    private static func indices(_ variant: String, updated: Bool) -> [Int] {
        Array((updated ? 1 : 0) ..< (Int(variant) ?? 12))
    }

    private static func list(_ variant: String, updated: Bool) -> [(Int, ProfileGiftsContext.State.StarGift)] {
        indices(variant, updated: updated).map { ($0, GiftCardsScene.gift($0, pinned: false)) }
    }

    private static var bundles: [String: Bundle] = [:]

    private static func bundle(_ id: String, _ source: String) -> Bundle {
        if let b = bundles[id] { return b }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("screen-lab-\(id)-\(getpid())")
        let loom = dir.appendingPathComponent("Loom")
        try! FileManager.default.createDirectory(at: loom, withIntermediateDirectories: true)
        let document = try! LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        try! document.encoded().write(to: loom.appendingPathComponent("\(id).loomb"))
        let b = Bundle(url: dir)!
        bundles[id] = b
        return b
    }

    private static func record(_ list: [(Int, ProfileGiftsContext.State.StarGift)], cards: GiftCardsLoom, context: LabAccountContext) -> Value {
        var keys = Set<String>()
        let items: [Value] = list.map { i, gift in
            let key = "\(i)"
            keys.insert(key)
            return cards.record(key: key, input: gift) {
                cards.record(GiftOptionsRowItem.Option.initialize(gift, context: context, profileGrid: true), key: key)
            }
        }
        cards.keep(keys)
        return .record(["gifts": .list(items), "liquidGlass": .bool(System.liquidGlass)])
    }

    private static func loom(_ variant: String, source: String, id: String, scroll: Bool) -> ScreenSide {
        let context = LabAccount.context!
        let cards = GiftCardsLoom(context: context, fallback: nil)
        var push: ((Value) -> Void)?
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("peerMediaGifts.state") { _, _, update in
            push = update
            update(record(list(variant, updated: false), cards: cards, context: context))
            return {}
        }
        let controller = LoomScreens.make(.bundled(id: id, bundle: bundle(id, source)), environment: LabLoom.environment, account: context, libraries: libraries, layers: cards.layers, images: cards.images, hostTextRegistry: cards.hostTextRegistry)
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
            push?(record(list(variant, updated: true), cards: cards, context: context))
        }
    }
}
