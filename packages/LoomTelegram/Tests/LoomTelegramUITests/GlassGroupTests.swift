import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class GlassGroupTests: XCTestCase {
    final class FakeGlass: LoomHostedGlass {
        let view = NSView()
        var updatedSizes: [CGSize] = []
        init() { view.wantsLayer = true }
        func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {
            updatedSizes.append(size)
        }
    }

    final class FakeGroup: LoomHostedGlassGroup {
        let view = NSView()
        let spacing: CGFloat
        var members: [ObjectIdentifier: CGRect] = [:]
        var removed = 0
        var size: CGSize = .zero
        var layouts = 0
        var orderChanges = 0
        var rejectsOrder = false
        var placements: [(frame: CGRect, transition: LoomGlassTransition?)] = []
        var presses: [(glass: ObjectIdentifier, transform: CATransform3D, spring: LoomSpring?)] = []
        var calls: [String] = []
        init(spacing: CGFloat) {
            self.spacing = spacing
            view.wantsLayer = true
        }
        func add(_ glass: LoomHostedGlass) {
            members[ObjectIdentifier(glass)] = .null
            view.addSubview(glass.view)
        }
        func remove(_ glass: LoomHostedGlass) {
            calls.append("remove")
            members[ObjectIdentifier(glass)] = nil
            removed += 1
            glass.view.removeFromSuperview()
        }
        func setOrder(_ glasses: [LoomHostedGlass]) -> Bool {
            XCTAssertEqual(Set(glasses.map(ObjectIdentifier.init)), Set(members.keys))
            guard !rejectsOrder else { return false }
            orderChanges += 1
            view.subviews = glasses.map(\.view)
            return true
        }
        func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer] {
            members[ObjectIdentifier(glass)] = frame
            glass.view.frame = frame
            placements.append((frame, transition))
            return [glass.view.layer].compactMap { $0 }
        }
        func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?) {
            calls.append("press")
            presses.append((ObjectIdentifier(glass), transform, spring))
        }

        func layout(size: CGSize) {
            self.size = size
            layouts += 1
        }
    }

    private var windows: [NSWindow] = []
    private var groups: [FakeGroup] = []

    private final class PlacementClock {
        var now: CFTimeInterval = 100
        var deadline: CFTimeInterval?
        var work: DispatchWorkItem?

        init(_ renderer: Renderer) {
            renderer.glassPlacementClock = { [self] in now }
            renderer.scheduleGlassPlacement = { [self] delay, item in
                deadline = now + delay
                work = item
            }
        }

        func advance(by interval: CFTimeInterval) {
            now += interval
            guard let deadline, now >= deadline, let work else { return }
            self.deadline = nil
            self.work = nil
            work.perform()
        }
    }

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        groups = []
        super.tearDown()
    }

    private func makeView(_ source: String, grouping: Bool = true) throws -> LoomView {
        try makeView(LoomCompiler.compile(source, prelude: LoomPrelude.telegram), grouping: grouping)
    }

    private func makeView(_ doc: Document, grouping: Bool = true) throws -> LoomView {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.makeGlass = { _ in FakeGlass() }
        if grouping {
            context.makeGlassGroup = { [unowned self] spacing in
                let g = FakeGroup(spacing: spacing)
                self.groups.append(g)
                return g
            }
        }
        let frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let view = LoomView(document: try Document(data: doc.encoded()), context: context, frame: frame, rendersInitially: false)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.adoptBacking(of: window)
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView, _ id: String) throws -> LoomLayer {
        let element = try XCTUnwrap(view.element(id: id), "Missing element \(id)")
        return try XCTUnwrap(element.renderObject as? LoomLayer, "Missing layer for \(id)")
    }

    private func glass(_ view: LoomView, _ id: String) throws -> LoomHostedGlassSlot {
        try XCTUnwrap(layer(view, id).surface?.hostedGlass, id)
    }

    private func groupSlot(_ view: LoomView, _ id: String = "group") throws -> LoomHostedGlassGroupSlot {
        try XCTUnwrap(layer(view, id).surface?.glassGroup, id)
    }

    private func assertOrder(_ ids: [String], in view: LoomView, group id: String = "group") throws {
        let tier = try XCTUnwrap(groupSlot(view, id).tiers.first)
        let expected = try ids.map { ObjectIdentifier(try glass(view, $0).glass.view) }
        XCTAssertEqual(tier.members.map { ObjectIdentifier($0.glass.view) }, expected)
        XCTAssertEqual(tier.group.view.subviews.map(ObjectIdentifier.init), expected)
    }

    private let row = """
    state pills = false
    VStack {
        HStack(spacing: 10) {
            ZStack { Text("a") }.frame(width: 80, height: 60).glass(radius: 16).id("a")
            ZStack { Text("b") }.frame(width: 80, height: 60).glass(radius: 16).id("b")
            ZStack {
                Rect().frame(width: 80, height: 60).glass(radius: 16).id("c")
                if pills { ZStack {}.frame(width: 40, height: 20).glass(radius: 999).id("pill") }
            }.frame(width: 80, height: 60)
        }.padding(leading: 12).glassGroup().id("row")
    }
    """

    func testSiblingGlassSharesOneContainerAtTheBottomOfTheGroup() throws {
        let view = try makeView(row)
        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.spacing, 0)
        XCTAssertEqual(group.members.count, 3)
        let rowLayer = try layer(view, "row")
        let slot = try XCTUnwrap(rowLayer.surface?.glassGroup)
        XCTAssertTrue(rowLayer.sublayers?.first === slot.tiers.first?.host.layer)
        XCTAssertTrue(slot.tiers.first?.host.superview === view)
        XCTAssertEqual(group.size, rowLayer.bounds.size)
        let a = try layer(view, "a"), b = try layer(view, "b")
        XCTAssertNil(a.sublayers?.first(where: { $0 === a.surface?.hostedGlass?.layer }))
        let frames = group.members.values.sorted { $0.minX < $1.minX }
        XCTAssertEqual(frames[0], a.convert(a.bounds, to: rowLayer))
        XCTAssertEqual(frames[1], b.convert(b.bounds, to: rowLayer))
        XCTAssertEqual(frames[0].minX, 12)
        XCTAssertEqual(frames[1].minX, 102)
    }

    func testGlassOverAMemberGoesToASecondContainerAboveTheFirst() throws {
        let view = try makeView(row)
        view.runtime.set("pills", .bool(true))
        view.updateNow()
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].members.count, 3)
        XCTAssertEqual(groups[1].members.count, 1)
        let rowLayer = try layer(view, "row")
        let slot = try XCTUnwrap(rowLayer.surface?.glassGroup)
        XCTAssertEqual(slot.tiers.count, 2)
        XCTAssertTrue(rowLayer.sublayers?[0] === slot.tiers[0].host.layer)
        XCTAssertTrue(rowLayer.sublayers?[1] === slot.tiers[1].host.layer)
        let pill = try layer(view, "pill")
        XCTAssertTrue(pill.surface?.hostedGlass?.group === slot.tiers[1])
    }

    func testGlassUnderEarlierContentStaysStandalone() throws {
        let view = try makeView("""
        VStack {
            ZStack {
                Rect().frame(width: 200, height: 60).background("accent")
                ZStack {}.frame(width: 80, height: 40).glass(radius: 16).id("covered")
                ZStack {}.frame(width: 80, height: 40).glass(radius: 16).offsetY(100).id("free")
            }.frame(width: 200, height: 200).glassGroup().id("group")
        }
        """)
        XCTAssertNil(try layer(view, "covered").surface?.hostedGlass?.group)
        XCTAssertNotNil(try layer(view, "free").surface?.hostedGlass?.group)
    }

    func testSpacingAboveZeroPutsTouchingAndOverlappingMembersInOneContainer() throws {
        let view = try makeView("""
        state pills = true
        VStack {
            ZStack(alignment: .topLeading) {
                ZStack {}.frame(width: 40, height: 40).glass(radius: 20).id("a")
                ZStack {}.frame(width: 200, height: 40).glass(radius: 20).offsetX(44).id("t")
                ZStack {}.frame(width: 40, height: 40).glass(radius: 20).offsetX(200).id("v")
                if pills { ZStack {}.frame(width: 200, height: 40).glass(radius: 20).offsetX(44).id("same") }
            }.frame(width: 300, height: 60).glassGroup(spacing: 5).id("group")
        }
        """)
        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.spacing, 5)
        XCTAssertEqual(group.members.count, 4)
        let slot = try XCTUnwrap(try layer(view, "group").surface?.glassGroup)
        XCTAssertTrue(slot.blends)
        XCTAssertEqual(slot.tiers.count, 1)
        for id in ["a", "t", "v", "same"] {
            let member = try glass(view, id)
            XCTAssertTrue(member.group === slot.tiers[0], id)
            XCTAssertNil(member.standaloneHost, id)
        }
        view.runtime.set("pills", .bool(false))
        view.updateNow()
        XCTAssertEqual(group.members.count, 3)
        XCTAssertEqual(slot.tiers.count, 1)
    }

    func testBlendingGroupKeepsItsGlassUnderEarlierContent() throws {
        let view = try makeView("""
        VStack {
            ZStack {
                Rect().frame(width: 200, height: 60).background("accent")
                ZStack {}.frame(width: 80, height: 40).glass(radius: 16).id("covered")
            }.frame(width: 200, height: 200).glassGroup(spacing: 5).id("group")
        }
        """)
        let slot = try XCTUnwrap(try layer(view, "group").surface?.glassGroup)
        XCTAssertTrue(try layer(view, "covered").surface?.hostedGlass?.group === slot.tiers.first)
    }

    func testRemovingTheGroupHandsMembersBackStandalone() throws {
        let view = try makeView("state on = true\n" + row.replacingOccurrences(of: ".glassGroup()", with: ".glassGroup(spacing: on ? 0 : nil)"))
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.members.count, 3)
        XCTAssertNil(try glass(view, "a").standaloneHost)
        view.runtime.set("on", .bool(false))
        view.updateNow()
        XCTAssertEqual(group.members.count, 0)
        XCTAssertEqual(group.removed, 3)
        let a = try layer(view, "a")
        let slot = try XCTUnwrap(a.surface?.hostedGlass)
        XCTAssertNil(slot.group)
        XCTAssertTrue(a.sublayers?.first === slot.layer)
        XCTAssertTrue(slot.glass.view.superview === slot.host)
    }

    func testWithoutAGroupFactoryEveryGlassIsStandalone() throws {
        let view = try makeView(row, grouping: false)
        let a = try layer(view, "a")
        XCTAssertNil(try layer(view, "row").surface?.glassGroup)
        XCTAssertTrue(a.sublayers?.first === a.surface?.hostedGlass?.layer)
    }

    func testFadedOrScaledAncestorsKeepTheirGlassStandalone() throws {
        let view = try makeView("""
        VStack {
            HStack(spacing: 10) {
                ZStack { ZStack {}.frame(width: 80, height: 60).glass(radius: 16).id("faded") }.opacity(0.5)
                ZStack { ZStack {}.frame(width: 80, height: 60).glass(radius: 16).id("scaled") }.scale(0.9)
                ZStack {}.frame(width: 80, height: 60).glass(radius: 16).id("plain")
            }.glassGroup(spacing: 4)
        }
        """)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.spacing, 4)
        XCTAssertEqual(group.members.count, 1)
        XCTAssertNil(try layer(view, "faded").surface?.hostedGlass?.group)
        XCTAssertNil(try layer(view, "scaled").surface?.hostedGlass?.group)
        XCTAssertNotNil(try layer(view, "plain").surface?.hostedGlass?.group)
    }

    func testDeclaredBlockersOnMembersAndAncestors() throws {
        let matrix: Value = .list([.int(2), .int(0), .int(0), .int(1), .int(0), .int(0)])
        let tracks: Value = .list([.int(0), .int(1)])
        let colors: Value = .list([.string("#ff0000"), .string("#00ff00")])
        let properties: [(PropKey, Value)] = [
            (.clip, .bool(true)), (.corners, .record(["topLeading": .int(7), "curve": .string("drawn")])),
            (.mask, .string("group")), (.maskContent, .bool(true)), (.shader, .record(["name": .string("identity")])),
            (.opacity, .double(0.5)), (.keyframes, .record(["opacity": tracks])),
            (.scale, .double(0.9)), (.scaleX, .double(0.9)), (.scaleY, .double(0.9)),
            (.rotation, .int(10)), (.rotation3D, .record(["angle": .int(10)])),
            (.transform, .record(["matrix": matrix])), (.anchor, .string("leading")),
            (.cube, .record(["progress": .double(0.5)])), (.keyframes, .record(["rotation": tracks])),
            (.keyframes, .record(["x": tracks])), (.keyframes, .record(["y": tracks])),
            (.background, .string("clear")), (.background, .string("#0000ff00")),
            (.keyframes, .record(["background": colors])),
            (.gradient, .record(["colors": .list([.string("red"), .string("blue")])])),
            (.gradient, .record(["type": .string("shimmer"), "colors": .list([.string("red"), .string("blue")])])),
            (.gradient, .record(["type": .string("wallpaper"), "colors": .list([.string("red"), .string("blue")])])),
            (.blur, .int(3)), (.keyframes, .record(["blur": tracks])), (.blend, .string("multiply")),
            (.borderWidth, .int(1)), (.borderSides, .record(["leading": .int(1)])),
            (.dash, .list([.int(2), .int(1)])), (.stroke, .record(["end": .double(0.5)])),
            (.shadow, .int(2)), (.shadowStyle, .record(["radius": .int(2)])),
            (.keyframes, .record(["shadowOpacity": tracks])),
            (.hoverColor, .string("accent")), (.pressColor, .string("accent")),
            (.rasterize, .bool(true)), (.particles, .record(["birthRate": .int(1)])),
            (.replicate, .record(["count": .int(1)])), (.pathData, .string("M0 0 L10 10")),
            (.aboveNatives, .bool(true)), (.physics, .record(["gravity": .int(0)])),
            (.body, .record(["type": .string("static")])), (.pager, .bool(true)),
        ]
        let source = """
        ZStack {
            ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("member") }.id("wrapper")
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("control")
        }.frame(width: 160, height: 120).glassGroup(spacing: 5).id("group")
        """
        let base = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        try assertOrder(["member", "control"], in: makeView(base))
        let ancestorOnly: [(PropKey, Value)] = [
            (.backdrop, .record(["material": .string("window")])),
            (.backdrop, .record(["blur": .int(3)])),
        ]
        for id in ["member", "wrapper"] {
            let index = try XCTUnwrap(base.nodes.firstIndex { $0.prop(.id) == .constant(.string(id)) })
            for (key, value) in properties + (id == "wrapper" ? ancestorOnly : []) {
                var doc = base
                doc.nodes[index].props.append(Prop(key, .constant(value)))
                let view = try makeView(doc)
                XCTAssertNil(try glass(view, "member").group, "\(id): \(key) \(value)")
                try assertOrder(["control"], in: view)
                windows.removeLast().close()
                groups.removeAll()
            }
        }
    }

    func testPaintingAndScrollKindsBlockDescendants() throws {
        let doc = try LoomCompiler.compile("""
        ZStack {
            ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("member") }.id("wrapper")
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("control")
        }.frame(width: 160, height: 120).glassGroup(spacing: 5).id("group")
        """, prelude: LoomPrelude.telegram)
        try assertOrder(["member", "control"], in: makeView(doc))
        let index = try XCTUnwrap(doc.nodes.firstIndex { $0.prop(.id) == .constant(.string("wrapper")) })
        for kind: NodeKind in [.rect, .circle, .divider, .image, .svg, .scroll, .hscroll, .list, .hlist] {
            var modified = doc
            modified.nodes[index].kind = kind
            let view = try makeView(modified)
            XCTAssertNil(try glass(view, "member").group, "\(kind)")
            try assertOrder(["control"], in: view)
        }
    }

    func testClippingBlocksGlassAndInteractiveMembersBlockDescendantGlass() throws {
        let view = try makeView("""
        ZStack {
            ZStack { ZStack {}.frame(width: 20, height: 20).glass(radius: 10).id("child") }
                .frame(width: 40, height: 40).glass(radius: 16, clip: true).id("clipped")
            ZStack { ZStack {}.frame(width: 20, height: 20).glass(radius: 10).id("inside") }
                .frame(width: 40, height: 40).glass(radius: 16, interactive: true).id("interactive")
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("plain")
        }.glassGroup(spacing: 5).id("group")
        """)
        for id in ["child", "clipped", "inside"] { XCTAssertNil(try glass(view, id).group, id) }
        XCTAssertTrue(try glass(view, "inside").layer?.superlayer === layer(view, "inside"))
        try assertOrder(["interactive", "plain"], in: view)
    }

    func testNestedMemberJoinsItsMemberAncestorAndFollowsDeclaredEligibility() throws {
        let view = try makeView("""
        state faded = false
        ZStack {
            ZStack { ZStack {}.frame(width: 20, height: 20).glass(radius: 10).id("send") }
                .frame(width: 100, height: 40).glass(radius: 16).opacity(faded ? 0.5 : 1).offsetX(0.25).id("field")
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("voice")
        }.glassGroup(spacing: 5).id("group")
        """)
        try assertOrder(["field", "send", "voice"], in: view)
        let model = try layer(view, "field")
        let groupLayer = try XCTUnwrap(groupSlot(view).layer)
        XCTAssertEqual(try glass(view, "field").placed, view.renderer.snap(model.convert(model.bounds, to: groupLayer)))
        view.runtime.set("faded", .bool(true))
        view.updateNow()
        XCTAssertNil(try glass(view, "field").group)
        XCTAssertNil(try glass(view, "send").group)
        try assertOrder(["voice"], in: view)
        view.runtime.set("faded", .bool(false))
        view.updateNow()
        try assertOrder(["field", "send", "voice"], in: view)
    }

    func testNestedGroupInsertionAndRemovalUpdateTheOuterMembership() throws {
        let view = try makeView("""
        state nested = false
        ZStack {
            ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("innerMember") }
                .glassGroup(spacing: nested ? 5 : nil).id("inner")
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("outerMember")
        }.glassGroup(spacing: 5).id("group")
        """)
        try assertOrder(["innerMember", "outerMember"], in: view)
        view.runtime.set("nested", .bool(true))
        view.updateNow()
        try assertOrder(["outerMember"], in: view)
        try assertOrder(["innerMember"], in: view, group: "inner")
        view.runtime.set("nested", .bool(false))
        view.updateNow()
        try assertOrder(["innerMember", "outerMember"], in: view)
    }

    func testAnimationPressHoverAndThemeKeepMembershipAndSkipCleanWalks() throws {
        let view = try makeView("""
        state wide = false
        state extra = false
        ZStack {
            ZStack {}.frame(width: wide ? 90 : 80, height: 40).glass(radius: 16, appearance: "chrome")
                .pressScale(1.1).pressOpacity(0.7).animation(0.4).onTap { }.id("field")
            if extra { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("extra") }
        }.glassGroup(spacing: 5).id("group")
        """)
        let group = try groupSlot(view)
        let field = try layer(view, "field")
        let walks = group.membershipWalks
        let member = try glass(view, "field")
        let tier = try XCTUnwrap(member.group)
        LoomView.pressScale(field, 1.1, true)
        view.renderer.pressGlassGroups(field, scale: 1.1, on: true)
        XCTAssertEqual(try XCTUnwrap(member.pressTransform).m11, 1.1, accuracy: 0.0001)
        XCTAssertEqual(groups.last?.presses.last?.spring, .pressScale)
        field.add(CABasicAnimation(keyPath: "opacity"), forKey: "residual")
        view.runtime.set("wide", .bool(true))
        view.updateNow()
        XCTAssertTrue(try glass(view, "field").group === tier)
        XCTAssertEqual(group.membershipWalks, walks)
        view.theme = .dark
        XCTAssertTrue(try glass(view, "field").group === tier)
        XCTAssertEqual(group.membershipWalks, walks)

        let element = try XCTUnwrap(view.element(id: "field"))
        view.renderer.pressTarget = element
        view.renderer.hoverBackground = element
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        field.backgroundColor = LoomTheme.rgb(0xff0000)
        field.opacity = 0.7
        field.transform = CATransform3DMakeScale(1.1, 1.1, 1)
        CATransaction.commit()
        view.runtime.set("extra", .bool(true))
        view.updateNow()
        try assertOrder(["field", "extra"], in: view)
        XCTAssertEqual(group.membershipWalks, walks + 1)
        let orderChanges = (tier.group as? FakeGroup)?.orderChanges
        view.renderer.render(view.runtime.root, removed: [], animation: 0)
        XCTAssertEqual(group.membershipWalks, walks + 1)
        XCTAssertEqual((tier.group as? FakeGroup)?.orderChanges, orderChanges)
    }

    func testHiddenPropertyChangesSkipMembershipWalks() throws {
        let view = try makeView("""
        state tick = 0
        state recording = false
        ZStack {
            Text("\\(tick)").hidden(!recording).id("timer")
            ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("nested") }
                .opacity(1 - tick * 0.01).hidden(!recording)
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("member")
        }.glassGroup(spacing: 5).id("group")
        """)
        let group = try groupSlot(view)
        let timer = try XCTUnwrap(view.element(id: "timer"))
        try assertOrder(["member"], in: view)
        let walks = group.membershipWalks
        for tick in 1...10 {
            view.runtime.set("tick", .int(tick))
            view.updateNow()
            XCTAssertEqual(timer.style.text, String(tick))
            XCTAssertNil(timer.renderObject)
            XCTAssertEqual(group.membershipWalks, walks, "tick \(tick)")
        }
        view.runtime.set("recording", .bool(true))
        view.runtime.set("tick", .int(0))
        view.updateNow()
        try assertOrder(["nested", "member"], in: view)
        XCTAssertEqual(group.membershipWalks, walks + 1)
    }

    func testComposerDisablesOnlyBlendingMembership() throws {
        let view = try makeView("""
        ZStack {
            ZStack {
                ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("blending")
            }.glassGroup(spacing: 5).id("group")
            ZStack {
                ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("pooled")
            }.glassGroup()
        }
        """)
        let group = try groupSlot(view)
        let walks = group.membershipWalks
        view.renderer.composer = LoomTransformComposer(view: view, transformers: [], hitters: [])
        view.renderer.render(view.runtime.root, removed: [], animation: 0)
        XCTAssertNil(try glass(view, "blending").group)
        XCTAssertNotNil(try glass(view, "pooled").group)
        XCTAssertEqual(group.membershipWalks, walks)
        view.renderer.composer = nil
        view.renderer.render(view.runtime.root, removed: [], animation: 0)
        try assertOrder(["blending"], in: view)
        XCTAssertEqual(group.membershipWalks, walks + 1)
    }

    func testAnimatedToggleAndExitRemoveTheGhostBeforeReordering() throws {
        let view = try makeView("""
        state middle = true
        on toggleMiddle() { withAnimation(0.4) { middle = !middle } }
        ZStack {
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("a")
            if middle {
                ZStack { Text("b") }.frame(width: 40, height: 40).glass(radius: 16)
                    .transition("grow|shrink/0.4").id("b")
            }
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("c")
        }.glassGroup(spacing: 5).id("group")
        """)
        try assertOrder(["a", "b", "c"], in: view)
        let oldLayer = try layer(view, "b")
        let oldMember = try glass(view, "b")
        let group = try XCTUnwrap(groups.first)
        XCTAssertTrue(view.runtime.handle("toggleMiddle"))
        view.updateNow()
        XCTAssertNotNil(oldLayer.animation(forKey: "retire"))
        XCTAssertNil(oldMember.group)
        XCTAssertNil(oldLayer.surface?.hostedGlass)
        XCTAssertNil(oldMember.host.superview)
        XCTAssertEqual(group.removed, 1)
        try assertOrder(["a", "c"], in: view)
        XCTAssertTrue(view.runtime.handle("toggleMiddle"))
        view.updateNow()
        try assertOrder(["a", "b", "c"], in: view)
        XCTAssertEqual(group.orderChanges, 1)
    }

    func testKeyedReorderKeepsMembersAndRetriesRejectedOrder() throws {
        let view = try makeView("""
        state items = ["a", "b", "c"]
        ZStack {
            for item in items key item {
                ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id(item)
            }
        }.glassGroup(spacing: 5).id("group")
        """)
        let group = try XCTUnwrap(groups.first)
        let slot = try groupSlot(view)
        let member = try glass(view, "a")
        try assertOrder(["a", "b", "c"], in: view)
        group.rejectsOrder = true
        view.runtime.set("items", .list([.string("c"), .string("a"), .string("b")]))
        view.updateNow()
        try assertOrder(["a", "b", "c"], in: view)
        XCTAssertTrue(slot.membershipDirty)
        XCTAssertEqual(group.orderChanges, 0)

        group.rejectsOrder = false
        view.renderer.placeGlassGroups(blendingOnly: true)
        XCTAssertFalse(slot.membershipDirty)
        XCTAssertTrue(try glass(view, "a") === member)
        XCTAssertEqual(group.removed, 0)
        XCTAssertEqual(group.orderChanges, 1)
        try assertOrder(["c", "a", "b"], in: view)
    }

    func testTierStaysAboveGroupGlassAndPaintBelowTheFirstChild() throws {
        let view = try makeView("""
        state painted = true
        ZStack {
            ZStack {}.frame(width: 60, height: 40).glass(radius: 16).id("child")
        }.frame(width: 120, height: 80).glass(radius: 20, appearance: "chrome")
            .background(painted ? "accent" : "clear").cornerRadius(topLeading: 7, bottomTrailing: 10)
            .gradient(colors: painted ? [] : ["accent", "red"]).glassGroup(spacing: 5).id("group")
        """)
        let group = try groupSlot(view)
        let groupLayer = try XCTUnwrap(group.layer)
        let child = try layer(view, "child")
        let tier = try XCTUnwrap(group.tiers.first?.host.layer)
        for painted in [true, false, true] {
            view.runtime.set("painted", .bool(painted))
            view.updateNow()
            let ownGlass = try XCTUnwrap(glass(view, "group").layer)
            let layers = try XCTUnwrap(groupLayer.sublayers)
            let tierIndex = try XCTUnwrap(layers.firstIndex { $0 === tier })
            XCTAssertTrue(layers[..<tierIndex].contains { $0 === ownGlass })
            if painted {
                XCTAssertTrue(layers[..<tierIndex].contains { $0 is LoomBoxFillLayer })
            } else {
                XCTAssertTrue(layers[..<tierIndex].contains { $0 is LoomGradientLayer })
            }
            XCTAssertTrue(layers.dropFirst(tierIndex + 1).first === child)
        }
    }

    func testSwitchingFromZeroToBlendingAndBackReplacesTheTier() throws {
        let view = try makeView("""
        state blend = false
        ZStack {
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("a")
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("b")
        }.glassGroup(spacing: blend ? 5 : 0).id("group")
        """)
        let zero = try groupSlot(view)
        XCTAssertEqual(zero.tiers.count, 2)
        view.runtime.set("blend", .bool(true))
        view.updateNow()
        let blend = try groupSlot(view)
        XCTAssertEqual(blend.spacing, 5)
        XCTAssertTrue(zero.tiers.isEmpty)
        try assertOrder(["a", "b"], in: view)
        view.runtime.set("blend", .bool(false))
        view.updateNow()
        let restored = try groupSlot(view)
        XCTAssertEqual(restored.spacing, 0)
        XCTAssertEqual(restored.tiers.count, 2)
        XCTAssertTrue(blend.tiers.isEmpty)
        XCTAssertEqual(restored.tiers.map { $0.members.count }, [1, 1])
    }

    func testLeavingBlendingClearsPlacementAnimationsFromWrapperAndEffects() throws {
        let view = try makeView("""
        state blend = true
        ZStack {
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("member")
        }.glassGroup(spacing: blend ? 5 : 0).id("group")
        """)
        let member = try glass(view, "member")
        let wrapper = try XCTUnwrap(member.glass.view.layer)
        let effect = NSView()
        effect.wantsLayer = true
        member.glass.view.addSubview(effect)
        let effectLayer = try XCTUnwrap(effect.layer)
        let sibling = CALayer()
        member.placedLayers = [sibling]
        let geometry = [("position", "position"), ("bounds", "bounds"), ("bounds.size", "bounds.size"),
                        ("effectResize", "bounds.size.width")]
        for layer in [wrapper, effectLayer, sibling] {
            for (key, path) in geometry {
                let animation = CABasicAnimation(keyPath: path)
                animation.duration = 1
                layer.add(animation, forKey: key)
                XCTAssertNotNil(layer.animation(forKey: key))
            }
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.duration = 1
            layer.add(opacity, forKey: "opacity")
        }
        view.runtime.set("blend", .bool(false))
        view.updateNow()
        XCTAssertEqual(try glass(view, "member").group?.spacing, 0)
        for layer in [wrapper, effectLayer, sibling] {
            for (key, _) in geometry { XCTAssertNil(layer.animation(forKey: key), key) }
            XCTAssertNotNil(layer.animation(forKey: "opacity"))
        }
    }

    func testPagerDetachReleasesTheGroupAndItsMember() throws {
        let view = try makeView("""
        state page = 0
        Pager(selection: $page) {
            ZStack {
                ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("member")
            }.glassGroup(spacing: 5).id("group")
            ZStack { Text("Other page") }
        }.fillWidth().fillHeight().id("pager")
        """)
        let pager = try XCTUnwrap(view.element(id: "pager"))
        let firstPage = try XCTUnwrap(view.element(id: "group"))
        let slot = try groupSlot(view)
        let tier = try XCTUnwrap(slot.tiers.first)
        try assertOrder(["member"], in: view)
        view.runtime.set("page", .int(1))
        view.updateNow()
        view.pagerSettled(pager)
        XCTAssertNil(firstPage.renderObject)
        XCTAssertTrue(tier.members.isEmpty)
        XCTAssertTrue(slot.tiers.isEmpty)
        XCTAssertNil(tier.host.superview)
        view.runtime.set("page", .int(0))
        view.updateNow()
        try assertOrder(["member"], in: view)
    }

    func testRecyclingAnOffscreenLazyRowClearsItsBlendingTier() throws {
        let view = try makeView("""
        ScrollView {
            List {
                for i in range(100) key i {
                    ZStack {
                        ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("glass\\(i)")
                    }.frame(width: 100, height: 60).glassGroup(spacing: 5).id("row\\(i)")
                }
            }
        }.frame(width: 200, height: 150).id("scroll")
        """)
        let group = try groupSlot(view, "row0")
        let row = try XCTUnwrap(view.element(id: "row0"))
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        XCTAssertFalse(view.runtime.lazyForEaches.isEmpty)
        try assertOrder(["glass0"], in: view, group: "row0")
        view.scroll(scroll, toOffset: 3000, animated: false)
        XCTAssertNil(row.renderObject)
        XCTAssertTrue(group.tiers.isEmpty)
        XCTAssertNil(group.layer)
        view.scroll(scroll, toOffset: 0, animated: false)
        try assertOrder(["glass0"], in: view, group: "row0")
    }

    func testLazyGlassKeepsEveryVisibleGroupedCardDrawnWhileScrolling() throws {
        let wasLazy = Renderer.lazyHostedGlass
        Renderer.lazyHostedGlass = true
        defer { Renderer.lazyHostedGlass = wasLazy }
        let view = try makeView("""
        ScrollView {
            List {
                for i in range(80) key i {
                    HStack(spacing: 10) {
                        for j in range(3) key j {
                            ZStack { Text("g\\(i)-\\(j)").id("t\\(i)-\\(j)") }.frame(width: 100, height: 90).glass(radius: 16).id("c\\(i)-\\(j)")
                        }
                    }.frame(height: 100).glassGroup().id("row\\(i)")
                }
            }
        }.frame(width: 400, height: 300).id("scroll")
        """)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let root = view.renderer.root
        func attached(_ l: CALayer) -> Bool {
            var c: CALayer? = l
            while let x = c { if x === root { return true }; if x.isHidden { return false }; c = x.superlayer }
            return false
        }
        func check(_ step: String) {
            let top = scroll.scrollOffset.y
            for i in 0..<80 {
                let y = CGFloat(i) * 100
                guard y + 100 > top, y < top + 300 else { continue }
                for j in 0..<3 {
                    guard let card = view.element(id: "c\(i)-\(j)"), let l = card.renderObject as? LoomLayer else { XCTFail("\(step): card \(i)-\(j) has no layer"); continue }
                    XCTAssertTrue(attached(l), "\(step): card \(i)-\(j) is not attached")
                    XCTAssertNotNil(l.surface?.hostedGlass, "\(step): card \(i)-\(j) has no glass")
                    XCTAssertNotNil(view.element(id: "t\(i)-\(j)")?.renderObject, "\(step): text \(i)-\(j) is not drawn")
                }
            }
        }
        check("open")
        var offset: CGFloat = 0
        for k in 0..<60 {
            offset += 37
            view.scroll(scroll, toOffset: offset, animated: false)
            check("down \(k)")
        }
        for k in 0..<30 {
            offset -= 71
            view.scroll(scroll, toOffset: offset, animated: false)
            check("up \(k)")
        }
        view.scroll(scroll, toOffset: 4000, animated: false)
        check("jump")
        view.scroll(scroll, toOffset: 0, animated: false)
        check("top")
    }

    private enum GridResize { case none, paired, dataDuringResize }

    private func giftGridDrawsEveryVisibleCard(lazy: Bool, resize: GridResize = .none) throws {
        let wasLazy = Renderer.lazyHostedGlass
        Renderer.lazyHostedGlass = lazy
        defer { Renderer.lazyHostedGlass = wasLazy }
        let view = try makeView("""
        state items = []
        ScrollView {
            List(spacing: 0) {
                Rect().frame(height: 200).fillWidth()
                LazyGrid(columns: 3, spacing: 10, rowSpacing: 10) {
                    for g in items key g.id {
                        ZStack(alignment: .topLeading) {
                            Rect().frame(width: 100, height: 150).glass(radius: 16).id("g\\(g.id)")
                            VStack(spacing: 0) { Text("t\\(g.id)").id("t\\(g.id)") }.frame(width: 100, height: 150)
                            VStack(spacing: 0) {
                                ZStack { Text("p\\(g.id)") }.frame(width: 60, height: 24).glass(radius: 999, tintAlpha: 0.2).id("p\\(g.id)")
                            }.justify(.end).padding(bottom: 10).frame(width: 100, height: 150)
                        }.frame(width: 100, height: 150).transition("bounce").id("c\\(g.id)")
                    }
                }.frame(width: 320).margin(leading: 16)
                Rect().frame(height: 10).fillWidth()
            }
        }.frame(width: 400, height: 300).id("scroll")
        """, grouping: false)
        func items(_ n: Int) -> Value { .list((0..<n).map { .record(["id": .int($0)]) }) }
        var count = 150
        switch resize {
        case .none:
            view.runtime.set("items", items(count))
            view.updateNow()
        case .paired:
            view.runtime.set("items", items(count))
            view.updateNow()
            view.viewWillStartLiveResize()
            for h in stride(from: CGFloat(240), through: 300, by: 6) { view.setFrameSize(NSSize(width: 400, height: h)) }
            view.viewDidEndLiveResize()
        case .dataDuringResize:
            view.viewWillStartLiveResize()
            view.setFrameSize(NSSize(width: 400, height: 240))
            view.runtime.set("items", items(count))
            view.updateNow()
            for h in stride(from: CGFloat(246), through: 300, by: 6) { view.setFrameSize(NSSize(width: 400, height: h)) }
            view.viewDidEndLiveResize()
        }
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let root = view.renderer.root
        func shown(_ l: CALayer) -> Bool {
            var c: CALayer? = l
            while let x = c {
                if x === root { return true }
                if x.isHidden || x.opacity == 0 { return false }
                c = x.superlayer
            }
            return false
        }
        var failures = 0
        func check(_ step: String, fresh: Set<Int> = []) {
            let top = scroll.scrollOffset.y
            for i in 0..<count {
                let y = 200 + CGFloat(i / 3) * 160
                guard y + 150 > top, y < top + 300 else { continue }
                var problems: [String] = []
                if let card = view.element(id: "c\(i)"), let l = card.renderObject as? LoomLayer {
                    if !shown(l) { problems.append("not attached") }
                    if !fresh.contains(i), l.animation(forKey: "appear") != nil || l.animation(forKey: "appearOpacity") != nil { problems.append("plays the appear transition") }
                    if l.surface?.hostedGlass == nil, (view.element(id: "g\(i)")?.renderObject as? LoomLayer)?.surface?.hostedGlass == nil { problems.append("no glass") }
                } else {
                    problems.append("no layer")
                }
                if view.element(id: "t\(i)")?.renderObject == nil { problems.append("text not drawn") }
                if !problems.isEmpty {
                    failures += 1
                    if failures <= 12 { XCTFail("\(step) (top \(top)): card \(i) \(problems.joined(separator: ", "))") }
                }
            }
        }
        check("open")
        var offset: CGFloat = 0
        for k in 0..<40 {
            offset += [12, 40, 90, 140, 180, 140, 90, 40][k % 8]
            view.scroll(scroll, by: offset - scroll.scrollOffset.y)
            check("fling down \(k)")
        }
        for k in 0..<12 {
            view.scroll(scroll, by: -[150, 120, 60, 20][k % 4])
            check("reverse \(k)")
        }
        for k in 0..<12 {
            view.scroll(scroll, by: [200, 160, 80, 30][k % 4])
            check("down again \(k)")
        }
        view.scroll(scroll, by: 4800)
        check("jump down")
        view.updateNow()
        check("jump down settled")
        let bottom = scroll.contentSize.height - 300
        view.scroll(scroll, by: bottom - scroll.scrollOffset.y)
        check("end")
        let old = count
        count = 210
        view.runtime.set("items", items(count))
        view.updateNow()
        check("page appended", fresh: Set(old..<count))
        for k in 0..<20 {
            view.scroll(scroll, by: [160, 120, 60][k % 3])
            check("into the new page \(k)", fresh: Set(old..<count))
        }
        view.scroll(scroll, by: -3000)
        check("jump up")
        view.updateNow()
        check("jump up settled")
        view.scroll(scroll, by: -scroll.scrollOffset.y)
        check("top")
        view.updateNow()
        check("top settled")
        XCTAssertEqual(failures, 0, "cards without content")
    }

    func testLazyGridInAListRedrawsItsRowsWhenAJumpLandsOnRowsItAlreadyRealized() throws {
        for target: CGFloat in [0, 100, 199] {
            let view = try makeView("""
            state items = []
            ScrollView {
                List(spacing: 0) {
                    Rect().frame(height: 200).fillWidth()
                    LazyGrid(columns: 3, spacing: 10, rowSpacing: 10) {
                        for g in items key g.id {
                            ZStack { Text("t\\(g.id)") }.frame(width: 100, height: 150).transition("bounce").id("c\\(g.id)")
                        }
                    }.frame(width: 320).margin(leading: 16)
                }
            }.frame(width: 400, height: 300).id("scroll")
            """, grouping: false)
            view.runtime.set("items", .list((0..<150).map { .record(["id": .int($0)]) }))
            view.updateNow()
            let scroll = try XCTUnwrap(view.element(id: "scroll"))
            view.scroll(scroll, by: 6000)
            view.scroll(scroll, by: target - scroll.scrollOffset.y)
            for i in 0..<3 {
                let l = try XCTUnwrap(view.element(id: "c\(i)")?.renderObject as? LoomLayer, "target \(target): card \(i) is not drawn")
                XCTAssertNil(l.animation(forKey: "appear"), "target \(target): card \(i) plays its insert transition on scroll")
            }
        }
    }

    func testGiftGridDrawsEveryVisibleCardWithLazyGlass() throws {
        try giftGridDrawsEveryVisibleCard(lazy: true)
    }

    func testGiftGridDrawsEveryVisibleCardWithEagerGlass() throws {
        try giftGridDrawsEveryVisibleCard(lazy: false)
    }

    func testGiftGridDrawsEveryVisibleCardAfterALiveResize() throws {
        try giftGridDrawsEveryVisibleCard(lazy: false, resize: .paired)
    }

    func testGiftGridDrawsEveryVisibleCardWhenItsDataArrivesDuringALiveResize() throws {
        try giftGridDrawsEveryVisibleCard(lazy: false, resize: .dataDuringResize)
    }

    func testBakedGlassDrawsOneSharedBitmapAndHostsNoGlassView() throws {
        let view = try makeView("""
        HStack(spacing: 10) {
            Rect().frame(width: 100, height: 150).glass(radius: 16, look: "baked").id("a")
            Rect().frame(width: 100, height: 150).glass(radius: 16, look: "baked").id("b")
            Rect().frame(width: 80, height: 120).glass(radius: 16, look: "baked").id("c")
            ZStack { Text("1") }.frame(width: 60, height: 24).glass(radius: 999, tint: [1, 0.9, 0.7], look: "baked").id("pill")
        }.glassGroup()
        """)
        func baked(_ id: String) throws -> CALayer {
            let l = try layer(view, id)
            XCTAssertNil(l.surface?.hostedGlass, id)
            XCTAssertNil(l.surface?.glass, id)
            let b = try XCTUnwrap(l.sublayers?.first as? LoomBakedGlassLayer, id)
            XCTAssertTrue(b === l.surface?.baked, id)
            return b
        }
        let a = try baked("a"), b = try baked("b"), c = try baked("c"), pill = try baked("pill")
        XCTAssertNotNil(a.contents)
        XCTAssertTrue(a.contents as CFTypeRef? === b.contents as CFTypeRef?)
        XCTAssertTrue(a.contents as CFTypeRef? === c.contents as CFTypeRef?, "one nine-slice bitmap serves every size")
        XCTAssertFalse(a.contents as CFTypeRef? === pill.contents as CFTypeRef?)
        XCTAssertEqual(a.frame, CGRect(x: -LoomBakedGlass.pad, y: -LoomBakedGlass.pad, width: 100 + 2 * LoomBakedGlass.pad, height: 150 + 2 * LoomBakedGlass.pad))
        XCTAssertTrue(groups.allSatisfy { $0.members.isEmpty })
        XCTAssertFalse(view.subviews.contains { $0 is LoomGlassHostView })
    }

    func testBakedGlassGoesAwayWhenTheElementDropsGlass() throws {
        let view = try makeView("""
        state on = true
        Rect().frame(width: 100, height: 150).glass(radius: 16, look: on ? "baked" : "live").id("a")
        """)
        let l = try layer(view, "a")
        XCTAssertNotNil(l.surface?.baked)
        view.runtime.set("on", .bool(false))
        view.updateNow()
        XCTAssertNil(l.surface?.baked)
        XCTAssertFalse(l.sublayers?.contains { $0 is LoomBakedGlassLayer } ?? false)
        XCTAssertNotNil(l.surface?.hostedGlass)
    }

    private func event(_ view: LoomView, _ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                           windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                           clickCount: 1, pressure: 1)!
    }

    private func center(_ view: LoomView, _ id: String) throws -> CGPoint {
        let element = try XCTUnwrap(view.element(id: id))
        let rect = view.rect(of: element)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    private func interactiveGlass(spacing: Int = 5, modifiers: String = "") throws -> LoomView {
        try makeView("""
        state width = 40
        state faded = false
        state dark = false
        ZStack {
            ZStack {}.frame(width: width, height: 40)
                .glass(radius: 16, appearance: dark ? "dark" : "light", interactive: true)
                .onTap { }\(modifiers).id("member")
        }.frame(width: 200, height: 100).glassGroup(spacing: \(spacing)).id("group")
        """)
    }

    func testInteractivePressAndDragKeepTheBlendingMemberAndPlacement() throws {
        let view = try interactiveGlass()
        let group = try groupSlot(view)
        let member = try glass(view, "member")
        let layer = try layer(view, "member")
        let tier = try XCTUnwrap(member.group)
        let host = try XCTUnwrap(tier.group as? FakeGroup)
        let walks = group.membershipWalks
        let frame = member.placed
        let count = host.placements.count
        let point = try center(view, "member")

        view.mouseDown(with: event(view, .leftMouseDown, point))
        XCTAssertTrue(member.group === tier)
        XCTAssertEqual(group.membershipWalks, walks)
        XCTAssertEqual(member.placed, frame)
        XCTAssertEqual(host.placements.count, count)
        let down = try XCTUnwrap(host.presses.last)
        XCTAssertEqual(down.glass, ObjectIdentifier(member.glass))
        XCTAssertEqual(down.spring, .liftOn)
        XCTAssertTrue(CATransform3DEqualToTransform(down.transform, try XCTUnwrap(layer.pressTransform)))

        view.updateNow()
        view.renderer.render(view.runtime.root, removed: [], animation: 0)
        XCTAssertTrue(member.group === tier)
        XCTAssertEqual(group.membershipWalks, walks)
        XCTAssertEqual(member.placed, frame)
        XCTAssertEqual(host.placements.count, count)

        let drag = CGPoint(x: point.x + 8, y: point.y + 5)
        view.mouseDragged(with: event(view, .leftMouseDragged, drag))
        let dragged = try XCTUnwrap(host.presses.last)
        XCTAssertNil(dragged.spring)
        XCTAssertTrue(CATransform3DEqualToTransform(dragged.transform, try XCTUnwrap(layer.pressTransform)))
        view.mouseUp(with: event(view, .leftMouseUp, drag))
        let released = try XCTUnwrap(host.presses.last)
        XCTAssertTrue(CATransform3DIsIdentity(released.transform))
        XCTAssertEqual(released.spring, .liftOff)
        XCTAssertNil(member.pressTransform)
        XCTAssertEqual(member.placed, frame)
        XCTAssertEqual(host.placements.count, count)
    }

    func testInteractivePressPreservesTheTranslatedMemberFrameAndAnchor() throws {
        let view = try interactiveGlass(modifiers: ".offsetX(6)")
        let member = try glass(view, "member")
        let host = try XCTUnwrap(member.group?.group as? FakeGroup)
        let frame = member.placed
        let point = try center(view, "member")
        view.mouseDown(with: event(view, .leftMouseDown, point))
        view.updateNow()
        let press = try XCTUnwrap(try layer(view, "member").pressTransform)
        let target = try XCTUnwrap(host.presses.last).transform
        XCTAssertEqual(target.m41, press.m41 + (press.m11 - 1) * 6, accuracy: 0.000001)
        XCTAssertEqual(member.placed, frame)
        view.mouseUp(with: event(view, .leftMouseUp, point))
    }

    func testLeavingTheGroupResetsTheHeldPressBeforeRemovingGlass() throws {
        let view = try interactiveGlass(modifiers: ".opacity(faded ? 0.5 : 1)")
        let member = try glass(view, "member")
        let host = try XCTUnwrap(member.group?.group as? FakeGroup)
        let point = try center(view, "member")
        view.mouseDown(with: event(view, .leftMouseDown, point))
        view.runtime.set("faded", .bool(true))
        view.updateNow()
        XCTAssertEqual(Array(host.calls.suffix(2)), ["press", "remove"])
        let reset = try XCTUnwrap(host.presses.last)
        XCTAssertEqual(reset.glass, ObjectIdentifier(member.glass))
        XCTAssertTrue(CATransform3DIsIdentity(reset.transform))
        XCTAssertNil(reset.spring)
        XCTAssertNil(member.pressTransform)
        XCTAssertNil(member.group)
        view.mouseUp(with: event(view, .leftMouseUp, point))
    }

    func testAppearanceReplacementCarriesTheHeldPressToTheNewGhost() throws {
        let view = try interactiveGlass()
        let old = try glass(view, "member")
        let host = try XCTUnwrap(old.group?.group as? FakeGroup)
        let frame = old.placed
        let point = try center(view, "member")
        view.mouseDown(with: event(view, .leftMouseDown, point))
        let held = try XCTUnwrap(old.pressTransform)
        view.runtime.set("dark", .bool(true))
        view.updateNow()

        let replacement = try glass(view, "member")
        XCTAssertFalse(old === replacement)
        XCTAssertNil(old.pressTransform)
        XCTAssertEqual(replacement.placed, frame)
        let replay = try XCTUnwrap(host.presses.last)
        XCTAssertEqual(replay.glass, ObjectIdentifier(replacement.glass))
        XCTAssertNil(replay.spring)
        XCTAssertTrue(CATransform3DEqualToTransform(replay.transform, held))
        view.mouseUp(with: event(view, .leftMouseUp, point))
    }

    func testPressScaleSpringsCenteredAndOffCenterGlassWithoutPlacement() throws {
        let view = try makeView("""
        ZStack {
            ZStack {
                ZStack {}.frame(width: 20, height: 20).glass(radius: 10).id("centered")
                ZStack {}.frame(width: 20, height: 20).glass(radius: 10).offsetX(28).offsetY(12).id("offset")
            }.frame(width: 120, height: 80).pressScale(1.1).onTap { }.id("card")
        }.frame(width: 200, height: 100).glassGroup(spacing: 5).id("group")
        """)
        let card = try layer(view, "card")
        let centered = try glass(view, "centered")
        let offset = try glass(view, "offset")
        let host = try XCTUnwrap(centered.group?.group as? FakeGroup)
        XCTAssertTrue(offset.group === centered.group)
        let centerFrame = centered.placed, offsetFrame = offset.placed
        let placements = host.placements.count
        let point = try center(view, "card")
        view.mouseDown(with: event(view, .leftMouseDown, point))
        XCTAssertEqual(host.presses.count, 2)
        let first = try XCTUnwrap(host.presses.first { $0.glass == ObjectIdentifier(centered.glass) })
        XCTAssertTrue(CATransform3DEqualToTransform(first.transform, CATransform3DMakeScale(1.1, 1.1, 1)))
        XCTAssertEqual(first.spring, .pressScale)
        let second = try XCTUnwrap(host.presses.first { $0.glass == ObjectIdentifier(offset.glass) })
        XCTAssertEqual(second.transform.m41, 0.1 * (offsetFrame.midX - centerFrame.midX), accuracy: 0.000001)
        XCTAssertEqual(second.transform.m42, 0.1 * (offsetFrame.midY - centerFrame.midY), accuracy: 0.000001)
        XCTAssertEqual(second.spring, .pressScale)
        view.renderer.pressGlassGroups(card, scale: 1.1, on: true)
        XCTAssertEqual(host.presses.count, 2)
        view.mouseUp(with: event(view, .leftMouseUp, point))
        XCTAssertEqual(host.presses.count, 4)
        for release in host.presses.suffix(2) {
            XCTAssertTrue(CATransform3DIsIdentity(release.transform))
            XCTAssertEqual(release.spring, .pressScale)
        }
        XCTAssertEqual(centered.placed, centerFrame)
        XCTAssertEqual(offset.placed, offsetFrame)
        XCTAssertEqual(host.placements.count, placements)
    }

    func testNonBlendingPressSpringsThePlacedBoundsAndPosition() throws {
        let view = try makeView("""
        ZStack {
            ZStack {
                ZStack {}.frame(width: 20, height: 20).glass(radius: 10).offsetX(28).id("offset")
            }.frame(width: 120, height: 80).pressScale(1.1).onTap { }.id("card")
        }.frame(width: 200, height: 100).glassGroup(spacing: 0).id("group")
        """)
        let card = try layer(view, "card")
        let member = try glass(view, "offset")
        let host = try XCTUnwrap(member.group?.group as? FakeGroup)
        let original = member.placed
        let anchor = card.convert(CGPoint(x: card.bounds.midX, y: card.bounds.midY), to: try layer(view, "group"))
        let placements = host.placements.count
        view.renderer.pressGlassGroups(card, scale: 1.1, on: true)
        XCTAssertEqual(member.placed.minX, anchor.x + (original.minX - anchor.x) * 1.1, accuracy: 0.0001)
        XCTAssertEqual(member.placed.width, original.width * 1.1, accuracy: 0.0001)
        let ghost = try XCTUnwrap(member.placedLayers.first)
        XCTAssertTrue(ghost.animation(forKey: "loom.glassGroupPress.bounds") is CASpringAnimation)
        XCTAssertTrue(ghost.animation(forKey: "loom.glassGroupPress.position") is CASpringAnimation)
        view.renderer.pressGlassGroups(card, scale: 1.1, on: true)
        XCTAssertEqual(host.placements.count, placements + 1)
        view.renderer.pressGlassGroups(card, scale: 1.1, on: false)
        XCTAssertEqual(member.placed, original)
        XCTAssertEqual(host.placements.count, placements + 2)
        XCTAssertTrue(host.presses.isEmpty)
    }

    func testPressScaleSpringSettlesInThreeTenthsOfASecond() {
        let spring = LoomSpring.pressScale
        let animation = CASpringAnimation(keyPath: "transform")
        animation.mass = spring.mass
        animation.stiffness = spring.stiffness
        animation.damping = spring.damping
        XCTAssertEqual(animation.settlingDuration, 0.3, accuracy: 0.02)
    }

    func testInteractiveGlassStaysStandaloneAtZeroSpacing() throws {
        let view = try interactiveGlass(spacing: 0)
        let member = try glass(view, "member")
        XCTAssertNil(member.group)
        XCTAssertTrue(member.layer?.superlayer === (try layer(view, "member")))
        let point = try center(view, "member")
        view.mouseDown(with: event(view, .leftMouseDown, point))
        XCTAssertNotNil(try layer(view, "member").pressTransform)
        XCTAssertNil(member.group)
        view.mouseUp(with: event(view, .leftMouseUp, point))
    }

    func testDisablingAHeldInteractiveParentJoinsItsChildAtTheUnpressedFrame() throws {
        let view = try makeView("""
        state interactive = true
        ZStack {
            ZStack {
                ZStack {}.frame(width: 20, height: 20).glass(radius: 10).offsetX(15).id("child")
            }.frame(width: 60, height: 40).glass(radius: 16, interactive: interactive).onTap { }.id("parent")
        }.frame(width: 200, height: 100).glassGroup(spacing: 5).id("group")
        """)
        let child = try glass(view, "child")
        let parent = try layer(view, "parent")
        let childLayer = try layer(view, "child")
        let group = try layer(view, "group")
        let unpressed = view.renderer.snap(childLayer.convert(childLayer.bounds, to: group))
        let point = try center(view, "parent")
        XCTAssertNil(child.group)
        view.mouseDown(with: event(view, .leftMouseDown, point))
        XCTAssertNotNil(parent.pressTransform)
        view.runtime.set("interactive", .bool(false))
        view.updateNow()

        try assertOrder(["parent", "child"], in: view)
        XCTAssertEqual(child.placed, unpressed)
        XCTAssertNil(child.pressTransform)
        XCTAssertNil(parent.pressTransform)
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: point.x + 6, y: point.y)))
        XCTAssertNil(child.pressTransform)
        XCTAssertEqual(child.placed, unpressed)
        view.mouseUp(with: event(view, .leftMouseUp, point))
    }

    func testGlassGroupCompilesWithAndWithoutSpacing() throws {
        for (source, spacing) in [("VStack { VStack { Text(\"x\") }.glassGroup().id(\"v\") }", 0.0), ("VStack { VStack { Text(\"x\") }.glassGroup(spacing: 6).id(\"v\") }", 6.0), ("VStack { VStack { Text(\"x\") }.glassGroup(3).id(\"v\") }", 3.0)] {
            let view = try makeView(source)
            var found: Element?
            view.runtime.root.forEachDescendant { if found == nil, $0.style.id == "v" { found = $0 } }
            XCTAssertEqual(found?.style.glassGroup, CGFloat(spacing), source)
        }
    }

    private func resizingGlass(spacing: Int = 5, animation: String = ".animation(duration: 0.6, curve: \"easeOut\")") throws -> LoomView {
        try makeView("""
        state width = 40
        ZStack(alignment: .topLeading) {
            ZStack {}.frame(width: width, height: 40).glass(radius: 16)\(animation).id("member")
        }.frame(width: 200, height: 80).glassGroup(spacing: \(spacing)).id("group")
        """)
    }

    func testMemberResizeAndInterruptionKeepOneGhostAndTheImmediateDestination() throws {
        let view = try resizingGlass(animation: """
        .animation(duration: width == 80 ? 0.6 : 0.3, curve: width == 80 ? "linear" : "easeOut")
        """)
        let group = try XCTUnwrap(groups.first)
        let member = try glass(view, "member")
        let hosted = try XCTUnwrap(member.glass as? FakeGlass)
        hosted.updatedSizes.removeAll()
        XCTAssertNil(group.placements.last?.transition)
        view.runtime.set("width", .int(80))
        view.updateNow()
        let first = try XCTUnwrap(group.placements.last?.transition)
        XCTAssertEqual(first.duration, 0.6, accuracy: 0.001)
        view.runtime.set("width", .double(101.3))
        view.updateNow()
        let second = try XCTUnwrap(group.placements.last?.transition)
        XCTAssertEqual(second.duration, 0.3, accuracy: 0.001)
        var point: [Float] = [0, 0]
        second.timingFunction.getControlPoint(at: 2, values: &point)
        XCTAssertEqual(point, [0.58, 1])
        XCTAssertTrue(try glass(view, "member") === member)
        XCTAssertEqual(group.removed, 0)
        XCTAssertTrue(hosted.updatedSizes.isEmpty)
        let immediate = try resizingGlass(animation: "")
        immediate.runtime.set("width", .double(101.3))
        immediate.updateNow()
        XCTAssertEqual(member.placed, try glass(immediate, "member").placed)
        XCTAssertEqual(member.placed.width * view.renderer.scale, (member.placed.width * view.renderer.scale).rounded())
    }

    private func widthResizingGroup() throws -> LoomView {
        try makeView("""
        state width = 200
        state height = 80
        state x = 0
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ZStack {}.frame(width: 40, height: 40).glass(radius: 16).margin(leading: x).animation(duration: 0, curve: "easeOut").id("left")
                ZStack {}.frame(width: 40, height: 40).glass(radius: 16).margin(leading: width - 52).animation(duration: 0, curve: "easeOut").id("right")
            }.frame(width: width, height: height).glassGroup(spacing: 5).id("group")
        }
        """)
    }

    func testGroupResizePlacesOnlyMovedMembersAndNeverDefersAZeroDurationMove() throws {
        let view = try widthResizingGroup()
        let clock = PlacementClock(view.renderer)
        let group = try XCTUnwrap(groups.first)
        let left = try glass(view, "left")
        let right = try glass(view, "right")
        let leftPlaced = left.placed
        let placements = group.placements.count

        view.runtime.set("width", .int(160))
        view.updateNow()

        XCTAssertEqual(group.placements.count, placements + 1)
        XCTAssertEqual(group.placements.last?.frame, right.placed)
        XCTAssertNil(group.placements.last?.transition)
        XCTAssertEqual(right.placed, CGRect(x: 108, y: 0, width: 40, height: 40))
        XCTAssertEqual(left.placed, leftPlaced)
        XCTAssertNil(right.pendingPlacement)
        XCTAssertNil(clock.work)

        view.runtime.set("height", .int(81))
        view.updateNow()
        XCTAssertEqual(group.placements.count, placements + 1)
    }

    func testPanelWidthChangeKeepsGlassAndTextResources() throws {
        let view = try makeView("""
        state panelWidth = 190
        ZStack(alignment: .topLeading) {
            ZStack {}.frame(width: 40, height: 40).glass(radius: 20).id("bar")
            ZStack {
                Text("Add Contact").lineLimit(1).id("title")
            }.frame(width: panelWidth, height: 36).glass(radius: 20).margin(top: 50).id("panel")
        }.frame(width: 200, height: 90).glassGroup(spacing: 5).id("group")
        """)
        let group = try XCTUnwrap(groups.first)
        let panel = try glass(view, "panel")
        let native = try XCTUnwrap(panel.glass as? FakeGlass)
        let title = try XCTUnwrap(view.element(id: "title"))
        let textBox = try XCTUnwrap(title.textLayout)
        let createdLayers = view.metrics.createdLayers
        let shapeCount = view.metrics.textLayouts
        let layouts = group.layouts
        let placements = group.placements.count
        let configurations = native.updatedSizes.count
        let clock = PlacementClock(view.renderer)

        view.runtime.set("panelWidth", .int(150))
        view.updateNow()

        XCTAssertTrue(try glass(view, "panel") === panel)
        XCTAssertNil(panel.standaloneHost)
        XCTAssertEqual(group.placements.count, placements + 1)
        XCTAssertEqual(group.placements.last?.frame, CGRect(x: 0, y: 50, width: 150, height: 36))
        XCTAssertNil(group.placements.last?.transition)
        XCTAssertNil(clock.work)
        XCTAssertEqual(group.layouts, layouts)
        XCTAssertEqual(native.updatedSizes.count, configurations)
        XCTAssertTrue(title.textLayout === textBox)
        XCTAssertEqual(view.metrics.textLayouts, shapeCount)
        XCTAssertEqual(view.metrics.createdLayers, createdLayers)
    }

    func testWidthOnlyGroupResizeKeepsTheContainerWhileEveryMemberFits() throws {
        let view = try widthResizingGroup()
        let group = try XCTUnwrap(groups.first)
        let tier = try XCTUnwrap(groupSlot(view).tiers.first)
        XCTAssertEqual(group.size, CGSize(width: 200, height: 80))
        let layouts = group.layouts

        view.runtime.set("width", .int(160))
        view.updateNow()
        XCTAssertEqual(group.layouts, layouts)
        XCTAssertEqual(group.size, CGSize(width: 200, height: 80))
        XCTAssertEqual(tier.host.frame, CGRect(x: 0, y: 0, width: 200, height: 80))
        XCTAssertEqual(tier.pendingSize, CGSize(width: 160, height: 80))

        view.runtime.set("width", .int(180))
        view.updateNow()
        XCTAssertEqual(group.layouts, layouts)
        XCTAssertEqual(group.size, CGSize(width: 200, height: 80))

        view.runtime.set("width", .int(200))
        view.updateNow()
        XCTAssertEqual(group.layouts, layouts)
        XCTAssertNil(tier.pendingSize)

        view.runtime.set("width", .int(240))
        view.updateNow()
        XCTAssertEqual(group.layouts, layouts + 1)
        XCTAssertEqual(group.size, CGSize(width: 240, height: 80))
        XCTAssertEqual(tier.host.frame, CGRect(x: 0, y: 0, width: 240, height: 80))
        XCTAssertNil(tier.pendingSize)

        view.runtime.set("height", .int(90))
        view.updateNow()
        XCTAssertEqual(group.layouts, layouts + 2)
        XCTAssertEqual(group.size, CGSize(width: 240, height: 90))
    }

    func testWidthOnlyGroupResizeLaysOutTheContainerWhenAMemberLeavesTheKeptBounds() throws {
        let view = try widthResizingGroup()
        let group = try XCTUnwrap(groups.first)
        let tier = try XCTUnwrap(groupSlot(view).tiers.first)
        let layouts = group.layouts

        view.runtime.set("width", .int(100))
        view.updateNow()
        XCTAssertEqual(group.layouts, layouts)
        XCTAssertEqual(tier.pendingSize, CGSize(width: 100, height: 80))

        view.runtime.set("x", .int(50))
        view.updateNow()
        XCTAssertEqual(group.layouts, layouts)
        XCTAssertEqual(tier.pendingSize, CGSize(width: 100, height: 80))

        view.runtime.set("x", .int(70))
        view.updateNow()
        XCTAssertEqual(try glass(view, "left").placed, CGRect(x: 70, y: 0, width: 40, height: 40))
        XCTAssertEqual(group.layouts, layouts + 1)
        XCTAssertEqual(group.size, CGSize(width: 100, height: 80))
        XCTAssertNil(tier.pendingSize)
    }

    func testFreshJoinBeforeDelayedAncestorMotionStartsInGroupSpace() throws {
        let view = try makeView("""
        state shown = false
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if shown { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("member") }
            }.frame(width: 90, height: 60).animation(duration: 1, curve: "linear").id("parent")
        }.frame(width: 200, height: 100).glassGroup(spacing: 5).id("group")
        """)
        let clock = PlacementClock(view.renderer)
        let parent = try layer(view, "parent")
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: CGPoint(x: parent.position.x + 30, y: parent.position.y))
        move.duration = 2
        move.beginTime = parent.convertTime(clock.now, from: nil) + 0.5
        move.fillMode = .backwards
        move.isRemovedOnCompletion = false
        parent.add(move, forKey: "position")
        view.runtime.set("shown", .bool(true))
        view.updateNow()
        let host = try XCTUnwrap(groups.first)
        let member = try glass(view, "member")
        let initial = try XCTUnwrap(host.placements.first)
        XCTAssertNil(initial.transition)
        XCTAssertEqual(initial.frame.minX - member.placed.minX, 30, accuracy: 1)
        let memberLayer = try layer(view, "member")
        let group = try layer(view, "group")
        XCTAssertEqual(member.placed, view.renderer.snap(memberLayer.convert(memberLayer.bounds, to: group)))
        XCTAssertNotNil(member.pendingPlacement)
        clock.advance(by: 1)
        let duration = try XCTUnwrap(host.placements.last?.transition?.duration)
        XCTAssertEqual(duration, 1.5, accuracy: 0.0001)
    }

    func testFreshJoinSamplesRunningPositionButIgnoresRunningTransform() throws {
        final class DisplayedLayer: CALayer {
            var displayed: DisplayedLayer?

            override func presentation() -> Self? { displayed as? Self }
        }

        let group = CALayer()
        let parent = DisplayedLayer()
        let member = CALayer()
        parent.frame = CGRect(x: 10, y: 15, width: 90, height: 60)
        member.frame = CGRect(x: 5, y: 5, width: 40, height: 40)
        group.addSublayer(parent)
        parent.addSublayer(member)
        let displayed = DisplayedLayer()
        displayed.position = CGPoint(x: parent.position.x + 30, y: parent.position.y)
        displayed.transform = CATransform3DMakeTranslation(70, 0, 0)
        parent.displayed = displayed

        let now: CFTimeInterval = 100
        let move = CABasicAnimation(keyPath: "position")
        move.beginTime = parent.convertTime(now, from: nil) - 0.5
        move.duration = 2
        parent.add(move, forKey: "position")
        let transform = CABasicAnimation(keyPath: "transform")
        transform.beginTime = move.beginTime
        transform.duration = 5
        parent.add(transform, forKey: "transform")

        let renderer = Renderer(theme: .light, root: group)
        let placement = try XCTUnwrap(renderer.blendingGlassMotion(from: member, to: group, joining: true, now: now))
        XCTAssertEqual(placement.key, "position")
        XCTAssertEqual(placement.initialFrame, CGRect(x: 45, y: 20, width: 40, height: 40))
        XCTAssertEqual(try XCTUnwrap(placement.motion.transition(at: now)).duration, 1.5, accuracy: 0.0001)
    }

    func testFreshJoinStartsAtItsOwnMatchedPositionAndSize() throws {
        let view = try makeView("""
        state moved = false
        ZStack(alignment: .topLeading) {
            if moved {
                ZStack {}.frame(width: 80, height: 40).margin(leading: 70)
                    .glass(radius: 16).matchedGeometry("field").animation(duration: 0.5, curve: "easeOut").id("new")
            } else {
                ZStack {}.frame(width: 40, height: 40).glass(radius: 16).matchedGeometry("field").id("old")
            }
        }.frame(width: 200, height: 80).glassGroup(spacing: 5).id("group")
        """)
        let group = try XCTUnwrap(groups.first)
        let previous = try glass(view, "old").placed
        group.placements.removeAll()
        view.runtime.set("moved", .bool(true))
        view.updateNow()
        let new = try glass(view, "new")
        XCTAssertEqual(group.placements.count, 2)
        XCTAssertEqual(group.placements.first?.frame, previous)
        XCTAssertNil(group.placements.first?.transition)
        XCTAssertNotEqual(new.placed, previous)
        XCTAssertEqual(group.placements.last?.frame, new.placed)
        XCTAssertEqual(try XCTUnwrap(group.placements.last?.transition).duration, 0.5, accuracy: 0.001)
    }

    func testDelayedGroupAndAbsoluteBeginTimeUseLayerLocalTime() throws {
        let now: CFTimeInterval = 100
        let layer = CALayer()
        layer.timeOffset = 8
        let curve = LoomCurve(kind: .bezier(0.2, 0.3, 0.4, 1), duration: 1, delay: 0.25)
        let delayed = curve.animation(keyPath: "bounds", from: NSValue(rect: .zero))
        let inner = try XCTUnwrap(LoomGlassPlacementMotion.geometry(delayed))
        let grouped = try XCTUnwrap(LoomGlassPlacementMotion(delayed, geometry: inner, on: layer, now: now, justInstalled: true))
        XCTAssertEqual(grouped.start - now, 0.25, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(grouped.transition(at: now + 0.5)).duration, 0.75, accuracy: 0.0001)
        let absolute = CABasicAnimation(keyPath: "position")
        absolute.beginTime = layer.convertTime(now, from: nil) - 0.5
        absolute.duration = 2
        absolute.timingFunction = CAMediaTimingFunction(name: .easeIn)
        let running = try XCTUnwrap(LoomGlassPlacementMotion(absolute, geometry: absolute, on: layer, now: now, justInstalled: false))
        let rest = try XCTUnwrap(running.transition(at: now))
        XCTAssertEqual(rest.duration, 1.5, accuracy: 0.0001)
        var point: [Float] = [0, 0]
        rest.timingFunction.getControlPoint(at: 1, values: &point)
        XCTAssertGreaterThan(point[1], 0)
    }

    func testDelayedPlacementHoldsAndExitCancelsIt() throws {
        let view = try makeView("""
        state width = 40
        state shown = true
        ZStack(alignment: .topLeading) {
            if shown {
                ZStack {}.frame(width: width, height: 40).glass(radius: 16)
                    .animation(duration: 0.5, curve: "easeOut", delay: 0.1).id("member")
            }
        }.frame(width: 200, height: 80).glassGroup(spacing: 5).id("group")
        """)
        let group = try XCTUnwrap(groups.first)
        let member = try glass(view, "member")
        let clock = PlacementClock(view.renderer)
        view.runtime.set("width", .int(80))
        view.updateNow()
        let bounds = try XCTUnwrap(try layer(view, "member").animation(forKey: "bounds"))
        XCTAssertEqual(LoomGlassPlacementMotion.installationTime(of: bounds), clock.now)
        XCTAssertEqual(group.placements.last?.frame.width, 40)
        XCTAssertNotNil(member.pendingPlacement)
        XCTAssertEqual(try XCTUnwrap(clock.deadline) - clock.now, 0.1, accuracy: 0.0001)
        clock.advance(by: 0.05)
        XCTAssertEqual(group.placements.last?.frame.width, 40)
        clock.advance(by: 0.2)
        XCTAssertNil(member.pendingPlacement)
        XCTAssertEqual(group.placements.last?.frame.width, 80)
        XCTAssertEqual(try XCTUnwrap(group.placements.last?.transition).duration, 0.35, accuracy: 0.0001)
        view.runtime.set("width", .int(100))
        view.updateNow()
        let cancelled = try XCTUnwrap(member.pendingPlacement?.work)
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        XCTAssertNil(member.pendingPlacement)
        XCTAssertTrue(cancelled.isCancelled)
        clock.advance(by: 1)
        XCTAssertTrue(group.members.isEmpty)
        XCTAssertEqual(group.placements.last?.frame.width, 80)
    }

    func testInteractivePressKeepsDelayedPlacementAndItsRemainingCurve() throws {
        let view = try interactiveGlass(modifiers: ".animation(duration: 0.5, curve: \"easeOut\", delay: 0.1)")
        let member = try glass(view, "member")
        let host = try XCTUnwrap(member.group?.group as? FakeGroup)
        let clock = PlacementClock(view.renderer)
        let initial = member.placed
        view.runtime.set("width", .int(80))
        view.updateNow()
        let destination = member.placed
        let work = try XCTUnwrap(member.pendingPlacement?.work)
        let deadline = clock.deadline
        let count = host.placements.count
        let point = try center(view, "member")

        view.mouseDown(with: event(view, .leftMouseDown, point))
        XCTAssertTrue(member.pendingPlacement?.work === work)
        XCTAssertFalse(work.isCancelled)
        XCTAssertEqual(clock.deadline, deadline)
        XCTAssertEqual(host.placements.count, count)
        clock.advance(by: 0.05)
        XCTAssertEqual(host.placements.last?.frame, initial)
        clock.advance(by: 0.2)
        XCTAssertNil(member.pendingPlacement)
        XCTAssertEqual(host.placements.last?.frame, destination)
        XCTAssertEqual(destination.width, 80)
        XCTAssertEqual(try XCTUnwrap(host.placements.last?.transition).duration, 0.35, accuracy: 0.0001)
        view.mouseUp(with: event(view, .leftMouseUp, point))
    }

    func testDelayedOffCenterPressUsesHeldGhostAndAncestorAnchor() throws {
        let view = try makeView("""
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ZStack {}.frame(width: 20, height: 20).glass(radius: 10).id("member")
            }.frame(width: 80, height: 60).pressScale(1.1).onTap { }.id("card")
        }.frame(width: 200, height: 100).glassGroup(spacing: 5).id("group")
        """)
        let clock = PlacementClock(view.renderer)
        let group = try layer(view, "group")
        let card = try layer(view, "card")
        let child = try layer(view, "member")
        let member = try glass(view, "member")
        let host = try XCTUnwrap(member.group?.group as? FakeGroup)
        let oldAnchor = try XCTUnwrap(card.superlayer).convert(card.position, to: group)
        let oldFrame = member.placed
        view.renderer.glassMotionPassStart = clock.now
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, delta) in [(card, CGFloat(8)), (child, CGFloat(14))] {
            let animation = LoomCurve(kind: .timing("easeOut"), duration: 0.5, delay: 0.1)
                .animation(keyPath: "position", from: NSValue(point: layer.position))
            LoomGlassPlacementMotion.recordInstallation(of: animation, at: clock.now)
            layer.position.x += delta
            layer.add(animation, forKey: "position")
        }
        CATransaction.commit()
        view.renderer.placeGlassGroups(blendingOnly: true)
        view.renderer.glassMotionPassStart = nil
        let work = try XCTUnwrap(member.pendingPlacement?.work)
        let destination = member.placed
        XCTAssertEqual(destination.midX - oldFrame.midX, 22, accuracy: 0.0001)
        let count = host.placements.count

        clock.advance(by: 0.05)
        let point = try center(view, "card")
        view.mouseDown(with: event(view, .leftMouseDown, point))
        let held = try XCTUnwrap(host.presses.last).transform
        XCTAssertEqual(held.m41, 0.1 * (oldFrame.midX - oldAnchor.x), accuracy: 0.000001)
        XCTAssertEqual(held.m42, 0.1 * (oldFrame.midY - oldAnchor.y), accuracy: 0.000001)
        XCTAssertEqual(host.placements.count, count)
        XCTAssertTrue(member.pendingPlacement?.work === work)
        XCTAssertFalse(work.isCancelled)
        clock.advance(by: 0.2)
        XCTAssertEqual(host.placements.last?.frame, destination)
        XCTAssertEqual(try XCTUnwrap(host.placements.last?.transition).duration, 0.35, accuracy: 0.0001)
        XCTAssertTrue(CATransform3DEqualToTransform(try XCTUnwrap(member.pressTransform), held))
        let resolved = host.placements.count
        view.mouseUp(with: event(view, .leftMouseUp, point))
        XCTAssertEqual(host.placements.count, resolved)
        XCTAssertNil(member.pressTransform)
    }

    func testGeometryChangesUseTheSamePlacementCurveDuringAnInteractivePress() throws {
        func resize(pressed: Bool, modifiers: String) throws -> (CGRect, LoomGlassTransition) {
            let view = try interactiveGlass(modifiers: modifiers)
            let clock = PlacementClock(view.renderer)
            let member = try glass(view, "member")
            let host = try XCTUnwrap(member.group?.group as? FakeGroup)
            let point = try center(view, "member")
            if pressed { view.mouseDown(with: event(view, .leftMouseDown, point)) }
            view.runtime.set("width", .int(80))
            view.updateNow()
            let placement = try XCTUnwrap(host.placements.last)
            if pressed { view.mouseUp(with: event(view, .leftMouseUp, point)) }
            XCTAssertNil(clock.work)
            return (placement.frame, try XCTUnwrap(placement.transition))
        }

        for animation in [".animation(duration: 0.5, curve: \"easeOut\")", ".animation(spring: 0.4, bounce: 0.2)"] {
            let (normalFrame, normalCurve) = try resize(pressed: false, modifiers: animation)
            let (pressedFrame, pressedCurve) = try resize(pressed: true, modifiers: animation)
            XCTAssertEqual(pressedFrame, normalFrame)
            XCTAssertEqual(pressedCurve.duration, normalCurve.duration, accuracy: 0.000001)
            for i in [1, 2] {
                var normal: [Float] = [0, 0], pressed: [Float] = [0, 0]
                normalCurve.timingFunction.getControlPoint(at: i, values: &normal)
                pressedCurve.timingFunction.getControlPoint(at: i, values: &pressed)
                XCTAssertEqual(pressed, normal)
            }
        }
    }

    func testInteractivePressEventsNeverSchedulePlacement() throws {
        let view = try interactiveGlass(modifiers: ".animation(duration: 0.5, curve: \"easeOut\", delay: 0.1)")
        let clock = PlacementClock(view.renderer)
        let member = try glass(view, "member")
        let host = try XCTUnwrap(member.group?.group as? FakeGroup)
        let count = host.placements.count
        let point = try center(view, "member")
        let dragged = CGPoint(x: point.x + 5, y: point.y + 2)
        view.mouseDown(with: event(view, .leftMouseDown, point))
        view.mouseDragged(with: event(view, .leftMouseDragged, dragged))
        view.mouseUp(with: event(view, .leftMouseUp, dragged))
        XCTAssertEqual(host.presses.count, 3)
        XCTAssertEqual(host.placements.count, count)
        XCTAssertNil(clock.work)
        XCTAssertNil(clock.deadline)
    }

    func testNonUnitLayerAndAnimationSpeedsPlaceImmediately() throws {
        for (layerSpeed, animationSpeed): (Float, Float) in [(0, 1), (0.5, 1), (1, 0), (1, 0.5)] {
            let view = try resizingGlass(animation: "")
            let clock = PlacementClock(view.renderer)
            let layer = try layer(view, "member")
            let group = try XCTUnwrap(groups.last)
            layer.speed = layerSpeed
            view.renderer.glassMotionPassStart = clock.now
            let animation = CABasicAnimation(keyPath: "bounds")
            animation.fromValue = NSValue(rect: layer.bounds)
            animation.duration = 1
            animation.speed = animationSpeed
            LoomGlassPlacementMotion.recordInstallation(of: animation, at: clock.now)
            layer.add(animation, forKey: "testBounds")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.bounds.size.width = 100
            CATransaction.commit()
            view.renderer.placeGlassGroups(blendingOnly: true)
            view.renderer.glassMotionPassStart = nil
            XCTAssertNil(group.placements.last?.transition)
            XCTAssertEqual(group.placements.last?.frame.width, 100)
        }
    }

    func testChangedSpeedDuringDelayPlacesImmediately() throws {
        let view = try resizingGlass(animation: ".animation(duration: 0.5, curve: \"easeOut\", delay: 0.1)")
        let group = try XCTUnwrap(groups.first)
        let member = try glass(view, "member")
        let clock = PlacementClock(view.renderer)
        view.runtime.set("width", .int(80))
        view.updateNow()
        XCTAssertNotNil(member.pendingPlacement)
        try layer(view, "member").speed = 0
        clock.advance(by: 0.1)
        XCTAssertNil(member.pendingPlacement)
        XCTAssertNil(group.placements.last?.transition)
        XCTAssertEqual(group.placements.last?.frame.width, 80)
    }

    func testThemeRecolorRefreshesTheHeldFrameWithoutStartingDelayedMotion() throws {
        let view = try makeView("""
        state width = 40
        ZStack(alignment: .topLeading) {
            ZStack {}.frame(width: width, height: 80).glass(radius: 50, tint: "accent")
                .animation(duration: 0.5, curve: "easeOut", delay: 0.1).id("member")
        }.frame(width: 200, height: 100).glassGroup(spacing: 5).id("group")
        """)
        let group = try XCTUnwrap(groups.first)
        let member = try glass(view, "member")
        let clock = PlacementClock(view.renderer)
        let initial = member.placed
        view.runtime.set("width", .int(80))
        view.updateNow()
        let pending = try XCTUnwrap(member.pendingPlacement?.work)
        let count = group.placements.count

        view.theme = .dark
        XCTAssertEqual(group.placements.count, count + 1)
        XCTAssertEqual(group.placements.last?.frame, initial)
        XCTAssertNil(group.placements.last?.transition)
        XCTAssertTrue(member.pendingPlacement?.work === pending)
        XCTAssertFalse(member.refreshPlacement)
        clock.advance(by: 0.1)
        XCTAssertEqual(group.placements.last?.frame.width, 80)
    }

    func testSpringPlacementUsesTheResponseAndLegacyBezier() throws {
        let view = try resizingGlass(animation: ".animation(spring: 0.4, bounce: 0.2)")
        let group = try XCTUnwrap(groups.first)
        view.runtime.set("width", .int(80))
        view.updateNow()
        let transition = try XCTUnwrap(group.placements.last?.transition)
        XCTAssertEqual(transition.duration, 0.4, accuracy: 0.001)
        var first: [Float] = [0, 0], second: [Float] = [0, 0]
        transition.timingFunction.getControlPoint(at: 1, values: &first)
        transition.timingFunction.getControlPoint(at: 2, values: &second)
        XCTAssertEqual(first, [0.5, 1.133])
        XCTAssertEqual(second, [1, 1])
    }

    func testStructuralResidualAndStaleGeometryDoNotAnimateNewPlacement() throws {
        let view = try resizingGlass()
        let clock = PlacementClock(view.renderer)
        let group = try XCTUnwrap(groups.first)
        let member = try layer(view, "member")
        view.runtime.set("width", .int(80))
        view.updateNow()
        XCTAssertNotNil(group.placements.last?.transition)
        member.position.x += 10
        view.renderer.placeGlassGroups(blendingOnly: true)
        XCTAssertNil(group.placements.last?.transition)

        let previous = member.position
        member.position.x += 10
        member.mayMove = true
        view.renderer.addImplicit(member, from: previous, to: member.position, oldSize: member.bounds.size, newSize: member.bounds.size)
        view.renderer.placeGlassGroups(blendingOnly: true)
        XCTAssertNil(group.placements.last?.transition)
        XCTAssertNil(view.renderer.blendingGlassMotion(from: member, to: try layer(view, "group"), joining: true, now: clock.now))
        member.removeAnimation(forKey: "position")
        member.mayMove = false

        let residual = CABasicAnimation(keyPath: "position")
        residual.fromValue = NSValue(point: CGPoint(x: 20, y: 0))
        residual.toValue = NSValue(point: .zero)
        residual.isAdditive = true
        residual.duration = 1
        view.renderer.glassMotionPassStart = clock.now
        member.add(residual, forKey: Renderer.residualPrefix + "test")
        let resize = CABasicAnimation(keyPath: "bounds")
        resize.fromValue = NSValue(rect: member.bounds)
        resize.duration = 1
        LoomGlassPlacementMotion.recordInstallation(of: resize, at: clock.now)
        member.add(resize, forKey: "bounds")
        member.bounds.size.width = 100
        member.position.x += 30
        view.renderer.placeGlassGroups(blendingOnly: true)
        view.renderer.glassMotionPassStart = nil
        XCTAssertNil(group.placements.last?.transition)
    }

    func testPooledPlacementKeepsItsImmediateUnsnappedPolicy() throws {
        let view = try resizingGlass(spacing: 0)
        let group = try XCTUnwrap(groups.first)
        let member = try layer(view, "member")
        let owner = try layer(view, "group")
        member.position.x += 0.2
        view.renderer.placeGlassGroups()
        XCTAssertEqual(group.placements.last?.frame, member.convert(member.bounds, to: owner))
        XCTAssertTrue(group.placements.allSatisfy { $0.transition == nil })
    }

    func testNonGeometryAndGroupAnimationsDoNotDrivePlacement() throws {
        let view = try resizingGlass(animation: "")
        let clock = PlacementClock(view.renderer)
        let group = try XCTUnwrap(groups.first)
        let member = try layer(view, "member")
        let owner = try layer(view, "group")
        view.renderer.glassMotionPassStart = clock.now
        defer { view.renderer.glassMotionPassStart = nil }

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0.5
        opacity.duration = 1
        LoomGlassPlacementMotion.recordInstallation(of: opacity, at: clock.now)
        member.add(opacity, forKey: "opacity")
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: owner.position)
        position.duration = 1
        LoomGlassPlacementMotion.recordInstallation(of: position, at: clock.now)
        owner.add(position, forKey: "position")

        member.position.x += 20
        view.renderer.placeGlassGroups(blendingOnly: true)
        XCTAssertNil(group.placements.last?.transition)
        XCTAssertEqual(group.placements.last?.frame, view.renderer.snap(member.convert(member.bounds, to: owner)))
    }

    private func headerStack() throws -> LoomView {
        try makeView("""
        state panels = true
        ZStack(alignment: .topLeading) {
            ZStack {}.frame(width: 40, height: 40).glass(radius: 20, fadesOut: true).margin(leading: 12, top: 12).id("back")
            if panels {
                ZStack {}.frame(width: 300, height: 36).glass(radius: 20, fadesOut: true).margin(leading: 12, top: 62)
                    .transition("|fade/0.2").id("panels")
            }
        }.frame(width: 400, height: 100).glassGroup(spacing: 5).id("group")
        """)
    }

    func testHostPressSpringsTheGroupedMemberWithoutTouchingPlacement() throws {
        let view = try headerStack()
        let member = try glass(view, "back")
        let host = try XCTUnwrap(member.group?.group as? FakeGroup)
        let frame = member.placed
        let count = host.placements.count
        let pressed = CATransform3DMakeScale(1.1, 1.1, 1)
        let spring = LoomSpring(mass: 1.36, stiffness: 568, damping: 39.7)
        XCTAssertTrue(view.pressGlass(id: "back", transform: pressed, spring: spring))
        let down = try XCTUnwrap(host.presses.last)
        XCTAssertEqual(down.glass, ObjectIdentifier(member.glass))
        XCTAssertEqual(down.transform.m11, 1.1, accuracy: 0.0001)
        XCTAssertEqual(down.transform.m41, 0, accuracy: 0.5)
        XCTAssertEqual(down.spring, spring)
        XCTAssertNotNil(member.pressTransform)
        XCTAssertEqual(member.placed, frame)
        XCTAssertEqual(host.placements.count, count)
        XCTAssertNil(try layer(view, "back").pressTransform)
        XCTAssertTrue(view.pressGlass(id: "back", transform: CATransform3DIdentity, spring: nil))
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(host.presses.last).transform))
        XCTAssertNil(member.pressTransform)
        XCTAssertFalse(view.pressGlass(id: "missing", transform: pressed, spring: nil))
    }

    func testFadingMemberStaysInTheContainerUntilItsExitEnds() throws {
        let view = try headerStack()
        let member = try glass(view, "panels")
        let tier = try XCTUnwrap(member.group)
        let host = try XCTUnwrap(tier.group as? FakeGroup)
        let placed = try XCTUnwrap(member.placedLayers.first)
        view.runtime.set("panels", .bool(false))
        view.updateNow()
        XCTAssertTrue(tier.retiring.contains { $0 === member })
        XCTAssertFalse(tier.members.contains { $0 === member })
        XCTAssertTrue(member.group === tier)
        XCTAssertNotNil(host.members[ObjectIdentifier(member.glass)])
        XCTAssertEqual(host.removed, 0)
        let fade = try XCTUnwrap(placed.animation(forKey: LoomGlassTier.retireKey) as? CABasicAnimation)
        XCTAssertEqual(fade.keyPath, "opacity")
        XCTAssertEqual(fade.duration, 0.2, accuracy: 0.0001)
        XCTAssertEqual(fade.toValue as? Int, 0)
        XCTAssertEqual(tier.members.map { ObjectIdentifier($0) }, [ObjectIdentifier(try glass(view, "back"))])
        view.renderer.finishGlassRetirement(member, in: tier)
        XCTAssertTrue(tier.retiring.isEmpty)
        XCTAssertNil(member.group)
        XCTAssertNil(host.members[ObjectIdentifier(member.glass)])
        XCTAssertEqual(host.removed, 1)
        XCTAssertNil(placed.animation(forKey: LoomGlassTier.retireKey))
    }

    func testFadingMemberIsNotPressedOrReorderedAndLeavesWithItsGroup() throws {
        let view = try headerStack()
        let member = try glass(view, "panels")
        let tier = try XCTUnwrap(member.group)
        let host = try XCTUnwrap(tier.group as? FakeGroup)
        view.runtime.set("panels", .bool(false))
        view.updateNow()
        let presses = host.presses.count
        XCTAssertTrue(view.pressGlass(id: "back", transform: CATransform3DMakeScale(1.1, 1.1, 1), spring: nil))
        XCTAssertEqual(host.presses.count, presses + 1)
        XCTAssertNotEqual(host.presses.last?.glass, ObjectIdentifier(member.glass))
        let slot = try groupSlot(view)
        view.renderer.recycleGlassGroup(slot)
        XCTAssertTrue(tier.retiring.isEmpty)
        XCTAssertNil(member.group)
    }

    func testMemberWithoutFadesOutLeavesAtOnceOnExit() throws {
        let view = try makeView("""
        state shown = true
        ZStack(alignment: .topLeading) {
            if shown {
                ZStack {}.frame(width: 300, height: 36).glass(radius: 20).transition("|fade/0.2").id("panels")
            }
        }.frame(width: 400, height: 100).glassGroup(spacing: 5).id("group")
        """)
        let member = try glass(view, "panels")
        let tier = try XCTUnwrap(member.group)
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        XCTAssertTrue(tier.retiring.isEmpty)
        XCTAssertNil(member.group)
    }
}
