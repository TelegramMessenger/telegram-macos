import AppKit
import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI
import XCTest

final class TabBarFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Ignore invalid selection, open a different page, recover when the selected page is not loaded, ignore a redundant selection",
        "Size the capsule and the bottom fade to the pane, cap width, and floor centering to backing pixels",
        "Hide the fade when minimized or empty, restore it on show or insertion, preserve capsule identity",
        "Keep the native tab group for click, repeat-click scroll-to-top, press-drag-release, hold-and-reorder, menus, tooltips, badges and glass",
        "Keep native child navigation, lifecycles, focus reset, crossfades, and content insets",
        "Long-hover tab menus (Read All, fast settings) show through ui.menu; a pick or a hover runs the legacy item by id",
        "The Loom capsule keeps the glass when there are no tabs and drops it, with the fade, while the tab bar is hidden",
        "Tab icons sit where TabBarView's center() put them: rounded half-free offsets, negative when the icon is wider than the item",
        "The selection pill lies on the capsule glass under the tab items, which carry their own layers for the group's transforms",
        "Clicks, repeat clicks, reorders and hovers name tabs by key, so a document that hides or reorders tabs still reaches the right page",
    ]

    private func bundledSource() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/main.tabbar.loom")
        return try String(contentsOf: file, encoding: .utf8)
    }

    private func withoutContacts() throws -> String {
        let source = try bundledSource()
        let shown = "func shownTabs(items) = items"
        XCTAssertTrue(source.contains(shown))
        return source.replacingOccurrences(of: shown, with: "func shownTabs(items) = filter(items, tab => tab.id != \"contacts\")")
    }

    private func document(source custom: String? = nil, onSelect: @escaping ([Value]) -> Void = { _ in }, onAction: @escaping (String, [Value]) -> Void = { _, _ in }) throws -> (Document, LoomLibraries) {
        let source = try custom ?? bundledSource()
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("mainTabBar.select") { args, _ in onSelect(args) }
        for name in ["ui.menu", "mainTabBar.menuPick", "mainTabBar.menuHover", "mainTabBar.selectKey"] {
            libraries.implementAction(name) { args, _ in onAction(name, args) }
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        return (try Document(data: document.encoded()), libraries)
    }

    private func runtime(source: String? = nil, onSelect: @escaping ([Value]) -> Void = { _ in }, onAction: @escaping (String, [Value]) -> Void = { _, _ in }) throws -> LoomRuntime {
        let (document, libraries) = try document(source: source, onSelect: onSelect, onAction: onAction)
        return LoomRuntime(document: document, libraries: libraries, trust: .app)
    }

    private func tab(_ key: String, icon: String = "image", width: Double = 30, height: Double = 30) -> Value {
        var fields: [String: Value] = ["key": .string(key), "id": .string(key), "title": .string(key),
                                        "unreadCount": .int(0), "globalBadge": .bool(false)]
        switch icon {
        case "lottie":
            fields["lottie"] = .string("lottie." + key)
        case "avatar":
            fields["avatar"] = .string("avatar." + key)
        default:
            fields["image"] = .string("normal." + key)
            fields["selectedImage"] = .string("selected." + key)
            fields["iconWidth"] = .double(width)
            fields["iconHeight"] = .double(height)
        }
        return .record(fields)
    }

    private func pushTabs(_ handle: ([Value]) -> Bool, _ tabs: [Value], selected: Int = 0, reorder: Bool = true, hidden: Bool = false) {
        XCTAssertTrue(handle([.list(tabs), .int(selected), .bool(reorder), .bool(hidden), .double(2)]))
    }

    private func icon(in item: Element) -> Element? {
        if item.kind == .media || item.kind == .image { return item }
        return item.children.lazy.compactMap { self.icon(in: $0) }.first
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func layout(_ runtime: LoomRuntime, _ size: CGSize, hidden: Bool = false, empty: Bool = false, scale: CGFloat = 2) {
        XCTAssertTrue(runtime.handle("layout", [.double(Double(size.width)), .double(Double(size.height)), .bool(hidden), .int(empty ? 0 : 1)]))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = scale
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
    }

    func testOlderTabBarOverridesKeepTheirStateContract() throws {
        let (override, _) = try document(source: """
            state viewport = ["width": 0, "height": 0, "hidden": false, "empty": true]
            state loomCapsule = false
            state tabs = []
            state scale = 2
            state group = ["selected": 0, "reorder": false, "hidden": false]
            state preview = -1
            Spacer()
            """)
        let (bundled, _) = try document()
        XCTAssertNil(LoomScreenResolver.contractViolation(override, against: bundled))
    }

    func testProgrammaticSelectionValidatesAndRepairsMissingCurrentPage() throws {
        var calls: [[Value]] = []
        let runtime = try runtime { calls.append($0) }
        for (index, count, selected, currentMatches) in [(-1, 4, 0, false), (4, 4, 0, false), (0, 0, 0, false), (2, 4, 2, true)] {
            XCTAssertTrue(runtime.handle("select", [.int(index), .int(count), .int(selected), .bool(currentMatches)]))
        }
        XCTAssertTrue(calls.isEmpty, legacyBehaviors[0])
        XCTAssertTrue(runtime.handle("select", [.int(2), .int(4), .int(0), .bool(false)]))
        XCTAssertTrue(runtime.handle("select", [.int(0), .int(4), .int(0), .bool(false)]))
        XCTAssertEqual(calls, [[.int(2)], [.int(0)]], legacyBehaviors[0])
    }

    func testGeometryAndFadeFollowPaneAndBackingScale() throws {
        let legacy = try runtime()
        let capsule = try runtime()
        pushTabs({ capsule.handle("tabs", $0) }, ["a", "b", "c", "d"].map { tab($0) })
        for (runtime, id) in [(legacy, "legacyTabs"), (capsule, "tabs")] {
            try checkGeometry(runtime, id)
        }
    }

    private func checkGeometry(_ runtime: LoomRuntime, _ id: String) throws {
        for (size, scale, tabFrame, fadeFrame) in [
            (CGSize(width: 380, height: 700), CGFloat(2), CGRect(x: 20, y: 636, width: 340, height: 48), CGRect(x: 0, y: 612, width: 380, height: 88)),
            (CGSize(width: 801, height: 700), 1, CGRect(x: 150, y: 636, width: 500, height: 48), CGRect(x: 0, y: 612, width: 801, height: 88)),
            (CGSize(width: 801, height: 700), 2, CGRect(x: 150.5, y: 636, width: 500, height: 48), CGRect(x: 0, y: 612, width: 801, height: 88)),
            (CGSize(width: 10, height: 20), 2, CGRect(x: 5, y: 0, width: 0, height: 48), CGRect(x: 0, y: 0, width: 10, height: 20)),
        ] {
            layout(runtime, size, scale: scale)
            XCTAssertEqual(frameInRoot(try XCTUnwrap(element(id, in: runtime.root))), tabFrame, legacyBehaviors[1])
            let fade = try XCTUnwrap(element("fade", in: runtime.root))
            XCTAssertEqual(frameInRoot(fade), fadeFrame, legacyBehaviors[1])
            guard case let .record(gradient) = fade.style.gradient else { return XCTFail("Missing bottom fade") }
            let stops = try XCTUnwrap(gradient["stops"]?.asList)
            XCTAssertEqual(stops.count, 35)
            XCTAssertEqual(try XCTUnwrap(stops[1].asDouble), 1 - min(60, fadeFrame.height) / fadeFrame.height, accuracy: 0.00001)
        }
    }

    func testVisibilityPreservesTheNativeTabGroup() throws {
        let runtime = try runtime()
        let size = CGSize(width: 380, height: 700)
        layout(runtime, size, empty: true)
        let nativeTabs = try XCTUnwrap(element("legacyTabs", in: runtime.root))
        XCTAssertEqual(nativeTabs.kind, .media, legacyBehaviors[3])
        XCTAssertEqual(nativeTabs.style.image, "main-tab-bar", legacyBehaviors[4])
        XCTAssertNil(nativeTabs.style.onTap)
        XCTAssertNil(element("tabs", in: runtime.root), legacyBehaviors[3])
        XCTAssertNil(element("fade", in: runtime.root), legacyBehaviors[2])
        for (hidden, empty, expectedFade) in [(false, false, true), (true, false, false), (false, false, true), (false, true, false)] {
            layout(runtime, size, hidden: hidden, empty: empty)
            XCTAssertEqual(element("fade", in: runtime.root) != nil, expectedFade, legacyBehaviors[2])
            XCTAssertTrue(element("legacyTabs", in: runtime.root) === nativeTabs, legacyBehaviors[2])
        }
    }

    func testTheLoomCapsuleFollowsVisibilityAndKeepsTheGlassWithoutTabs() throws {
        let runtime = try runtime()
        let size = CGSize(width: 380, height: 700)
        pushTabs({ runtime.handle("tabs", $0) }, [])
        layout(runtime, size, empty: true)
        let empty = try XCTUnwrap(element("tabs", in: runtime.root), legacyBehaviors[6])
        XCTAssertEqual(frameInRoot(empty), CGRect(x: 20, y: 636, width: 340, height: 48), legacyBehaviors[6])
        XCTAssertEqual(LoomSurfaceValues.field(empty.style.backdrop, "material")?.text, "glass", legacyBehaviors[6])
        XCTAssertNil(element("fade", in: runtime.root), legacyBehaviors[2])
        XCTAssertNil(element("legacyTabs", in: runtime.root))
        pushTabs({ runtime.handle("tabs", $0) }, ["a", "b"].map { tab($0) })
        for (hidden, empty, expectedFade, expectedCapsule) in [(false, false, true, true), (true, false, false, false), (false, false, true, true), (false, true, false, true)] {
            layout(runtime, size, hidden: hidden, empty: empty)
            XCTAssertEqual(element("fade", in: runtime.root) != nil, expectedFade, legacyBehaviors[2])
            XCTAssertEqual(element("tabs", in: runtime.root) != nil, expectedCapsule, legacyBehaviors[6])
        }
    }

    func testTabIconsAreCenteredLikeTheLegacyItemControls() throws {
        let runtime = try runtime()
        let tabs = [tab("a", icon: "lottie"), tab("b", width: 47, height: 31), tab("c", icon: "avatar"), tab("d")]
        pushTabs({ runtime.handle("tabs", $0) }, tabs)
        for (width, expected) in [
            (CGFloat(380), [CGRect(x: 42, y: 636, width: 48, height: 48), CGRect(x: 125, y: 645, width: 47, height: 31), CGRect(x: 217, y: 645, width: 30, height: 30), CGRect(x: 300, y: 645, width: 30, height: 30)]),
            (160, [CGRect(x: 14, y: 636, width: 48, height: 48), CGRect(x: 42, y: 645, width: 47, height: 31), CGRect(x: 79, y: 645, width: 30, height: 30), CGRect(x: 107, y: 645, width: 30, height: 30)]),
        ] {
            layout(runtime, CGSize(width: width, height: 700))
            let frames = try ["a", "b", "c", "d"].map { key in
                frameInRoot(try XCTUnwrap(icon(in: try XCTUnwrap(element("tabs.item." + key, in: runtime.root)))))
            }
            XCTAssertEqual(frames, expected, legacyBehaviors[7])
        }
    }

    func testHostedTabIconsRecolorWhenAppearanceChanges() throws {
        final class Icon: LoomHostedLayer {
            let layer = CALayer()

            func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
                layer.backgroundColor = theme.color(element.style.foreground, default: "text")
            }
        }

        let (document, _) = try document()
        let selected = Icon()
        let unselected = Icon()
        var light = LoomTheme.light
        light.colors["accentIcon"] = LoomTheme.rgb(0x2481cc)
        var dark = LoomTheme.dark
        dark.colors["accentIcon"] = LoomTheme.rgb(0x3e88f7)
        var customAccent = light
        customAccent.colors["accentIcon"] = LoomTheme.rgb(0xaf52de)
        let context = LoomUIContext(theme: dark, localize: { $0 })
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 380, height: 700), layers: { element in
            switch element.style.image {
            case "lottie.chats": return selected
            case "lottie.calls": return unselected
            default: return nil
            }
        })
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil; window.close() }

        pushTabs({ view.runtime.handle("tabs", $0) }, [tab("calls", icon: "lottie"), tab("chats", icon: "lottie")], selected: 1)
        XCTAssertTrue(view.runtime.handle("layout", [.double(380), .double(700), .bool(false), .int(2)]))
        view.updateNow()
        let selectedHost = try XCTUnwrap(selected.layer.superlayer)
        let unselectedHost = try XCTUnwrap(unselected.layer.superlayer)
        XCTAssertEqual(selected.layer.backgroundColor, dark.colors["accentIcon"])
        XCTAssertEqual(unselected.layer.backgroundColor, dark.colors["text"])

        let recolors = view.themeStats.recolored
        for appearance in [light, customAccent, dark] {
            view.theme = appearance
            XCTAssertEqual(selected.layer.backgroundColor, appearance.colors["accentIcon"])
            XCTAssertEqual(unselected.layer.backgroundColor, appearance.colors["text"])
            XCTAssertTrue(selected.layer.superlayer === selectedHost)
            XCTAssertTrue(unselected.layer.superlayer === unselectedHost)
        }
        XCTAssertEqual(view.themeStats.recolored, recolors + 3)
    }

    func testTheSelectionPillLiesBetweenTheGlassAndTheTabItems() throws {
        LoomTabGroup.install()
        let lensEnabled = LoomTabGroup.lensEnabled
        LoomTabGroup.lensEnabled = { false }
        defer { LoomTabGroup.lensEnabled = lensEnabled }
        let (document, _) = try document()
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 380, height: 700))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil; window.close() }
        pushTabs({ view.runtime.handle("tabs", $0) }, ["a", "b", "c", "d"].map { tab($0) }, selected: 2)
        XCTAssertTrue(view.runtime.handle("layout", [.double(380), .double(700), .bool(false), .int(4)]))
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomTabGroupPlugin.self))
        XCTAssertEqual(plugin.count, 4)
        XCTAssertEqual(plugin.pill.frame, CGRect(x: 170, y: 4, width: 83, height: 40), legacyBehaviors[8])
        let capsule = try XCTUnwrap(element("tabs", in: view.runtime.root)?.renderObject as? CALayer, legacyBehaviors[8])
        let items = try XCTUnwrap(element("tabs.items", in: view.runtime.root)?.renderObject as? CALayer, legacyBehaviors[8])
        XCTAssertTrue(plugin.host.superlayer === capsule, legacyBehaviors[8])
        XCTAssertTrue(plugin.pill.superlayer === plugin.host, legacyBehaviors[8])
        let order = capsule.sublayers ?? []
        XCTAssertEqual(order.firstIndex { $0 === plugin.host }.map { $0 + 1 }, order.firstIndex { $0 === items }, legacyBehaviors[8])
        for key in ["a", "b", "c", "d"] {
            XCTAssertNotNil(element("tabs.item." + key, in: view.runtime.root)?.renderObject as? CALayer, legacyBehaviors[8])
        }
    }

    func testDroppingTabsStartsAtTheirPresentedCentersAcrossHostReloads() throws {
        LoomTabGroup.install()
        let lensEnabled = LoomTabGroup.lensEnabled
        let reduceMotion = LoomTabGroup.reduceMotion
        let eventTime = LoomTabGroup.eventTime
        var clock: TimeInterval = 100
        LoomTabGroup.lensEnabled = { false }
        LoomTabGroup.reduceMotion = { false }
        LoomTabGroup.eventTime = { clock }
        defer {
            LoomTabGroup.lensEnabled = lensEnabled
            LoomTabGroup.reduceMotion = reduceMotion
            LoomTabGroup.eventTime = eventTime
        }

        let (document, _) = try document()
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 380, height: 340))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil; window.close() }

        let tabs = ["ai", "chats", "news", "profile"].map { tab($0) }
        let reordered = [tabs[0], tabs[2], tabs[1], tabs[3]]
        let selection: [Value] = [.int(2), .bool(true), .bool(false), .double(Double(window.backingScaleFactor))]
        var moves: [[Value]] = []
        view.onEmit = { [weak view] name, args in
            guard name == "moveTab" else { return }
            moves.append(args)
            _ = view?.handle("tabs", [.list(reordered)] + selection)
        }
        XCTAssertTrue(view.handle("layout", [.int(380), .int(340), .bool(false), .int(4)]))
        XCTAssertTrue(view.handle("tabs", [.list(tabs), .int(1), .bool(true), .bool(false), .double(Double(window.backingScaleFactor))]))

        func item(_ key: String) throws -> Element { try XCTUnwrap(view.element(withId: "tabs.item." + key)) }
        func layer(_ key: String) throws -> CALayer { try XCTUnwrap(try item(key).renderObject as? CALayer) }
        func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: clock,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let chats = view.absoluteFrame(try item("chats"))
        let news = view.absoluteFrame(try item("news"))
        let end = CGPoint(x: news.midX + 18, y: news.midY)
        view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: chats.midX, y: chats.midY)))
        clock += 0.3
        view.mouseDragged(with: try event(.leftMouseDragged, end))
        CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: LoomTabGroup.settleDuration + 0.05))
        CATransaction.flush()
        let keys = ["chats", "news"]
        let presented = try keys.map { key in
            let layer = try layer(key)
            return (layer.presentation() ?? layer).frame.midX
        }

        view.mouseUp(with: try event(.leftMouseUp, end))
        XCTAssertEqual(moves, [[.string("chats"), .string("news")]], legacyBehaviors[9])
        let animationKey = "loom.tabGroup.transform"
        let chatsLayer = try layer("chats")
        let newsLayer = try layer("news")
        let settle = try XCTUnwrap(chatsLayer.animation(forKey: animationKey) as? CABasicAnimation)
        let start = try XCTUnwrap(settle.fromValue as? NSValue).caTransform3DValue
        XCTAssertEqual(chatsLayer.frame.midX + start.m41 - chatsLayer.transform.m41, presented[0], accuracy: 0.01)
        XCTAssertEqual(newsLayer.frame.midX, presented[1], accuracy: 0.01)
        XCTAssertNil(newsLayer.animation(forKey: animationKey))

        var refreshed = reordered
        refreshed[1] = tab("news", width: 32)
        XCTAssertTrue(view.handle("tabs", [.list(refreshed)] + selection))
        let reloaded = try XCTUnwrap(chatsLayer.animation(forKey: animationKey) as? CABasicAnimation)
        XCTAssertEqual(reloaded.fromValue as? NSValue, settle.fromValue as? NSValue)
        XCTAssertEqual(reloaded.beginTime, settle.beginTime)
        XCTAssertNil(newsLayer.animation(forKey: animationKey))
    }

    func testTabMenusShowThroughUIMenuAndRunItemsById() throws {
        var actions: [(String, [Value])] = []
        let runtime = try runtime(onAction: { actions.append(($0, $1)) })
        let records: Value = .list([.record(["title": .string("Read All"), "icon": .string("menu_folder_read"), "id": .int(0)])])
        XCTAssertTrue(runtime.handle("menu", [records]))
        _ = runtime.flush()
        XCTAssertEqual(actions.map(\.0), ["ui.menu"], legacyBehaviors[5])
        XCTAssertEqual(actions.first?.1, [.string("menuPick"), records, .string("menuHover")], legacyBehaviors[5])
        XCTAssertTrue(runtime.handle("menuPick", [.int(0)]))
        XCTAssertTrue(runtime.handle("menuHover", [.int(2)]))
        _ = runtime.flush()
        XCTAssertEqual(actions.dropFirst().map(\.0), ["mainTabBar.menuPick", "mainTabBar.menuHover"], legacyBehaviors[5])
        XCTAssertEqual(actions.dropFirst().map(\.1), [[.int(0)], [.int(2)]], legacyBehaviors[5])
    }

    func testTabPreviewSelectRepeatAndReorderDriveTheLoomCapsule() throws {
        final class Spy: LoomRuntimeDelegate {
            var emitted: [(String, [Value])] = []
            func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
                emitted.append((name, args))
            }
            func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
        }

        var selected: [[Value]] = []
        var selectedKeys: [[Value]] = []
        let runtime = try runtime(onSelect: { selected.append($0) }, onAction: { name, args in if name == "mainTabBar.selectKey" { selectedKeys.append(args) } })
        let spy = Spy()
        runtime.delegate = spy
        let items = [tab("contacts", icon: "lottie"), tab("calls", icon: "lottie"), tab("chats", icon: "lottie"), tab("settings", icon: "avatar")]
        pushTabs({ runtime.handle("tabs", $0) }, items, selected: 2)
        layout(runtime, CGSize(width: 380, height: 700))

        XCTAssertTrue(runtime.handle("tabPreview", [.int(1), .bool(true)]))
        XCTAssertEqual(runtime.value(of: "preview"), .int(1))
        XCTAssertEqual(spy.emitted.last?.0, "play")
        XCTAssertEqual(spy.emitted.last?.1, [.string("lottie.calls")])

        XCTAssertTrue(runtime.handle("tabSelect", [.int(1), .bool(true)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "preview"), .int(-1))
        XCTAssertEqual(selected, [])
        XCTAssertEqual(selectedKeys, [[.string("calls")]], legacyBehaviors[9])
        XCTAssertEqual(spy.emitted.last?.0, "play")
        XCTAssertEqual(spy.emitted.last?.1, [.string("lottie.calls")])

        XCTAssertTrue(runtime.handle("tabRepeat", [.int(1)]))
        XCTAssertEqual(spy.emitted.last?.0, "repeatTab")
        XCTAssertEqual(spy.emitted.last?.1, [.int(1)])

        XCTAssertTrue(runtime.handle("tabReorder", [.int(1), .int(3)]))
        XCTAssertEqual(spy.emitted.last?.0, "moveTab")
        XCTAssertEqual(spy.emitted.last?.1, [.string("calls"), .string("settings")], legacyBehaviors[9])
        if case let .record(group)? = runtime.value(of: "group") {
            XCTAssertEqual(group["selected"], .int(3))
        } else {
            XCTFail("Missing tab group state after reorder")
        }
        let keys = runtime.value(of: "tabs")?.asList?.compactMap { item -> String? in
            guard case let .record(record) = item else { return nil }
            return record["key"]?.asString
        }
        XCTAssertEqual(keys, ["contacts", "chats", "settings", "calls"])
    }

    func testADocumentThatHidesContactsSelectsMovesAndHoversTabsByKey() throws {
        final class Spy: LoomRuntimeDelegate {
            var emitted: [(String, [Value])] = []
            func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
                emitted.append((name, args))
            }
            func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
        }

        var indexes: [[Value]] = []
        var keys: [[Value]] = []
        let runtime = try runtime(source: try withoutContacts(), onSelect: { indexes.append($0) }, onAction: { name, args in
            if name == "mainTabBar.selectKey" { keys.append(args) }
        })
        let spy = Spy()
        runtime.delegate = spy
        func shown() -> [String] {
            runtime.value(of: "tabs")?.asList?.compactMap { item -> String? in
                guard case let .record(record) = item else { return nil }
                return record["key"]?.asString
            } ?? []
        }
        func selected() -> Value? {
            guard case let .record(group)? = runtime.value(of: "group") else { return nil }
            return group["selected"]
        }
        let items = ["contacts", "calls", "chats", "settings"].map { tab($0) }
        pushTabs({ runtime.handle("tabs", $0) }, items, selected: 2)
        layout(runtime, CGSize(width: 380, height: 700))
        XCTAssertEqual(shown(), ["calls", "chats", "settings"], legacyBehaviors[9])
        XCTAssertEqual(selected(), .int(1), legacyBehaviors[9])
        XCTAssertNil(element("tabs.item.contacts", in: runtime.root))

        for (position, key) in ["calls", "chats", "settings"].enumerated() {
            XCTAssertTrue(runtime.handle("tabSelect", [.int(position), .bool(false)]))
            _ = runtime.flush()
            XCTAssertEqual(keys.last, [.string(key)], legacyBehaviors[9])
            XCTAssertEqual(selected(), .int(position))
        }
        XCTAssertEqual(indexes, [], legacyBehaviors[9])

        XCTAssertTrue(runtime.handle("select", [.int(0), .int(4), .int(3), .bool(true), .string("contacts")]))
        _ = runtime.flush()
        XCTAssertEqual(indexes, [[.int(0)]], legacyBehaviors[9])
        XCTAssertEqual(selected(), .int(-1), legacyBehaviors[9])
        XCTAssertTrue(runtime.handle("tabRepeat", [.int(0)]))
        _ = runtime.flush()
        XCTAssertEqual(keys.last, [.string("calls")], legacyBehaviors[9])
        XCTAssertNotEqual(spy.emitted.last?.0, "repeatTab")
        XCTAssertTrue(runtime.handle("tabRepeat", [.int(0)]))
        XCTAssertEqual(spy.emitted.last?.0, "repeatTab")

        XCTAssertTrue(runtime.handle("select", [.int(3), .int(4), .int(1), .bool(true), .string("settings")]))
        _ = runtime.flush()
        XCTAssertEqual(indexes.last, [.int(3)])
        XCTAssertEqual(selected(), .int(2))

        XCTAssertTrue(runtime.handle("tabReorder", [.int(2), .int(0)]))
        XCTAssertEqual(spy.emitted.last?.0, "moveTab")
        XCTAssertEqual(spy.emitted.last?.1, [.string("settings"), .string("calls")], legacyBehaviors[9])
        XCTAssertEqual(shown(), ["settings", "calls", "chats"])
        XCTAssertEqual(selected(), .int(0))
    }
}
