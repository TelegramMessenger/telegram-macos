import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI

final class PeerInfoPageHeaderFlowTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(40, maxWidth), height: 16)
        }

        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private let rows: Value = .list([
        .record(["id": 1, "media": "peerinfo-row:1", "height": 300]),
        .record(["id": 2, "media": "peerinfo-row:2", "height": 57]),
    ])

    private func header(profile: Bool = true, width: Value = 481, block: Value = 465) -> Value {
        let menu: Value = .list([
            .record(["text": "Copy", "animation": "copy", "destruct": false]),
            .record(["text": "Block", "animation": "block", "destruct": true]),
            .record(["text": "Report", "animation": "report", "destruct": true]),
        ])
        let tap = button("message", subItems: .list([]), tile: !profile)
        let more = button("more", subItems: menu, tile: !profile)
        return .record([
            "media": "peerinfo-row:1", "height": 300, "width": width, "blockWidth": block,
            "top": 8, "bodyHeight": 284, "scale": 2, "profile": .bool(profile), "actionsY": 208, "topicBottom": 16,
            "actions": .record(["columnWidth": 74, "inset": 16, "h": 78, "ink": "#000000ff",
                                "tileFill": profile ? .null : "#ffffffff", "buttons": .list([tap, more])]),
        ])
    }

    private func button(_ animation: String, subItems: Value, tile: Bool) -> Value {
        .record([
            "animation": .string(animation), "label": .string(animation), "icon": "icon",
            "iconW": 30, "iconH": 30, "textW": 64, "textH": 16, "captionX": 5,
            "topicInk": tile ? "#000000ff" : .null, "subItems": subItems,
        ])
    }

    private func runtime(header: Value, libraries: LoomLibraries = LoomTelegramLibraries.registry()) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let folder = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom")
        let source = try String(contentsOf: folder.appendingPathComponent("peer.info.page.loom"), encoding: .utf8)
        let binary = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                              modules: LoomModules.fileResolver(root: folder)).encoded()
        return LoomRuntime(document: try Document(data: binary), initialState: ["rows": rows, "header": header], libraries: libraries, trust: .app)
    }

    private func layout(_ runtime: LoomRuntime, width: CGFloat = 481) {
        _ = runtime.flush()
        runtime.root.forEachDescendant {
            if $0.isLazy {
                for index in 0..<$0.rowCount { _ = runtime.realize($0, row: index) }
            }
        }
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: width, height: 800))
    }

    private func element(_ runtime: LoomRuntime, _ id: String) throws -> Element {
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return try XCTUnwrap(result, id)
    }

    private func position(_ element: Element, in ancestor: Element) -> CGPoint {
        var point = CGPoint.zero
        var node: Element? = element
        while let next = node, next !== ancestor {
            point.x += next.frame.minX
            point.y += next.frame.minY
            node = next.parent
        }
        return point
    }

    func testActionStripSharesHeaderRowAndResizesWithTheProfile() throws {
        let runtime = try runtime(header: header())
        layout(runtime)
        let row = try element(runtime, "peerHeader")
        let actions = try element(runtime, "peerHeader:actions")
        XCTAssertEqual(position(actions, in: row), CGPoint(x: 159, y: 216))
        XCTAssertEqual(row.frame.height, 300)
        XCTAssertEqual(try element(runtime, "peerinfo-row:2").frame.minY, 300)
        XCTAssertTrue(try element(runtime, "peerHeader:controls").style.aboveNatives)

        runtime.set("header", header(profile: false, width: 390, block: 374))
        layout(runtime, width: 390)
        let topic = try element(runtime, "peerHeader:actions")
        XCTAssertEqual(position(topic, in: try element(runtime, "peerHeader")), CGPoint(x: 113, y: 198))
        XCTAssertEqual(try element(runtime, "peerHeader:action:0:message:shape").frame.size, CGSize(width: 74, height: 78))
    }

    func testHeaderActionsAndMoreUseThePageRuntime() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [(String, [Value])] = []
        for function in ["peerActions.tap", "peerActions.menuOpened", "peerActions.pick", "ui.menu"] {
            libraries.implementAction(function) { args, _ in calls.append((function, args)) }
        }
        let runtime = try runtime(header: header(), libraries: libraries)
        layout(runtime)
        let message = try element(runtime, "peerHeader:action:0:message")
        runtime.perform(action: try XCTUnwrap(message.style.onTap), on: message, arguments: [])
        XCTAssertEqual(calls.first?.0, "peerActions.tap")
        XCTAssertEqual(calls.first?.1, [0])

        let more = try element(runtime, "peerHeader:action:1:more")
        for action in [more.style.onTap, more.style.onMenu, more.style.onLongPress] {
            let count = calls.count
            runtime.perform(action: try XCTUnwrap(action), on: more, arguments: [])
            XCTAssertEqual(calls.dropFirst(count).first?.0, "peerActions.menuOpened")
            XCTAssertEqual(calls.dropFirst(count).first?.1, [1])
            XCTAssertEqual(calls.last?.0, "ui.menu")
            XCTAssertEqual(calls.last?.1, ["headerPick", .list([
                .record(["id": 0, "title": "Copy", "icon": "copy", "destructive": false]),
                .record(["separator": true]),
                .record(["id": 1, "title": "Block", "icon": "block", "destructive": true]),
                .record(["id": 2, "title": "Report", "icon": "report", "destructive": true]),
            ])])
        }

        XCTAssertTrue(runtime.handle("headerPick", [2]))
        XCTAssertEqual(calls.last?.0, "peerActions.pick")
        XCTAssertEqual(calls.last?.1, [2])
        runtime.set("headerOverlays", .bool(false))
        layout(runtime)
        XCTAssertEqual(try element(runtime, "peerHeader:actions:buttons").style.opacity, 0)
        XCTAssertTrue(try element(runtime, "peerHeader:actions").style.disabled)
    }

    private func pulledHeader(expanded: Bool) -> Value {
        guard case var .record(fields) = header() else { return .null }
        if expanded {
            fields["height"] = 460
            fields["bodyHeight"] = 444
            fields["actionsY"] = 336
        }
        return .record(fields)
    }

    private func pulledIdentity(pull: Double, expanded: Bool) -> Value {
        guard case var .record(fields) = identity(top: .double(8 + pull), navigation: 0) else { return .null }
        fields["nameY"] = expanded ? 285 : 52
        fields["statusY"] = expanded ? 309 : 76
        return .record(fields)
    }

    func testPullToExpandKeepsTheActionsBelowTheTitleAtEveryOffset() throws {
        let runtime = try runtime(header: pulledHeader(expanded: false))
        for pull in [0.0, 4, 8, 12, 24, 48, 96, 24, 8, 0] {
            let expanded = pull >= 12
            runtime.set("header", pulledHeader(expanded: expanded))
            runtime.set("inlineHeaderIdentity", pulledIdentity(pull: pull, expanded: expanded))
            layout(runtime)
            let height: CGFloat = expanded ? 460 : 300
            let row = try element(runtime, "peerHeader")
            let actions = try element(runtime, "peerHeader:actions")
            let buttons = try element(runtime, "peerHeader:actions:buttons")
            let status = try element(runtime, "peerHeader:identity:status")
            let name = try element(runtime, "peerHeader:identity:name")
            XCTAssertEqual(row.frame.height, height, "pull \(pull)")
            XCTAssertEqual(try element(runtime, "peerinfo-row:2").frame.minY, height, "pull \(pull)")
            let actionsTop = position(actions, in: runtime.root).y + CGFloat(pull)
            XCTAssertEqual(actionsTop, 8 + (expanded ? 336 : 208) + CGFloat(pull), "pull \(pull)")
            XCTAssertEqual(actions.frame.size, CGSize(width: 164, height: 78))
            let statusBottom = position(status, in: runtime.root).y + status.frame.height
            XCTAssertLessThan(position(name, in: runtime.root).y, position(status, in: runtime.root).y, "pull \(pull)")
            XCTAssertLessThanOrEqual(statusBottom, actionsTop, "pull \(pull)")
            XCTAssertEqual(actions.style.animation, 0, "pull \(pull)")
            XCTAssertEqual(buttons.style.opacity, 1)
            XCTAssertEqual(buttons.style.animation, 0.2, accuracy: 0.001)
            XCTAssertEqual(buttons.frame.origin, .zero)
            XCTAssertFalse(actions.style.disabled)
            XCTAssertEqual(try element(runtime, "peerHeader:identity").style.opacity, 1)
        }
    }
    private func identity(top: Value, navigation: Value = 50, topic: Bool = false, opacity: Value = 1, artwork: Value = .null) -> Value {
        func text(_ label: String, width: Value, height: Value) -> Value {
            .record(["label": .string(label), "spans": .list([.record(["text": .string(label)])]), "w": width, "h": height])
        }
        return .record([
            "top": top, "cx": 240.5, "scale": 2, "nameY": 52, "statusY": 76,
            "navH": navigation, "navY": 0, "navTitleH": 20, "inlineStatusH": 16,
            "inlineNameW": 120, "inlineNameH": 24, "hugeFont": 18, "titleFont": 13,
            "name": text("Alice", width: 90, height: 20), "status": text("online", width: 40, height: 16),
            "leftW": 12, "leftH": 12, "rightW": 11, "rightH": 11, "rightArt": artwork, "ratingW": 18, "ratingH": 16,
            "show": .record(["title": "Show", "font": 11, "color": "accent", "fill": "clear", "w": 36, "h": 20]),
            "topicTap": .bool(topic), "selectStatus": .bool(!topic), "subtitleAlpha": opacity, "subtitleOffset": 0,
        ])
    }

    func testPinnedIdentityInterpolatesTheTitleBadgesAndRating() throws {
        let runtime = try runtime(header: header())
        runtime.set("inlineHeaderIdentity", identity(top: 8, navigation: 0))
        runtime.set("hasPinnedHeader", .bool(true))
        for progress in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let top = 6 + 36 * (1 - progress) - 40
            runtime.set("pinnedHeaderIdentity", identity(top: .double(top)))
            layout(runtime)
            let name = try element(runtime, "peerHeader:identity:name")
            let identity = try element(runtime, "peerHeader:identity")
            let left = try element(runtime, "peerHeader:identity:left")
            let point = position(name, in: identity)
            let height = progress > 0 ? max(20, 24 * (1 - progress) + 20 * progress) : 24
            XCTAssertEqual(point.y, max(6, top + 40) + (0.5 * (height - 20)).rounded() - 3, accuracy: 0.001)
            XCTAssertEqual(left.frame.width, 12 * (18 - 5 * progress) / 18, accuracy: 0.001)
            var count = 0
            runtime.root.forEachDescendant { if $0.style.id == "peerHeader:identity:name" { count += 1 } }
            XCTAssertEqual(count, 1)
            XCTAssertTrue(name.style.selectable)
            if progress < 1 {
                XCTAssertEqual(try element(runtime, "peerHeader:identity:rating").style.opacity, 1 - progress, accuracy: 0.001)
            }
        }
    }

    func testOneIdentityServesTheInlineAndPinnedModes() throws {
        let runtime = try runtime(header: header())
        runtime.set("inlineHeaderIdentity", identity(top: 8, navigation: 0))
        layout(runtime)
        var inRow = false
        try element(runtime, "peerHeader").forEachDescendant { if $0.style.id == "peerHeader:identity" { inRow = true } }
        XCTAssertFalse(inRow)
        XCTAssertEqual(try element(runtime, "peerHeader:identity").style.opacity, 1)
        runtime.set("headerOverlays", .bool(false))
        layout(runtime)
        XCTAssertEqual(try element(runtime, "peerHeader:identity").style.opacity, 0)
        runtime.set("hasPinnedHeader", .bool(true))
        runtime.set("pinnedHeaderIdentity", identity(top: -40))
        layout(runtime)
        XCTAssertEqual(try element(runtime, "peerHeader:identity").style.opacity, 1)
        var count = 0
        runtime.root.forEachDescendant { if $0.style.id == "peerHeader:identity" { count += 1 } }
        XCTAssertEqual(count, 1)
        runtime.set("pinnedHeaderVisible", .bool(false))
        layout(runtime)
        count = 0
        runtime.root.forEachDescendant { if $0.style.id == "peerHeader:identity" { count += 1 } }
        XCTAssertEqual(count, 0)
    }

    func testIdentityActionsAndSubtitleVisibility() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementAction("peerIdentity.perform") { args, _ in calls.append(args.first?.text ?? "") }
        let runtime = try runtime(header: header(), libraries: libraries)
        runtime.set("inlineHeaderIdentity", identity(top: 8, navigation: 0, topic: true))
        layout(runtime)

        let status = try element(runtime, "peerHeader:identity:status")
        XCTAssertFalse(status.style.selectable)
        runtime.perform(action: try XCTUnwrap(status.style.onTap), on: status)
        let show = try element(runtime, "peerHeader:identity:show")
        runtime.perform(action: try XCTUnwrap(show.style.onTap), on: show)
        XCTAssertEqual(calls, ["topics", "show"])

        runtime.set("hasPinnedHeader", .bool(true))
        runtime.set("pinnedHeaderIdentity", identity(top: -40, opacity: 0.4))
        layout(runtime)
        XCTAssertEqual(try element(runtime, "peerHeader:identity:status").style.opacity, 0.4, accuracy: 0.001)
        XCTAssertTrue(try element(runtime, "peerHeader:identity:show").style.disabled)
        runtime.set("pinnedHeaderVisible", .bool(false))
        layout(runtime)
        var visible = false
        runtime.root.forEachDescendant { if $0.style.id == "peerHeader:identity" { visible = true } }
        XCTAssertFalse(visible)
    }
    private final class Events: LoomRuntimeDelegate {
        var names: [String] = []
        var arguments: [[Value]] = []

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            names.append(name)
            arguments.append(args)
        }

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func storyRing(story: Value, size: Value = 120, visible: Bool = true, animated: Bool = true, loading: Bool = false) -> Value {
        .record(["story": story, "ringVisible": .bool(visible), "ring": size, "loading": .bool(loading), "animated": .bool(animated)])
    }

    func testStoryAndPhotoChromeShareTheNativeAvatarFrame() throws {
        let runtime = try runtime(header: header())
        let events = Events()
        runtime.delegate = events
        let ring = storyRing(story: .record([
            "count": 4, "unseen": 2, "active": true, "close": false, "live": false, "rounded": false,
            "lineWidth": 2, "seenWidth": 1,
        ]), loading: true)
        let photo: Value = .record(["size": 120, "radius": 60, "progress": 0.5, "upload": "peerActions:photo:upload:1"])
        runtime.set("headerAvatar", .record(["x": 180.5, "y": 32, "w": 120, "h": 120, "scale": 1.1, "ring": ring, "photo": photo]))
        layout(runtime)
        let header = try element(runtime, "peerHeader")
        let story = try element(runtime, "peerHeader:storyRing")
        let edit = try element(runtime, "peerHeader:photo")
        XCTAssertEqual(story.kind, .storyRing)
        XCTAssertEqual(position(story, in: header), CGPoint(x: 180.5, y: 32))
        XCTAssertEqual(position(edit, in: header), position(story, in: header))
        XCTAssertEqual(edit.frame.size, CGSize(width: 120, height: 120))
        XCTAssertEqual(try element(runtime, "peerinfo-row:1").kind, .media)
        runtime.perform(action: try XCTUnwrap(edit.style.onTap), on: edit)
        XCTAssertEqual(events.names, ["headerPhoto"])
    }
    func testAvatarChromeScalesAboutTheAvatarCentre() throws {
        let runtime = try runtime(header: header())
        let ring = storyRing(story: .record([
            "count": 1, "unseen": 1, "active": true, "close": false, "live": false, "rounded": false,
            "lineWidth": 2, "seenWidth": 1,
        ]), size: 132, animated: false)
        let photo: Value = .record(["size": 120, "radius": 60, "progress": .null, "upload": .null])
        let centre = CGPoint(x: 180.5 + 60, y: 32 + 60)
        for scale in [1.0, 0.85, 0.6, 0.3] {
            runtime.set("headerAvatar", .record(["x": 180.5, "y": 32, "w": 120, "h": 120, "scale": .double(scale), "ring": ring, "photo": photo]))
            layout(runtime)
            let header = try element(runtime, "peerHeader")
            for id in ["peerHeader:storyRing", "peerHeader:photo"] {
                var scaled: Element? = try element(runtime, id)
                while let current = scaled, current.style.scale == 1, current !== header { scaled = current.parent }
                if scale == 1 { continue }
                let chrome = try XCTUnwrap(scaled, id)
                XCTAssertEqual(chrome.style.scale, CGFloat(scale), accuracy: 0.0001, id)
                XCTAssertEqual(chrome.style.anchor, .null, id)
                let origin = position(chrome, in: header)
                XCTAssertEqual(origin.x + chrome.frame.width / 2, centre.x, accuracy: 0.001, id)
                XCTAssertEqual(origin.y + chrome.frame.height / 2, centre.y, accuracy: 0.001, id)
            }
        }
    }

    func testStoryRingPalettesAndUnknownCounters() throws {
        let runtime = try runtime(header: header())
        func show(_ story: Value, visible: Bool = true) {
            runtime.set("headerAvatar", .record([
                "x": 180.5, "y": 32, "w": 120, "h": 120, "scale": 1,
                "ring": storyRing(story: story, visible: visible, loading: true),
            ]))
            layout(runtime)
        }
        func style() throws -> LoomRecord {
            let ring = try element(runtime, "peerHeader:storyRing")
            guard case let .record(fields) = ring.style.storyRing else {
                XCTFail("Missing story ring fields")
                return [:]
            }
            return fields
        }
        func hasRing() -> Bool {
            var found = false
            runtime.root.forEachDescendant { if $0.style.id == "peerHeader:storyRing" { found = true } }
            return found
        }
        var story: LoomRecord = [
            "count": .null, "unseen": .null, "active": true, "close": true, "live": true, "rounded": true,
            "lineWidth": 2, "seenWidth": 1, "monochrome": false, "dark": false,
            "accent": "#0000ffff", "muted": "#777777ff", "dimmedGray": "#99999980",
        ]
        show(.record(story))
        let standard = try style()
        XCTAssertEqual(standard["count"]?.asInt, 0)
        XCTAssertEqual(standard["unseen"]?.asInt, 0)
        for flag in ["active", "close", "live", "rounded", "loading"] { XCTAssertEqual(standard[flag], true, flag) }
        XCTAssertEqual(standard["colors"], ["#34c76fff", "#3da1fdff"])
        XCTAssertEqual(standard["closeColors"], ["#7cd636ff", "#26b470ff"])
        XCTAssertEqual(standard["liveColors"], ["#ff3777ff", "#ff2d55ff"])
        XCTAssertEqual(standard["seen"], ["#d8d8e1ff", "#d8d8e1ff"])

        story["profileMain"] = "#336699ff"
        story["profileFallback"] = "#336699cc"
        story["dark"] = true
        show(.record(story))
        let fallback = try style()
        XCTAssertEqual(fallback["colors"], ["#336699ff", "#336699cc"])
        XCTAssertEqual(fallback["closeColors"], fallback["colors"])
        XCTAssertEqual(fallback["liveColors"], standard["liveColors"])
        XCTAssertEqual(fallback["seen"], ["#99999980", "#99999980"])

        story["profileSecondary"] = "#993366ff"
        show(.record(story))
        let profile = try style()
        XCTAssertEqual(profile["colors"], ["#336699ff", "#993366ff"])
        XCTAssertEqual(profile["closeColors"], profile["colors"])

        story["monochrome"] = true
        show(.record(story))
        let monochrome = try style()
        XCTAssertEqual(monochrome["colors"], ["#0000ffff", "#777777ff"])
        XCTAssertEqual(monochrome["closeColors"], ["#777777ff", "#0000ffff"])
        XCTAssertEqual(monochrome["liveColors"], ["#0000ffff", "#0000ffff"])
        show(.record(story), visible: false)
        XCTAssertFalse(hasRing())
        show(.null)
        XCTAssertFalse(hasRing())
    }

    func testMusicAndWalletPillsHaveIndependentKeysAndActions() throws {
        let runtime = try runtime(header: header())
        let events = Events()
        runtime.delegate = events
        func pill(_ id: String, y: Int, playing: Bool) -> Value {
            let music: Value = playing ? .record(["x": 14, "y": 8, "color": "text"]) : .null
            return .record([
                "id": .string(id), "x": 155, "y": .int(y),
                "data": .record([
                    "w": 170, "h": 24, "outset": 0, "images": .list([]), "texts": .list([]), "media": .list([]),
                    "playingMusic": music, "glass": .record(["radius": 12, "tint": "", "appearance": ""]), "label": .string(id),
                ]),
            ])
        }
        runtime.set("headerPills", .list([pill("music", y: 142, playing: true), pill("balance", y: 171, playing: false)]))
        layout(runtime)
        let header = try element(runtime, "peerHeader")
        for (id, y) in [("music", 142), ("balance", 171)] {
            let key = "peerHeader:pill:" + id
            let element = try element(runtime, key)
            XCTAssertEqual(position(element, in: header), CGPoint(x: 155, y: y))
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            XCTAssertEqual(events.names.last, "headerPill")
            XCTAssertEqual(events.arguments.last, [.string(key)])
        }
        var bars = 0
        runtime.root.forEachDescendant { if $0.kind == .rect && $0.style.keyframes != nil { bars += 1 } }
        XCTAssertEqual(bars, 3)
    }
    func testProfileCoverPaintsBeforeTheListAndSharesItsOuterOrigin() throws {
        let runtime = try runtime(header: header())
        let colors: Value = .list(["#ff0000ff", "#800000ff", "#500000ff"])
        func backdrop(lighting: Bool, pattern: Bool) -> Value {
            .record(["w": 481, "h": 800, "x": 0, "y": 28, "viewportW": 481, "viewportH": 772,
                     "colors": colors, "pattern": .bool(pattern), "nativeLighting": .bool(lighting)])
        }
        runtime.set("profileBackdrop", backdrop(lighting: false, pattern: true))
        runtime.set("navigationBackdrop", .record(["x": 0, "y": 0, "w": 481, "h": 83]))
        layout(runtime)
        let gradient = try element(runtime, "peerHeader:profileGradient")
        XCTAssertEqual(gradient.frame.height, 800)
        guard case let .record(gradientStyle) = gradient.style.gradient else { return XCTFail("Missing gradient") }
        XCTAssertEqual(gradientStyle["colors"]?.asList, ["#ff0000ff", "#800000ff", "#500000ff", "#500000ff"])
        XCTAssertEqual(gradientStyle["stops"]?.asList?[1].asDouble ?? 0, 306.0 / 800.0, accuracy: 0.0001)
        XCTAssertEqual(try element(runtime, "peerHeader:profilePattern").style.image, "peerHeader:profilePattern")
        XCTAssertEqual(try element(runtime, "peerHeader:navigationBackdrop").frame.height, 83)
        XCTAssertEqual(try element(runtime, "peerHeader").frame.height, 300)

        runtime.set("profileBackdrop", backdrop(lighting: true, pattern: true))
        layout(runtime)
        var gradientCount = 0
        runtime.root.forEachDescendant { if $0.style.id == "peerHeader:profileGradient" { gradientCount += 1 } }
        XCTAssertEqual(gradientCount, 0)
        XCTAssertEqual(try element(runtime, "peerHeader:profilePattern").frame.height, 800)

        runtime.set("profileBackdrop", backdrop(lighting: false, pattern: false))
        layout(runtime)
        var patternCount = 0
        runtime.root.forEachDescendant { if $0.style.id == "peerHeader:profilePattern" { patternCount += 1 } }
        XCTAssertEqual(patternCount, 0)
        XCTAssertEqual(try element(runtime, "peerHeader:profileGradient").frame.height, 800)
    }
    func testStaticVerificationUsesAnImageAndOpensBadgeDetails() throws {
        let libraries = LoomTelegramLibraries.registry()
        var actions: [String] = []
        libraries.implementAction("peerIdentity.perform") { args, _ in actions.append(args.first?.text ?? "") }
        let runtime = try runtime(header: header(), libraries: libraries)
        let art: Value = .record(["image": "peerActions:badge:1", "label": "Verified", "w": 11, "h": 11, "y": 0, "tappable": true])
        runtime.set("hasPinnedHeader", .bool(true))
        runtime.set("pinnedHeaderIdentity", identity(top: 8, artwork: art))
        layout(runtime)
        let badge = try element(runtime, "peerHeader:identity:right")
        XCTAssertNotEqual(badge.kind, .media)
        var image: Element?
        badge.forEachDescendant { if $0.kind == .image { image = $0 } }
        XCTAssertEqual(image?.style.image, "peerActions:badge:1")
        runtime.perform(action: try XCTUnwrap(badge.style.onTap), on: badge)
        XCTAssertEqual(actions, ["badge"])
    }

    func testGiftTooltipAndShimmerAreInTheHeader() throws {
        let runtime = try runtime(header: header())
        let tooltip: Value = .record([
            "localX": 279.5, "containerX": 0.5, "containerY": 0.5, "anchorTop": 138.75, "anchorBottom": 186.75,
            "flipped": true, "scale": 2, "arrowX": 28, "w": 112, "h": 28, "path": "M0 0 L112 0 L112 28 Z",
            "fill": "#753df5ff", "mask": "peerActions:tooltip:mask:1",
            "text": .record(["spans": .list([.record(["text": "Collectible"])]), "label": "Collectible",
                             "size": 11, "weight": "semibold", "x": 11, "y": 3, "w": 90, "h": 15]),
        ])
        runtime.set("headerTooltip", tooltip)
        layout(runtime)
        let bubble = try element(runtime, "peerHeader:giftTooltip")
        XCTAssertEqual(position(bubble, in: try element(runtime, "peerHeader")), CGPoint(x: 280, y: 108))
        XCTAssertEqual(bubble.frame.size, CGSize(width: 112, height: 28))
        guard case let .record(anchor) = bubble.style.anchor else { return XCTFail("Missing anchor") }
        XCTAssertEqual(anchor["x"]?.asDouble, 0.25)
        XCTAssertEqual(anchor["y"]?.asDouble, 1)
        var shimmer: Element?
        bubble.forEachDescendant { if $0.style.keyframes != nil { shimmer = $0 } }
        XCTAssertNotNil(shimmer)
        runtime.set("headerTooltip", .null)
        layout(runtime)
        var found = false
        runtime.root.forEachDescendant { if $0.style.id == "peerHeader:giftTooltip" { found = true } }
        XCTAssertFalse(found)
    }
    func testMediaTabSubtitleKeepsItsOutgoingSelectionAndSeparateTimings() throws {
        let runtime = try runtime(header: header())
        guard case var .record(data) = identity(top: -40) else { return XCTFail("Missing identity") }
        data["slide"] = .record([
            "old": .record(["w": 80, "h": 16, "label": "Photos", "spans": .list([.record(["text": "Photos"])])]),
            "direction": 1, "serial": 7, "snapshot": "peerActions:subtitle:7",
        ])
        runtime.set("hasPinnedHeader", .bool(true))
        runtime.set("pinnedHeaderIdentity", .record(data))
        layout(runtime)
        let subtitle = try element(runtime, "peerHeader:identity:status")
        XCTAssertEqual(subtitle.style.keyframes?.duration, 0.3)
        XCTAssertEqual(subtitle.style.keyframes?.values["opacity"], [0, 1])
        XCTAssertTrue(subtitle.style.selectable)
        XCTAssertEqual(subtitle.parent?.style.keyframes?.duration, 0.4)
        XCTAssertEqual(subtitle.parent?.style.keyframes?.values["x"], [100, 0])
        var snapshot: Element?
        runtime.root.forEachDescendant { if $0.style.image == "peerActions:subtitle:7" { snapshot = $0 } }
        let previous = try XCTUnwrap(snapshot)
        XCTAssertEqual(previous.style.keyframes?.values["opacity"], [1, 0])
        XCTAssertEqual(previous.parent?.parent?.style.keyframes?.values["x"], [0, -100])
        XCTAssertFalse(previous.style.selectable)
    }
}
