import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class EmojiPanelSectionScrollTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func item(_ id: String, media: Bool = false) -> Value {
        .record([
            "id": .string(id), "media": .string(media ? "emoji:\(id)" : ""), "label": .string("😀"), "isPremium": .bool(false), "isCustomEmoji": .bool(true),
            "isAnimatedSticker": .bool(false), "isBundle": .bool(false), "locked": .bool(false), "selected": .string(""),
            "order": .null, "placeholder": .bool(false), "collectible": .bool(false),
        ])
    }

    private func pack(_ n: Int, media: Bool = false, count: Int = 24) -> Value {
        .record([
            "id": .string("pack_\(n)"), "kind": .string("animatedBlock"), "packId": .string("\(n)"), "revealId": .string(""),
            "title": .string("Pack \(n)"), "groupEmojiPack": .bool(false), "lockedHeader": .bool(false), "actionKind": .string(""),
            "isBig": .bool(false), "isRecent": .bool(false), "isCollectibles": .bool(false), "collapsible": .bool(false),
            "isStatusCap": .bool(false), "collapseRows": .int(0), "totalCount": .int(count),
            "items": .list((0..<count).map { item("\(n)_\($0)", media: media) }),
        ])
    }

    private func tab(_ n: Int) -> Value {
        .record(["id": .string("\(n)"), "title": .string("Pack \(n)"), "media": .string(""), "badge": .string(""), "archive": .bool(false)])
    }

    private func screen(packs: Int, itemsPerPack: Int = 24, hosted: LoomHostedLayerFactory? = nil, panel: Bool = false) throws -> LoomView {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.emojies.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var sections: [Value] = [.record(["id": .string("seg_1"), "kind": .string("stickyHeader"), "segmentId": .int(1), "clearable": .bool(false)])]
        sections += (1...packs).map { pack($0, media: hosted != nil, count: itemsPerPack) }
        let state: Value = .record([
            "ready": .bool(true), "mode": .string("emoji"), "isPremium": .bool(true), "userIsPremium": .bool(true), "isSelfChat": .bool(false),
            "ignorePremium": .bool(false), "isTransparent": .bool(false), "isGlass": .bool(false), "showsGlassSurface": .bool(false),
            "usesMenuPanel": .bool(false), "blackChrome": .bool(false), "isFocusSearch": .bool(false), "canDrag": .bool(false),
            "canSendLarge": .bool(false), "debugFocusFilter": .bool(false), "bottomInset": .double(0),
            "searchActive": .bool(false), "searchLoading": .bool(false), "hasMoreSearch": .bool(false), "categories": .list([]),
            "hasRecentTab": .bool(true), "hasSegmentsTab": .bool(true),
            "recentTabIcon": .string(""), "recentTabActiveIcon": .string(""),
            "segments": .list([.record(["id": .int(1), "icon": .string(""), "activeIcon": .string("")])]),
            "installedTabs": .list((1...packs).map(tab)), "featuredTabs": .list([]),
            "sections": .list(sections),
        ])
        libraries.implementSource("emojies.state") { _, _, update in update(state); return {} }
        libraries.implementSource("emojies.visibleSection") { _, _, update in update(.record(["tabId": .string(""), "segmentId": .int(0)])); return {} }
        libraries.implementSource("motion.reduced") { _, _, update in update(.bool(true)); return {} }
        libraries.implement("emojies.mediaTime") { _ in .double(0) }
        libraries.implement("emojies.duration") { _ in .string("") }
        libraries.implement("emojies.skinVariants") { _ in .list([]) }
        libraries.implement("emojies.isControlClick") { _ in .bool(false) }
        for a in LoomTelegramLibraries.emojies.functions.filter({ $0.kind == .action }).map(\.name) {
            libraries.implementAction(a) { _, _ in }
        }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        var c = LoomUIContext(theme: .light, localize: { $0 })
        c.libraries = libraries
        let view = LoomView(document: try Document(data: compiled.encoded()), context: c, frame: NSRect(x: 0, y: 0, width: 350, height: 420), trust: .app)
        view.hostedLayers = hosted
        let window = panel
            ? NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            : NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private final class EmojiFetchProbe: LoomHostedLayer {
        let layer = CALayer()
        private(set) weak var view: NSView?
        private(set) var fetching = false

        func hosted(in view: NSView?) { self.view = view }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            guard size.width > 0, size.height > 0, view != nil else { return }
            fetching = true
        }
    }

    func testLargePackRealisesVisibleLinesAndPrefetchesAcrossAJumpAndReversal() throws {
        let count = 803
        let view = try screen(packs: 1, itemsPerPack: count, hosted: { _ in EmojiFetchProbe() })
        let scroll = try verticalScroll(view)
        let first = try XCTUnwrap(within(scroll, "a.pack_1.1_0"))
        let origin = view.absoluteFrame(first).minY - view.absoluteFrame(scroll).minY + scroll.scrollOffset.y
        XCTAssertNil(within(scroll, "a.pack_1.1_802"))
        for line in [64, 20, 100] {
            view.scroll(scroll, toOffset: origin + CGFloat(line * 34), animated: false)
            let top = scroll.scrollOffset.y - origin
            let firstLine = max(0, Int(floor(top / 34)) - 1)
            let lastLine = min((count - 1) / 8, Int(ceil((top + scroll.frame.height) / 34)))
            for row in firstLine...lastLine {
                for index in (row * 8)..<min(count, (row + 1) * 8) {
                    let cell = try XCTUnwrap(within(scroll, "a.pack_1.1_\(index)"))
                    let frame = view.absoluteFrame(cell)
                    XCTAssertEqual(frame.minX - view.absoluteFrame(scroll).minX, CGFloat(10 + index % 8 * 40))
                    XCTAssertEqual(frame.minY - view.absoluteFrame(scroll).minY + scroll.scrollOffset.y, origin + CGFloat(row * 34))
                    var media: Element?
                    cell.forEachDescendant { if $0.kind == .media { media = $0 } }
                    let slot = try XCTUnwrap(media?.renderObject as? CALayer)
                    XCTAssertFalse(slot.sublayers?.isEmpty ?? true)
                }
            }
        }
    }

    func testEvictedPackLinesReleaseTheirHostedLayersAfterRepeatedFlings() throws {
        let layers = NSHashTable<CALayer>.weakObjects()
        let view = try screen(packs: 12, itemsPerPack: 100, hosted: { _ in
            let probe = EmojiFetchProbe()
            layers.add(probe.layer)
            return probe
        })
        view.lazyMargin = 0.5
        view.lazyGridKeep = 0.5
        view.prefetchBudget = 1
        let scroll = try verticalScroll(view)
        for target in [3000, 0, 3000, 0] {
            for _ in 0..<40 {
                let distance = CGFloat(target) - scroll.scrollOffset.y
                if abs(distance) < 1 { break }
                view.scroll(scroll, by: min(110, max(-110, distance)))
                RunLoop.main.run(until: Date().addingTimeInterval(0.002))
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        }
        var slots = Set<ObjectIdentifier>()
        view.runtime.root.forEachDescendant {
            if $0.kind == .media, let slot = $0.renderObject as? CALayer { slots.insert(ObjectIdentifier(slot)) }
        }
        let attached = layers.allObjects.filter { layer in
            var parent = layer.superlayer
            while let ancestor = parent {
                if ancestor === view.layer { return true }
                parent = ancestor.superlayer
            }
            return false
        }
        XCTAssertFalse(attached.isEmpty)
        let attachedSlots = attached.compactMap(\.superlayer).map(ObjectIdentifier.init)
        XCTAssertTrue(Set(attachedSlots).isSubset(of: slots))
    }

    func testRealisedCustomEmojiCellsInANonKeyPanelFetchUntilTheyLeave() throws {
        var made: [String: Int] = [:]
        var probes: [String: EmojiFetchProbe] = [:]
        let view = try screen(packs: 40, hosted: { element in
            let key = element.style.image
            guard key.hasPrefix("emoji:") else { return nil }
            made[key, default: 0] += 1
            let probe = EmojiFetchProbe()
            probes[key] = probe
            return probe
        }, panel: true)
        let window = try XCTUnwrap(view.window)
        XCTAssertFalse(window.canBecomeKey)
        XCTAssertFalse(window.isKeyWindow)
        let first = (0..<24).map { "emoji:1_\($0)" }
        for key in first {
            let probe = try XCTUnwrap(probes[key], "\(key): a realised custom emoji cell hosts its media layer")
            XCTAssertTrue(probe.view === view, "\(key) is hosted in the panel's view")
            XCTAssertTrue(probe.fetching, "\(key) asks for its file as soon as it is realised, without waiting for a key window")
        }
        weak let firstProbe = probes["emoji:1_0"]
        let end = Date().addingTimeInterval(1.0)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        view.updateNow()
        for key in first {
            XCTAssertEqual(made[key], 1, "\(key) keeps its media layer (and its fetch) through idle passes instead of being recreated")
            XCTAssertNotNil(probes[key]?.layer.superlayer, "\(key) is still hosted")
        }
        let scroll = try verticalScroll(view)
        let far = try XCTUnwrap(view.contentOffset(of: "pack_35", in: scroll))
        view.scroll(scroll, toOffset: far, animated: false)
        view.updateNow()
        let settle = Date().addingTimeInterval(1.0)
        while Date() < settle { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        view.updateNow()
        XCTAssertNil(probes["emoji:1_0"]?.layer.superlayer, "a cell scrolled far away gives its media layer up")
        probes.removeAll()
        XCTAssertNil(firstProbe, "the far cell's media layer is released, so its fetch is cancelled")
        XCTAssertTrue(made.keys.contains { $0.hasPrefix("emoji:35_") }, "the cells scrolled to are realised and fetch")
    }

    func testLoomHostedStickerLayersThatFetchWhileVisibleAreMadeVisible() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let files = try XCTUnwrap(FileManager.default.enumerator(at: packages, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))
        var checked = 0
        for case let url as URL in files where url.lastPathComponent.hasSuffix("LoomLibrary.swift") {
            let source = try String(contentsOf: url, encoding: .utf8)
            guard source.contains("fetchMode: .whileVisible") || source.contains("? .whileVisible") else { continue }
            checked += 1
            XCTAssertTrue(source.contains(".isVisibleForFetching = true"), "\(url.lastPathComponent): a hosted InlineStickerItemLayer with fetchMode .whileVisible never downloads its file unless the host sets isVisibleForFetching")
        }
        XCTAssertGreaterThan(checked, 0)
    }

    private func verticalScroll(_ view: LoomView) throws -> Element {
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertEqual(scroll.kind, .scroll)
        return scroll
    }

    private func within(_ scroll: Element, _ id: String) -> Element? {
        func find(_ e: Element) -> Element? {
            for c in e.children {
                if c.style.id == id { return c }
                if let d = find(c) { return d }
            }
            return nil
        }
        return find(scroll)
    }

    func testPackTabIdsShadowTheirSectionIds() throws {
        let view = try screen(packs: 120)
        let scroll = try verticalScroll(view)
        let tab = try XCTUnwrap(view.element(id: "pack_100"))
        XCTAssertNil(within(scroll, "pack_100"), "the far section is not realised")
        var p = tab.layoutParent
        while let x = p, !x.kind.isScroll { p = x.layoutParent }
        XCTAssertEqual(p?.kind, .hscroll, "element(id:) finds the tab strip button, not the section")
    }

    func testScrollingToAFarUnrealisedPackSectionPutsItsHeaderAtTheTop() throws {
        let view = try screen(packs: 120)
        let scroll = try verticalScroll(view)
        for id in ["pack_100", "pack_3", "pack_60", "seg_1"] {
            let y = try XCTUnwrap(view.contentOffset(of: id, in: scroll), id)
            view.scroll(scroll, toOffset: y, animated: false)
            view.updateNow()
            let row = try XCTUnwrap(within(scroll, id), id)
            XCTAssertEqual(view.absoluteFrame(row).minY - view.absoluteFrame(scroll).minY, 0, accuracy: 0.5, id)
        }
        XCTAssertGreaterThan(try XCTUnwrap(view.contentOffset(of: "pack_100", in: scroll)), 5000)
        XCTAssertNil(view.contentOffset(of: "missing", in: scroll))
    }

    func testAnimatedScrollToAFarPackSectionLandsOnItsHeader() throws {
        let view = try screen(packs: 120)
        let scroll = try verticalScroll(view)
        let y = try XCTUnwrap(view.contentOffset(of: "pack_90", in: scroll))
        view.scroll(scroll, toOffset: y, animated: true)
        let end = Date().addingTimeInterval(0.8)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        view.updateNow()
        XCTAssertGreaterThan(scroll.scrollOffset.y, 3000)
        let row = try XCTUnwrap(within(scroll, "pack_90"))
        XCTAssertEqual(view.absoluteFrame(row).minY - view.absoluteFrame(scroll).minY, 0, accuracy: 0.5)
    }

    func testLatestPackHeaderRevealSurvivesAStagedSectionUpdate() throws {
        let view = try screen(packs: 120, panel: true)
        let scroll = try verticalScroll(view)
        view.revealMinimalWhenReady(id: "packHeader.30", edge: "top")
        let placed = expectation(description: "last pack header placed")
        view.revealMinimalWhenReady(id: "packHeader.90", edge: "top", placementCompletion: { placed.fulfill() })
        wait(for: [placed], timeout: 2)
        XCTAssertEqual(view.scrollPosition()?.key, .string("pack_90"))

        guard case var .record(data)? = view.runtime.value(of: "data"),
              case var .list(sections)? = data["sections"] else {
            return XCTFail("Missing emoji panel sections")
        }
        for sectionIndex in [4, 24, 65, 90] {
            sections[sectionIndex] = pack(sectionIndex, count: 88)
        }
        data["sections"] = .list(sections)
        view.runtime.set("data", .record(data))
        view.updateNow()
        XCTAssertEqual(view.scrollPosition()?.key, .string("pack_90"))
        let header = try XCTUnwrap(within(scroll, "packHeader.90"))
        XCTAssertEqual(view.absoluteFrame(header).minY, view.absoluteFrame(scroll).minY, accuracy: 5)
    }

    func testIdlePrefetchSettlesWhileARevealStartsFarAway() throws {
        let view = try screen(packs: 120)
        let scroll = try verticalScroll(view)
        func spin(_ seconds: Double) { let end = Date().addingTimeInterval(seconds); while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } }
        let far = try XCTUnwrap(view.contentOffset(of: "pack_100", in: scroll))
        view.scroll(scroll, toOffset: far, animated: false)
        view.updateNow()
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        layer.revealFrom = CGPoint(x: 0, y: 0)
        spin(1.0)
        let settled = view.metrics.idlePasses
        spin(0.5)
        XCTAssertEqual(view.metrics.idlePasses, settled, "idle prefetch thrashes between the reveal window and the keep window")
        XCTAssertNil(layer.revealFrom, "a reveal origin without a reveal animation in flight is dropped")
    }

    func testIdlePrefetchSettlesWhileANavigationTrailReachesFarAway() throws {
        let view = try screen(packs: 120)
        let scroll = try verticalScroll(view)
        func spin(_ seconds: Double) { let end = Date().addingTimeInterval(seconds); while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } }
        let far = try XCTUnwrap(view.contentOffset(of: "pack_100", in: scroll))
        view.scroll(scroll, toOffset: far, animated: false)
        view.updateNow()
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        layer.extendTrail(0, far, until: layer.localTime + 30)
        spin(1.5)
        let settled = view.metrics.idlePasses
        spin(0.5)
        XCTAssertNotNil(layer.activeTrail)
        XCTAssertEqual(view.metrics.idlePasses, settled, "idle prefetch thrashes between the trail window and the keep window")
    }

    func testIdlePrefetchSettlesAfterScrollingTheEmojiPanel() throws {
        let view = try screen(packs: 120)
        let scroll = try verticalScroll(view)
        func spin(_ seconds: Double) { let end = Date().addingTimeInterval(seconds); while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } }
        for _ in 0..<60 {
            view.scroll(scroll, by: 180)
            view.updateNow()
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        spin(1.5)
        let settled = view.metrics.idlePasses
        spin(0.5)
        XCTAssertEqual(view.metrics.idlePasses, settled, "idle prefetch keeps running after the scroll stopped")
        for _ in 0..<30 {
            view.scroll(scroll, by: -240)
            view.updateNow()
        }
        spin(1.5)
        let settledUp = view.metrics.idlePasses
        spin(0.5)
        XCTAssertEqual(view.metrics.idlePasses, settledUp, "idle prefetch keeps running after scrolling back")
    }

    private func stickerScreen(packs: Int) throws -> LoomView {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.stickers.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let installed: [Value] = (1...packs).map { n in
            .record(["packId": .string("\(n)"), "title": .string("Pack \(n)"),
                     "items": .list((0..<10).map { .record(["id": .string("\(n)_\($0)"), "media": .string(""), "premium": .bool(false), "set": .bool(false)]) })])
        }
        libraries.implementSource("stickerPanel.packs") { _, _, update in
            update(.record(["installed": .list(installed), "savedIds": [], "favLimit": 5, "favPremiumLimit": 10]))
            return {}
        }
        libraries.implementSource("stickerPanel.featured") { _, _, update in update(["count": 0, "loaded": true, "unread": false]); return {} }
        libraries.implementSource("stickerPanel.categories") { _, _, update in update(.list([])); return {} }
        libraries.implementSource("stickerPanel.chat") { _, _, update in update(["restriction": ""]); return {} }
        libraries.implementSource("stickerPanel.released") { _, _, update in update(.bool(false)); return {} }
        libraries.implementSource("stickerPanel.topSection") { _, _, update in update(.string("")); return {} }
        libraries.implementSource("account.isPremium") { _, _, update in update(.bool(true)); return {} }
        libraries.implement("stickerPanel.rows") { args in
            var rows: [Value] = []
            for case let .record(group) in args[0].asList ?? [] {
                guard let header = group["header"], case let .record(fields) = header, let id = fields["id"]?.text else { continue }
                rows.append(["id": .string("h." + id), "height": group["height"] ?? .null, "section": header])
                rows.append(["id": .string("l." + id + ".0"), "height": args[2], "section": header, "cells": []])
                rows.append(["id": .string("l." + id + ".1"), "height": args[2], "section": header, "cells": []])
            }
            return .list(rows)
        }
        for a in LoomTelegramLibraries.stickerPanel.functions.filter({ $0.kind == .action }).map(\.name) {
            libraries.implementAction(a) { _, _ in }
        }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        var c = LoomUIContext(theme: .light, localize: { $0 })
        c.libraries = libraries
        let view = LoomView(document: try Document(data: compiled.encoded()), context: c, frame: NSRect(x: 0, y: 0, width: 350, height: 420), trust: .app)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    func testStickerPanelScrollsToAFarUnrealisedPackSection() throws {
        let view = try stickerScreen(packs: 120)
        let scroll = try verticalScroll(view)
        XCTAssertNil(within(scroll, "h.pack.100"))
        let y = try XCTUnwrap(view.contentOffset(of: "h.pack.100", in: scroll))
        XCTAssertGreaterThan(y, 5000)
        view.scroll(scroll, toOffset: y, animated: true)
        let end = Date().addingTimeInterval(0.8)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        view.updateNow()
        XCTAssertGreaterThan(scroll.scrollOffset.y, 5000)
        let row = try XCTUnwrap(within(scroll, "h.pack.100"))
        XCTAssertEqual(view.absoluteFrame(row).minY - view.absoluteFrame(scroll).minY, 0, accuracy: 0.5)
    }

    func testPackTabsStripScrollsHorizontallyOnTrackpadAndIgnoresVerticalScroll() throws {
        let view = try screen(packs: 25, itemsPerPack: 8)
        var strips: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .hscroll { strips.append($0) } }
        let strip = try XCTUnwrap(strips.first)
        XCTAssertTrue(strip.style.stripWheel)
        let rect = view.absoluteFrame(strip)
        let point = CGPoint(x: rect.midX, y: rect.midY)

        func wheel(dy: Int32 = 0, dx: Int32 = 0, phase: Int64 = 0) -> NSEvent {
            let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            return NSEvent(cgEvent: cg)!
        }

        view.scrollWheel(with: wheel(dy: -40), at: point)
        XCTAssertEqual(strip.scrollOffset.x, 0)
        view.scrollWheel(with: wheel(dy: -5, dx: -60), at: point)
        XCTAssertEqual(strip.scrollOffset.x, 60)
    }
}
