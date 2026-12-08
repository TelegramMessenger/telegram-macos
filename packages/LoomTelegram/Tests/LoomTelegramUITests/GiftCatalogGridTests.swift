import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class GiftCatalogGridTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    static let source = """
    state catalog = ["ready": false, "gifts": []]
    state filterId = "all"
    func gifts() = sortBy(filter(catalog.gifts, g => g.resale || g.limited || !g.limited), g => g.birthday ? 0 : 1)
    FillScreen(bottom: 10) {
        List(spacing: 0) {
            if catalog.ready {
                Rect().frame(height: 70).fillWidth()
                SectionGap()
                Rect().frame(height: 60).fillWidth()
                SectionGap().frame(height: 10)
                HStack(spacing: 0) { Rect().frame(width: 200, height: 40) }.justify(.center).fillWidth()
                let shown = filterId == "resale" ? filter(gifts(), g => g.resale) : gifts()
                if count(shown) > 0 {
                    SectionGap().frame(height: 10)
                    let tile = 149
                    LazyGrid(columns: 3, spacing: 10, rowSpacing: 10) {
                        for g, i in shown key g.id {
                            let row = slice(shown, floor(i / 3) * 3, floor(i / 3) * 3 + 3)
                            let h = row[0].payment ? (any(row, x => x.starsLine != nil) ? 201 : 178) : 154
                            ZStack(alignment: .topLeading) {
                                Rect().frame(width: tile, height: h).cornerRadius(12).background(.accent)
                                VStack(spacing: 0) { Text("t" + g.id).id("t" + g.id) }.frame(width: tile, height: h)
                            }.frame(width: tile, height: h).transition("bounce").id("c" + g.id)
                        }
                    }.frame(width: tile * 3 + 20).margin(leading: 16)
                    SectionGap().frame(height: 10)
                }
            }
        }
    }.id("scroll")
    """

    static func log(_ s: @autoclosure () -> String) { if ProcessInfo.processInfo.environment["GIFT_LOG"] != nil { print(s()) } }

    static let header: CGFloat = 70 + 20 + 60 + 10 + 40 + 10

    struct Gift { var id: Int; var payment: Bool; var stars: Bool; var resale: Bool; var balance: Int }

    static func gifts(_ n: Int, balance: Int = 0) -> [Gift] {
        (0..<n).map { Gift(id: $0, payment: ProcessInfo.processInfo.environment["GIFT_TALL"] != nil ? $0 < 30 : $0 % 11 != 0, stars: ProcessInfo.processInfo.environment["GIFT_TALL"] != nil ? $0 < 30 : $0 % 5 == 0, resale: $0 % 35 == 0, balance: balance) }
    }

    static func value(_ list: [Gift], balance: Int = 0) -> Value {
        .record(["ready": .bool(true), "balance": .int(balance), "gifts": .list(list.map { g in
            .record(["id": .string("\(g.id)"), "payment": .bool(g.payment), "starsLine": g.stars ? .string("s") : .null, "resale": .bool(g.resale), "limited": .bool(g.id % 3 == 0), "birthday": .bool(false), "price": .int(g.balance)])
        })])
    }

    private func makeView(width: CGFloat = 500, height: CGFloat = 760) throws -> LoomView {
        let doc = try LoomCompiler.compile(Self.source, prelude: LoomPrelude.telegram)
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let view = LoomView(document: try Document(data: doc.encoded()), context: context, frame: NSRect(x: 0, y: 0, width: width, height: height))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    func testEveryVisibleCatalogCardIsDrawn() throws { try run(native: false) }
    func testEveryVisibleCatalogCardIsDrawnNative() throws { try run(native: true) }

    private func run(native: Bool) throws {
        let view = try makeView()
        if native {
            view.hostedViewsFollowScroll = true
            view.setScrollInsets(top: 50, bottom: 20)
            view.updateNow()
        }
        var list = Self.gifts(140)
        var shown = list
        view.runtime.set("catalog", Self.value(list))
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        func move(_ dy: CGFloat) {
            view.scroll(scroll, by: dy)
            if native { view.updateNow() }
        }
        let root = view.layer!
        if native {
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
            view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: cg)), at: CGPoint(x: 100, y: 300))
        }
        func attached(_ l: CALayer) -> Bool {
            var c: CALayer? = l
            while let x = c {
                if x === root { return true }
                if x.isHidden || x.opacity == 0 { return false }
                c = x.superlayer
            }
            return false
        }
        func rowHeight(_ r: Int) -> CGFloat {
            let row = shown[(r * 3)..<min(shown.count, r * 3 + 3)]
            return row.first!.payment ? (row.contains { $0.stars } ? 201 : 178) : 154
        }
        var failures = 0
        var balance = 0
        func grid() -> Element? {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.isLazyGrid { found = e } else { e.children.forEach(visit) } } }
            visit(view.runtime.root)
            return found
        }
        func check(_ step: String) {
            let top = scroll.scrollOffset.y
            if let g = grid(), ProcessInfo.processInfo.environment["GIFT_LOG"] != nil {
                print("GIFT \(step) top \(top) content \(scroll.contentSize.height) rows \(g.rowCount) rendered \(g.renderedRange) created \(g.createdRange) gridY \(g.frame.minY) off114 \(g.rowOffsets.count > 114 ? g.rowOffsets[114] : -1) model114 \(Self.header + 10)")
            }
            var frames: [CGRect] = []
            for g in shown {
                if let l = view.element(id: "c\(g.id)")?.renderObject as? LoomLayer, attached(l), view.element(id: "t\(g.id)")?.renderObject != nil {
                    frames.append(l.convert(l.bounds, to: root))
                }
            }
            if let gr = grid(), gr.rowOffsets.count == shown.count {
                let gridTop = Self.header + 10 - top
                let gridBottom = gridTop + gr.totalHeight
                if ProcessInfo.processInfo.environment["GIFT_LOG"] != nil { print("COVER \(step) gridTop \(gridTop) frames \(frames.count) \(frames.prefix(4).map { "\($0.minX),\($0.minY),\($0.height)" })") }
                for col in 0..<3 {
                    let x = 16 + CGFloat(col) * 159 + 75
                    var miss: CGFloat = 0
                    var y = max(0, gridTop)
                    let lastRowStart = Self.header + 10 + gr.rowOffsets[((shown.count - 1) / 3) * 3] - top
                    let colEnd = col < shown.count - ((shown.count - 1) / 3) * 3 ? min(760, gridBottom) : min(760, lastRowStart - 10)
                    while y < colEnd {
                        if frames.contains(where: { $0.contains(CGPoint(x: x, y: y)) || $0.contains(CGPoint(x: x, y: 760 - y)) }) { miss = 0 } else { miss += 2 }
                        if miss > 14 {
                            failures += 1
                            if failures <= 12 { XCTFail("\(step) (top \(top)): column \(col) is empty at y \(y) on screen; \(frames.count) cards drawn, first \(frames.first.map { "\($0)" } ?? "-")") }
                            break
                        }
                        y += 2
                    }
                }
            }
            guard let gr = grid(), gr.rowOffsets.count == shown.count else { XCTFail("\(step): no grid offsets"); return }
            for r in 0..<((shown.count + 2) / 3) {
                let h = rowHeight(r)
                let y = Self.header + 10 + gr.rowOffsets[r * 3]
                guard y + h > top + 1, y < top + 760 - 1 else { continue }
                for g in shown[(r * 3)..<min(shown.count, r * 3 + 3)] {
                    var problems: [String] = []
                    if let l = view.element(id: "c\(g.id)")?.renderObject as? LoomLayer {
                        if !attached(l) { problems.append("not attached") }
                    } else { problems.append("no layer") }
                    if view.element(id: "t\(g.id)")?.renderObject == nil { problems.append("text not drawn") }
                    if !problems.isEmpty {
                        failures += 1
                        if failures <= 12 { XCTFail("\(step) (top \(top)): card \(g.id) row \(r) \(problems.joined(separator: ", "))") }
                    }
                }
            }
        }
        func update() {
            balance += 1
            view.runtime.set("catalog", Self.value(list, balance: balance))
            view.updateNow()
        }
        check("open")
        for k in 0..<40 {
            move([12, 40, 90, 140, 180, 140, 90, 40][k % 8])
            check("fling \(k)")
            if k % 5 == 0 { update(); check("update \(k)") }
        }
        for k in 0..<12 {
            move(-[150, 120, 60, 20][k % 4])
            check("reverse \(k)")
            if k % 3 == 0 { update(); check("reverse update \(k)") }
        }
        move(100000)
        check("end")
        update()
        check("end update")
        list = Self.gifts(200)
        shown = list
        update()
        check("more")
        for k in 0..<20 {
            move([160, 120, 60][k % 3])
            check("into more \(k)")
        }
        move(-2500)
        check("jump up")
        view.updateNow()
        check("jump up settled")
        view.runtime.set("filterId", .string("resale"))
        view.updateNow()
        shown = list.filter { $0.resale }
        check("resale")
        XCTAssertLessThanOrEqual(scroll.scrollOffset.y, max(0, scroll.contentSize.height - 760) + 1, "the offset follows the shorter content")
        Self.log("RESALE top \(scroll.scrollOffset.y) content \(scroll.contentSize.height)")
        for k in 0..<20 {
            move([-160, 120, -60, 200][k % 4])
            check("resale \(k)")
        }
        view.runtime.set("filterId", .string("all"))
        view.updateNow()
        shown = list
        check("all")
        for k in 0..<30 {
            move([160, 120, 60][k % 3])
            check("all \(k)")
        }
        XCTAssertEqual(failures, 0, "cards without content")
    }

    final class Scene: LoomNativeControl {
        let view: NSView = {
            let v = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 180))
            v.wantsLayer = true
            v.layer?.backgroundColor = NSColor.yellow.cgColor
            return v
        }()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    final class Sticker: LoomHostedLayer {
        let layer = CALayer()
        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
    }

    static func realCard(_ g: Gift) -> Value {
        let key = "stars.\(g.id)"
        var r: [String: Value] = [
            "id": .string("gift." + key), "key": .string(key), "glass": .bool(true), "tint": .null, "dark": .bool(false),
            "surface": .string("#ffffff"), "backdrop": .string(""), "patternOnly": .bool(false),
            "sticker": .string("giftSticker:\(key).1"), "text": .null, "market": .bool(false), "premiumBorder": .string(""),
            "avatar": .string(""), "invisible": .bool(false), "pinned": .bool(false), "priceBadge": .null, "ton": .null,
            "locked": .bool(false), "toggle": .null, "clip": .bool(true), "label": .string("Gift \(g.id)"), "value": .string(""),
            "payment": .bool(g.payment), "resale": .bool(g.resale), "limited": .bool(g.id % 3 == 0), "birthday": .bool(false),
            "unavailable": .bool(false), "premiumOnly": .bool(false), "auction": .bool(false), "limitReached": .bool(false), "limit": .int(0),
            "price": .record(["glass": .bool(true), "spans": .list([.record(["text": .string("\(100 + g.id)")])]), "ink": .string("#000000"),
                              "effect": .string("giftEffect:\(key).1"), "tint": .string(""), "dark": .bool(false), "width": .double(70), "height": .double(26)]),
            "starsLine": g.stars ? .list([.record(["text": .string("\(g.balance) stars")])]) : .null,
            "ribbon": g.resale || g.id % 3 == 0 ? .record(["outline": .bool(false), "art": .string("giftRibbon:\(key).1"), "text": .string("giftLettering:\(key).1")]) : .null,
        ]
        if !g.payment { r["price"] = .null; r["starsLine"] = .null }
        return .record(r)
    }

    static func realCatalog(_ list: [Gift], balance: Int) -> Value {
        let cards = list.map(realCard)
        return .record([
            "ready": .bool(true), "avatar": .string("peer:1"), "peerName": .string("Alice"), "markdownName": .string("Alice"),
            "user": .bool(true), "channel": .bool(false), "balance": .int(balance), "birthday": .bool(false),
            "rejectsAll": .bool(false), "noUnique": .bool(false), "noLimited": .bool(false), "noUnlimited": .bool(false), "noPremium": .bool(false),
            "gifts": .list(cards), "resale": .list(zip(list, cards).compactMap { $0.resale ? $1 : nil }), "collectibles": .list([]), "products": .list([]),
            "introMarker": "NAME",
        ])
    }

    func testRealGiftingDocument() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.gifting.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implement("gifting.intro") { args in
            .list([.record(["text": .string(args[0].text.replacingOccurrences(of: "NAME", with: args[1].text))])])
        }
        libraries.implementSource("gifting.catalog") { _, _, update in push = update; return {} }
        libraries.implementSource("account.isPremium") { _, _, update in update(.bool(true)); return {} }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: doc, context: context, initialState: ["selfGift": .bool(true)], frame: NSRect(x: 0, y: 0, width: 500, height: 760), media: ProcessInfo.processInfo.environment["GIFT_NOMEDIA"] != nil ? nil : { e, _ in e.style.image == "gifting:scene" ? Scene() : nil }, layers: { e in e.style.image.hasPrefix("giftSticker:") ? Sticker() : nil }, trust: .app)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 760), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.hostedViewsFollowScroll = true
        view.setScrollInsets(top: 50, bottom: 20)
        view.updateNow()
        var list = Self.gifts(Int(ProcessInfo.processInfo.environment["GIFT_N"] ?? "") ?? 140)
        var balance = 0
        push?(Self.realCatalog(list, balance: balance))
        view.updateNow()
        guard let scroll = view.firstScroll() else { return XCTFail("no scroll") }
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
        view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: cg)), at: CGPoint(x: 100, y: 300))
        func move(_ dy: CGFloat) {
            view.scroll(scroll, by: dy)
            view.updateNow()
        }
        let vroot = view.layer!
        func attached(_ l: CALayer) -> Bool {
            var c: CALayer? = l
            while let x = c {
                if x === vroot { return true }
                if x.isHidden || x.opacity == 0 { return false }
                c = x.superlayer
            }
            return false
        }
        func grid() -> Element? {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.isLazyGrid { found = e } else { e.children.forEach(visit) } } }
            visit(view.runtime.root)
            return found
        }
        var failures = 0
        func check(_ step: String) {
            guard let g = grid() else { return XCTFail("\(step): no grid") }
            var drawn: [CGRect] = []
            var cardIds = 0
            var animated = Set<String>()
            for c in list {
                guard let e = view.element(id: "gift.stars.\(c.id)") else { continue }
                cardIds += 1
                if let l = e.renderObject as? LoomLayer, attached(l) {
                    drawn.append(l.convert(l.bounds, to: vroot))
                    var a: CALayer? = l
                    while let x = a, x !== vroot { if let keys = x.animationKeys(), !keys.isEmpty { animated.insert("\(c.id):\(keys)") }; a = x.superlayer }
                }
            }
            let rows = (g.rowCount + 2) / 3
            let viewport = CGRect(x: 0, y: 0, width: 500, height: 760)
            let gridFrame: CGRect? = drawn.isEmpty ? nil : drawn.reduce(drawn[0]) { $0.union($1) }
            if ProcessInfo.processInfo.environment["GIFT_LOG"] != nil {
                print("REAL \(step) offset \(scroll.scrollOffset.y) content \(scroll.contentSize.height) items \(g.rowCount) rows \(rows) rendered \(g.renderedRange) created \(g.createdRange) elements \(cardIds) drawn \(drawn.count) animated \(animated.count) \(animated.sorted().prefix(2)) span \(gridFrame.map { "\($0.minY)...\($0.maxY)" } ?? "-")")
            }
            let visibleDrawn = drawn.filter { $0.intersects(viewport) }
            guard let f = gridFrame else { return }
            let covered = f.intersection(viewport)
            for col in 0..<3 {
                let x = 16 + CGFloat(col) * 159 + 75
                var miss: CGFloat = 0
                var y = covered.minY
                while y < covered.maxY {
                    if visibleDrawn.contains(where: { $0.contains(CGPoint(x: x, y: y)) }) { miss = 0 } else { miss += 2 }
                    if miss > 14 && col == 0 {
                        failures += 1
                        if failures <= 10 { XCTFail("\(step): hole in column \(col) at \(y)") }
                        break
                    }
                    y += 2
                }
            }
            let expected = viewport.intersection(CGRect(x: 0, y: f.minY, width: 500, height: 100000))
            if f.maxY < expected.maxY - 1, g.renderedRange.upperBound < g.rowCount {
                failures += 1
                if failures <= 10 { XCTFail("\(step): drawn cards end at \(f.maxY) but the viewport ends at \(expected.maxY) with rows left (rendered \(g.renderedRange) of \(g.rowCount))") }
            }
        }
        check("open")
        var appearedOnScroll = Set<String>()
        for k in 0..<60 {
            move([12, 40, 90, 140, 180, 140, 90, 40][k % 8])
            check("fling \(k)")
            for c in list {
                if let l = view.element(id: "gift.stars.\(c.id)")?.renderObject as? LoomLayer, l.animation(forKey: "appear") != nil { appearedOnScroll.insert("\(c.id)") }
            }
            if k % 7 == 0 { balance += 1; push?(Self.realCatalog(list, balance: balance)); view.updateNow(); check("update \(k)") }
        }
        for k in 0..<12 {
            move(-[150, 120, 60, 20][k % 4])
            check("reverse \(k)")
        }
        func live() -> Int { var n = 0; for c in list where view.element(id: "gift.stars.\(c.id)") != nil { n += 1 }; return n }
        func drainPrefetch(_ target: LoomView) {
            let deadline = Date().addingTimeInterval(5)
            while target.hasPendingPrefetch && Date() < deadline {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005))
            }
            XCTAssertFalse(target.hasPendingPrefetch)
        }
        let before = live()
        drainPrefetch(view)
        var t = CACurrentMediaTime()
        for k in 0..<20 { balance += 1; push?(Self.realCatalog(list, balance: balance)); view.updateNow(); _ = k }
        t = (CACurrentMediaTime() - t) / 20 * 1000
        Self.log("ELEMENTS before idle \(before) after idle \(live()) rendered \(grid()!.renderedRange) update ms \(t)")
        XCTAssertLessThanOrEqual(live(), 60, "an idle grid keeps only the cards within its keep window")
        XCTAssertEqual(appearedOnScroll, [], "cards realized by a scroll play the insert transition (they pop in from blank)")
        move(100000)
        check("end")
        Self.log("END real offset \(scroll.scrollOffset.y) content \(scroll.contentSize.height) frame \(scroll.frame.height)")
        XCTAssertLessThanOrEqual(scroll.scrollOffset.y, max(0, scroll.contentSize.height - scroll.frame.height) + 1, "end: offset past the content")
        list = Self.gifts(list.count + 60)
        push?(Self.realCatalog(list, balance: balance)); view.updateNow()
        check("more")
        for k in 0..<20 { move([160, 120, 60][k % 3]); check("into more \(k)") }
        move(-3000); check("jump up")
        move(-100000); check("top")
        move(340); check("tabs at the top")
        view.runtime.set("filterId", .string("resale"))
        view.updateNow()
        check("resale tab")
        drainPrefetch(view)
        view.updateNow()
        check("resale tab settled")
        Self.log("RESALE real offset \(scroll.scrollOffset.y) content \(scroll.contentSize.height) frame \(scroll.frame.height)")
        XCTAssertLessThanOrEqual(scroll.scrollOffset.y, max(0, scroll.contentSize.height - scroll.frame.height) + 1, "offset clamped to the shorter content")
        XCTAssertEqual(failures, 0)
    }
}
