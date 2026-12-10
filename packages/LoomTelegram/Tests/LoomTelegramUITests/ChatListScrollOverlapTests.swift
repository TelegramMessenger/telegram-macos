import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class ChatListScrollOverlapTests: XCTestCase {
    private func chat(_ n: Int, pinned: Bool = false, unread: Bool = false) -> Value {
        let id = "cp\(n).\(n).-1"
        let title = "Chat \(n)"
        return .record([
            "id": .string(id), "kind": .string("chat"), "peerId": .string(id), "avatar": .string("peer:" + id),
            "title": .string(title), "titleColor": .string("text"), "secret": .bool(false), "mark": .string(""),
            "status": .string(""), "statusWidth": .int(16), "muted": .bool(n % 3 == 0), "pinned": .bool(pinned),
            "date": .string("09:30"), "state": .string(""), "sender": .list([]),
            "text": .list([.record(["text": .string("Hello " + title)])]), "typing": .string(""),
            "badge": .string(n % 4 == 0 ? "\(n)" : ""), "badgeMuted": .bool(false), "mention": .bool(false), "reaction": .bool(false),
            "assistant": .bool(false), "online": .bool(false), "compact": .bool(false), "label": .string(title),
            "ring": .string(""), "storyTap": .bool(false), "canDrop": .bool(true), "miniApp": .bool(false), "tags": .list([]),
            "swipeLeading": .list([.record(["id": .string(unread ? "unread" : "read"), "title": .string(unread ? "Unread" : "Read"), "closeOnUpdate": .bool(true)])]),
            "swipeTrailing": .list([.record(["id": .string("pin"), "title": .string("Pin")])]),
            "gram": .bool(false), "poll": .bool(false), "archived": .bool(false), "call": .bool(false), "star": .bool(false), "community": .bool(false), "timer": .string(""), "live": .bool(false), "liveTop": .double(0), "monoforum": .bool(false),
            "topic": .string(""), "senderMax": .double(0), "topicMax": .double(0), "topics": .bool(false), "forum": .bool(false), "stack": .bool(false), "hidden": .bool(false),
            "topicIcon": .string(""), "closed": .bool(false), "inset": .double(70), "canMove": .bool(pinned),
            "iconSize": .double(30), "iconY": .double(15),
        ])
    }

    private var push: ((Value) -> Void)?
    private var swipeActions: [[Value]] = []

    private func rows(pinned: Int, range: Range<Int>) -> Value {
        .record([
            "head": .list([]),
            "pinned": .list((0..<pinned).map { chat($0, pinned: true) }),
            "rest": .list(range.map { chat($0) }),
        ])
    }

    private static let sourceURL: URL = {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.list.loom")
    }()

    private static var cachedSourceData: Data?
    private static var cachedBundledData: Data?

    private static func documentData(bundled: Bool, libraries: LoomLibraries) throws -> Data {
        if bundled {
            if let cached = cachedBundledData { return cached }
            let data = try LoomScreenBuild.binary(at: sourceURL.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram)
            cachedBundledData = data
            return data
        }
        if let cached = cachedSourceData { return cached }
        let markup = try String(contentsOf: sourceURL, encoding: .utf8)
        let data = try LoomCompiler.compile(markup, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                     modules: LoomScreenBuild.moduleFiles(root: sourceURL.deletingLastPathComponent())).encoded()
        cachedSourceData = data
        return data
    }

    private func drainMainTurn() {
        var queueDrained = false
        var runLoopDrained = false
        DispatchQueue.main.async { queueDrained = true }
        RunLoop.main.perform(inModes: [.common]) { runLoopDrained = true }
        let deadline = Date().addingTimeInterval(2)
        while (!queueDrained || !runLoopDrained) && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.001))
        }
        CATransaction.flush()
    }

    private func waitForPendingUpdates(_ view: LoomView, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while view.hasPendingUpdate && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.001))
        }
        CATransaction.flush()
    }

    private func makeView(pinned: Int, rest: Int, bundled: Bool = false) throws -> (LoomView, NSWindow) {
        let libraries = LoomTelegramLibraries.registry()
        let rows: Value = .record([
            "head": .list([]),
            "pinned": .list((0..<pinned).map { chat($0, pinned: true) }),
            "rest": .list((pinned..<(pinned + rest)).map { chat($0) }),
        ])
        libraries.implementSource("chatList.rows") { [weak self] _, _, update in
            self?.push = update
            update(rows)
            return {}
        }
        libraries.implementAction("chatListChrome.swipe") { [weak self] arguments, _ in
            self?.swipeActions.append(arguments)
        }
        let doc = try Document(data: try Self.documentData(bundled: bundled, libraries: libraries))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 380, height: 700))
        view.trust = .app
        if bundled { view.preferLayerBackedListRendering() }
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 380, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        CATransaction.flush()
        return (view, window)
    }

    private func rowElements(_ view: LoomView) -> [(String, Element)] {
        var out: [(String, Element)] = []
        for fe in view.runtime.lazyForEaches {
            for row in fe.children {
                guard let top = firstLayered(row) else { continue }
                out.append((top.style.id.isEmpty ? "\(ObjectIdentifier(top))" : top.style.id, top))
            }
        }
        return out
    }

    private func firstLayered(_ e: Element) -> Element? {
        if e.renderObject is CALayer { return e }
        for c in e.children { if let x = firstLayered(c) { return x } }
        return nil
    }

    private func layerFrame(_ l: CALayer, in content: CALayer, presented: Bool) -> CGRect {
        var r = presented ? (l.presentation() ?? l).frame : l.frame
        var p = l.superlayer
        while let x = p, x !== content {
            let px = presented ? (x.presentation() ?? x) : x
            r = r.offsetBy(dx: px.frame.minX - px.bounds.minX, dy: px.frame.minY - px.bounds.minY)
            p = x.superlayer
        }
        return r
    }

    private func check(_ view: LoomView, _ what: String) -> [String] {
        var failures: [String] = []
        guard let scroll = view.firstScroll(), let s = scroll.renderObject as? ScrollLayer else { return ["no scroll"] }
        let rows = rowElements(view)
        let viewport = CGRect(x: 0, y: scroll.scrollOffset.y, width: scroll.frame.width, height: scroll.frame.height)
        var placed: [(String, CGRect)] = []
        for (id, e) in rows {
            guard let l = e.renderObject as? CALayer, l.superlayer != nil, !l.isHidden, l.opacity > 0 else { continue }
            let model = view.absoluteFrame(e).offsetBy(dx: -view.absoluteFrame(scroll).minX, dy: -view.absoluteFrame(scroll).minY + scroll.scrollOffset.y)
            let lf = layerFrame(l, in: s.content, presented: false)
            if abs(lf.minY - model.minY) > 0.5 || abs(lf.height - model.height) > 0.5 {
                failures.append("\(what): row \(id) layer at \(lf.minY) h \(lf.height), model at \(model.minY) h \(model.height)")
            }
            let pf = layerFrame(l, in: s.content, presented: true)
            if pf.intersects(viewport), abs(pf.minY - model.minY) > 0.5 {
                failures.append("\(what): row \(id) presented at \(pf.minY), model at \(model.minY)")
            }
            guard lf.intersects(viewport.insetBy(dx: 0, dy: -200)), lf.height > 2 else { continue }
            placed.append((id, lf))
        }
        placed.sort { $0.1.minY < $1.1.minY }
        for i in 1..<max(1, placed.count) where placed[i].1.minY < placed[i - 1].1.maxY - 0.5 {
            failures.append("\(what): rows \(placed[i - 1].0) [\(placed[i - 1].1.minY)-\(placed[i - 1].1.maxY)] and \(placed[i].0) [\(placed[i].1.minY)-\(placed[i].1.maxY)] overlap")
        }
        var owned = Set<ObjectIdentifier>()
        func collect(_ e: Element) {
            if let l = e.renderObject as? CALayer { owned.insert(ObjectIdentifier(l)) }
            for c in e.children { collect(c) }
        }
        collect(view.runtime.root)
        var stray: [String] = []
        func walk(_ l: CALayer) {
            for c in l.sublayers ?? [] {
                guard !c.isHidden, c.opacity > 0 else { continue }
                if owned.contains(ObjectIdentifier(c)) {
                    walk(c)
                    continue
                }
                guard c is LoomLayer, c.frame.height > 20 else { continue }
                let f = layerFrame(c, in: s.content, presented: false)
                if f.intersects(viewport) { stray.append("\(type(of: c)) at \(f.minY) h \(f.height)") }
            }
        }
        walk(s.content)
        if !stray.isEmpty { failures.append("\(what): \(stray.count) layers in the viewport belong to no realised row: \(stray.prefix(4))") }
        return failures
    }

    private func run(pinned: Int, rest: Int, step: CGFloat) throws {
        let (view, window) = try makeView(pinned: pinned, rest: rest)
        defer { window.close() }
        guard let scroll = view.firstScroll() else { return XCTFail("no scroll") }
        XCTAssertGreaterThan(scroll.contentSize.height, 10000)
        var failures = check(view, "open")
        var y: CGFloat = 0
        var n = 0
        while y < 6000 && failures.count < 8 {
            view.scroll(scroll, by: step)
            CATransaction.flush()
            y += step
            n += 1
            failures += check(view, "down step \(n) offset \(scroll.scrollOffset.y)")
        }
        while y > 0 && failures.count < 8 {
            view.scroll(scroll, by: -step * 1.37)
            CATransaction.flush()
            y -= step * 1.37
            n += 1
            failures += check(view, "up step \(n) offset \(scroll.scrollOffset.y)")
        }
        XCTAssertEqual(failures, [], failures.prefix(8).joined(separator: "\n"))
    }

    func testChatListTracksEveryHorizontalDeltaFromTheFirstRowAndAfterScrolling() throws {
        let (view, window) = try makeSwipeView(bundled: true)
        defer { window.close() }
        view.revealScrollInverted = { false }
        let scroll = try XCTUnwrap(view.firstScroll())
        var forwarded: [NSEvent.Phase] = []
        view.shouldScroll = { event in forwarded.append(event.phase); return true }
        var sampleTime = CACurrentMediaTime()
        view.revealSampleClock = { sampleTime }

        for (id, offset, openingDelta) in [("cp0.0.-1", CGFloat(0), Int32(0)), ("cp9.9.-1", 420, 7)] {
            view.scroll(scroll, by: offset - scroll.scrollOffset.y)
            let row = try XCTUnwrap(view.element(id: id))
            let layer = try XCTUnwrap(row.renderObject as? CALayer)
            let point = center(of: row, in: view)
            XCTAssertTrue(view.bounds.contains(point))
            func send(_ phase: Int64, x: Int32 = 0, y: Int32 = 0, momentum: Int64 = 0) throws {
                let event = try wheel(phase: phase, x: x, y: y, inverted: false, momentum: momentum)
                sampleTime += 0.04
                let beganAt = event.phase == .began || event.phase == .mayBegin ? point : nil
                if offset == 0 || !view.handleRevealScrollWheel(event, at: beganAt) {
                    view.scrollWheel(with: event, at: point)
                }
                CATransaction.flush()
                XCTAssertEqual(scroll.scrollOffset.y, offset)
            }

            try send(128)
            try send(1, x: openingDelta)
            var dx = CGFloat(openingDelta)
            XCTAssertEqual(layer.transform.m41, dx, accuracy: 0.01)
            for (x, y) in [(Int32(17), Int32(3)), (12, -24), (0, 7), (28, -2), (-9, 3)] {
                try send(2, x: x, y: y)
                dx += CGFloat(x)
                XCTAssertTrue(view.revealSession?.element === row)
                XCTAssertEqual(layer.transform.m41, dx, accuracy: 0.01)
                let highlighted = view.runtime.value(of: "highlighted")?.asString
                view.runtime.set("highlighted", .string(highlighted == id ? "" : id))
                view.updateNow()
                drainMainTurn()
                XCTAssertEqual(layer.transform.m41, dx, accuracy: 0.01)
            }
            XCTAssertGreaterThan(try XCTUnwrap(view.revealSession).container.bounds.width, 0)
            try send(4)
            XCTAssertTrue(view.isRevealOpen)
            XCTAssertFalse(try XCTUnwrap(view.revealSession).tracking)
            for phase in [Int64(1), 2, 3] { try send(0, x: 3, y: -30, momentum: phase) }
            XCTAssertTrue(view.isRevealOpen)
            XCTAssertTrue(forwarded.isEmpty)
            XCTAssertTrue(swipeActions.isEmpty)
            view.closeReveal(animated: false)
        }
    }

    func testHorizontalBeginPolicyForwardsVerticalAndUnclaimedGestures() throws {
        let (view, window) = try makeSwipeView(bundled: true)
        defer { window.close() }
        view.requiresHorizontalRevealStart = true
        view.revealScrollInverted = { false }
        let row = try XCTUnwrap(view.element(id: "cp0.0.-1"))
        let point = center(of: row, in: view)
        var forwarded: [NSEvent.Phase] = []
        view.shouldScroll = { event in
            forwarded.append(event.phase)
            return false
        }

        for (x, y) in [(Int32(0), Int32(0)), (17, 3), (0, -12)] {
            for event in [try wheel(phase: 128), try wheel(phase: 1, x: x, y: y, inverted: false),
                          try wheel(phase: 2, x: 41, y: -9, inverted: false), try wheel(phase: 4)] {
                let startPoint = event.phase == .began || event.phase == .mayBegin ? point : nil
                XCTAssertFalse(view.handleRevealScrollWheel(event, at: startPoint))
                view.scrollWheel(with: event, at: point)
            }
            XCTAssertEqual(forwarded, [.mayBegin, .began, .changed, .ended])
            XCTAssertNil(view.revealSession)
            forwarded.removeAll()
        }
    }

    func testHorizontalBeginPolicyIgnoresStartAndTerminalDeltas() throws {
        let (view, window) = try makeSwipeView(bundled: true)
        defer { window.close() }
        view.requiresHorizontalRevealStart = true
        view.revealScrollInverted = { false }
        let row = try XCTUnwrap(view.element(id: "cp0.0.-1"))
        let point = center(of: row, in: view)
        let layer = try XCTUnwrap(row.renderObject as? CALayer)
        var forwarded: [NSEvent.Phase] = []
        var claimed: [NSEvent.Phase] = []
        view.onClaimedRevealScroll = { claimed.append($0.phase) }
        view.shouldScroll = { event in
            forwarded.append(event.phase)
            return false
        }

        for terminalPhase: Int64 in [4, 8] {
            XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 1, x: 18, inverted: false), at: point))
            let session = try XCTUnwrap(view.revealSession)
            XCTAssertTrue(session.tracking)
            XCTAssertEqual(layer.transform.m41, 0)

            XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 2, x: 40, y: 9, inverted: false), at: nil))
            XCTAssertEqual(layer.transform.m41, 0)
            XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 2, x: 18, y: -30, inverted: false), at: nil))
            XCTAssertEqual(layer.transform.m41, 18)
            XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 2, x: -18, inverted: false), at: nil))

            let terminal = try wheel(phase: terminalPhase, x: 400, inverted: false)
            XCTAssertFalse(view.handleRevealScrollWheel(terminal, at: nil))
            view.scrollWheel(with: terminal, at: point)
            XCTAssertEqual(forwarded, [terminal.phase])
            XCTAssertEqual(claimed, [.began, .changed, .changed, .changed])
            forwarded.removeAll()
            claimed.removeAll()
            XCTAssertFalse(session.tracking)
            XCTAssertEqual(session.lastTranslation, 0)
            XCTAssertFalse(view.isRevealOpen)
            XCTAssertTrue(swipeActions.isEmpty)
            XCTAssertFalse(view.handleRevealScrollWheel(try wheel(phase: 0, y: -30, momentum: 1), at: nil))
            view.closeReveal(animated: false)
        }

        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 1, x: 1, inverted: false), at: point))
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 2, inverted: false), at: nil))
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 2, x: 60, inverted: false), at: nil))
        let cancellation = try wheel(phase: 8, y: -8, inverted: false)
        XCTAssertFalse(view.handleRevealScrollWheel(cancellation, at: nil))
        view.scrollWheel(with: cancellation, at: point)
        XCTAssertTrue(view.isRevealOpen)
        XCTAssertTrue(swipeActions.isEmpty)
    }

    func testBundledUnflattenedChatRowHasALayerForSwipeActions() throws {
        let (view, window) = try makeView(pinned: 0, rest: 1, bundled: true)
        defer { window.close() }
        view.hostedViewsFollowScroll = true
        view.updateNow()
        let row = try XCTUnwrap(view.element(id: "cp0.0.-1"))
        let layer = try XCTUnwrap(row.renderObject as? CALayer)
        let point = center(of: row, in: view)
        view.scrollWheel(with: try wheel(phase: 1, x: -6), at: point)
        view.scrollWheel(with: try wheel(phase: 2, x: -64), at: point)
        XCTAssertEqual(layer.transform.m41, -70)
    }

    func testLeftPartialSwipeClosesThePreviouslyOpenedRowInRTL() throws {
        let (view, window) = try makeSwipeView()
        defer { window.close() }
        view.userInterfaceLayoutDirection = .rightToLeft
        view.updateNow()
        let first = try XCTUnwrap(view.element(id: "cp2.2.-1"))
        let second = try XCTUnwrap(view.element(id: "cp3.3.-1"))

        try partialSwipe(view, at: center(of: first, in: view), x: 64)
        let previous = try XCTUnwrap(view.revealSession)
        XCTAssertTrue(previous.element === first)
        XCTAssertTrue(view.isRevealOpen)

        try partialSwipe(view, at: center(of: second, in: view), x: -64)
        let next = try XCTUnwrap(view.revealSession)
        XCTAssertTrue(next.element === second)
        XCTAssertEqual(next.direction, -1)
        XCTAssertEqual(next.options.map(\.id), ["pin"])
        XCTAssertEqual(previous.motion.body.target, 0)
        XCTAssertTrue(view.isRevealOpen)
        XCTAssertTrue(swipeActions.isEmpty)
    }

    func testFullSwipeRunsTheChatRowActionOnce() throws {
        let (view, window) = try makeSwipeView()
        defer { window.close() }
        let row = try XCTUnwrap(view.element(id: "cp2.2.-1"))
        let point = center(of: row, in: view)
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 1, x: -6), at: point))
        let confirmation = try XCTUnwrap(view.revealSession).motion.parameters.confirmationDistance
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 2, x: -Int32(confirmation - 7)), at: nil))
        XCTAssertFalse(try XCTUnwrap(view.revealSession).motion.isArmed)
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 2, x: -16), at: nil))
        XCTAssertTrue(try XCTUnwrap(view.revealSession).motion.isArmed)
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 4), at: nil))
        XCTAssertFalse(view.handleRevealScrollWheel(try wheel(phase: 4), at: nil))
        XCTAssertEqual(swipeActions, [[.string(row.style.id), .string("pin")]])
    }

    func testHorizontalBeginPolicyCommitsAnArmedCancellationOnce() throws {
        let (view, window) = try makeSwipeView()
        defer { window.close() }
        view.requiresHorizontalRevealStart = true
        view.revealScrollInverted = { false }
        let row = try XCTUnwrap(view.element(id: "cp2.2.-1"))
        let point = center(of: row, in: view)
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 1, x: -1, inverted: false), at: point))
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 2, inverted: false), at: nil))
        let armedDistance = try XCTUnwrap(view.revealSession).motion.parameters.armedDistance
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 2, x: -Int32(armedDistance.rounded(.up)) - 1, inverted: false), at: nil))
        XCTAssertTrue(try XCTUnwrap(view.revealSession).motion.isArmed)
        let cancelled = try wheel(phase: 8, inverted: false)
        XCTAssertFalse(view.handleRevealScrollWheel(cancelled, at: nil))
        view.scrollWheel(with: cancelled, at: point)
        XCTAssertEqual(swipeActions, [[.string(row.style.id), .string("pin")]])
    }

    func testReadSwipeClosesWhenTheRowActionUpdates() throws {
        let (view, window) = try makeSwipeView()
        defer { window.close() }
        let row = try XCTUnwrap(view.element(id: "cp2.2.-1"))
        let point = center(of: row, in: view)
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 1, x: 6), at: point))
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 2, x: 300), at: nil))
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 4), at: nil))
        XCTAssertTrue(view.isRevealOpen)
        XCTAssertEqual(swipeActions, [[.string(row.style.id), .string("read")]])

        push?(.record([
            "head": .list([]), "pinned": .list([chat(0, pinned: true), chat(1, pinned: true)]),
            "rest": .list((2..<22).map { chat($0, unread: $0 == 2) }),
        ]))
        view.updateNow()
        XCTAssertFalse(view.isRevealOpen)
    }

    func testVerticalIntentWinsBeforeTheChatRowMoves() throws {
        let (view, window) = try makeSwipeView()
        defer { window.close() }
        let row = try XCTUnwrap(view.element(id: "cp0.0.-1"))
        let layer = try XCTUnwrap(row.renderObject as? CALayer)
        let scroll = try XCTUnwrap(view.firstScroll())
        let point = center(of: row, in: view)
        let headless = window.screen == nil
        var forwarded: [NSEvent.Phase] = []
        view.shouldScroll = { event in forwarded.append(event.phase); return headless }
        view.scrollWheel(with: try wheel(phase: 1), at: point)
        XCTAssertTrue(forwarded.isEmpty)
        view.scrollWheel(with: try wheel(phase: 2, x: 1, y: -25), at: point)
        view.scrollWheel(with: try wheel(phase: 2, x: -35, y: -2), at: point)
        view.scrollWheel(with: try wheel(phase: 4), at: point)
        XCTAssertEqual(forwarded, [.began, .changed, .changed, .ended])
        XCTAssertNil(view.revealSession)
        XCTAssertEqual(layer.transform.m41, 0)
        if headless { XCTAssertEqual(scroll.scrollOffset.y, 27) }
        XCTAssertTrue(swipeActions.isEmpty)
    }

    private func makeSwipeView(bundled: Bool = false) throws -> (LoomView, NSWindow) {
        let (view, window) = try makeView(pinned: 2, rest: 20, bundled: bundled)
        view.hostedViewsFollowScroll = true
        view.onRevealChange = { [weak view] id in view?.runtime.set("revealing", .string(id ?? "")) }
        view.updateNow()
        return (view, window)
    }

    private func center(of row: Element, in view: LoomView) -> CGPoint {
        let frame = view.absoluteFrame(row)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func partialSwipe(_ view: LoomView, at point: CGPoint, x: Int32) throws {
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 1, x: x / 8), at: point))
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 2, x: x), at: nil))
        XCTAssertEqual(view.revealSession?.motion.body.value, Double(abs(x + x / 8)))
        XCTAssertTrue(view.handleRevealScrollWheel(try wheel(phase: 4), at: nil))
    }

    private func wheel(phase: Int64, x: Int32 = 0, y: Int32 = 0, inverted: Bool = LoomNavigationView.isScrollInverted, momentum: Int64 = 0) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                          wheel1: y, wheel2: inverted ? x : -x, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }

    private func runWindowed(pinned: Int, window: Int, shift: Int, step: CGFloat, structural: Double?, native: Bool = false, drop: Bool = true) throws {
        let (view, win) = try makeView(pinned: pinned, rest: window)
        defer { win.close() }
        if let structural { view.structuralAnimation = structural }
        if native {
            view.hostedViewsFollowScroll = true
            view.updateNow()
            CATransaction.flush()
        }
        view.lazyKeep = 10
        func spin() { drainMainTurn() }
        guard let scroll = view.firstScroll() else { return XCTFail("no scroll") }
        var start = pinned
        var failures = check(view, "open")
        var n = 0
        while n < 300 && failures.count < 8 {
            view.scroll(scroll, by: step)
            CATransaction.flush()
            spin()
            n += 1
            failures += check(view, "step \(n) offset \(scroll.scrollOffset.y)")
            if scroll.scrollOffset.y + scroll.frame.height > scroll.contentSize.height - 1200 {
                if drop { start += shift }
                let end = start + window + (drop ? 0 : n * 2)
                let before = scroll.scrollOffset.y
                func firstVisible() -> String {
                    let top = view.absoluteFrame(scroll).minY
                    let r = rowElements(view).map { ($0.0, view.absoluteFrame($0.1).minY - top) }.filter { $0.1 >= -1 }.min { $0.1 < $1.1 }
                    return r.map { "\($0.0)@\($0.1)" } ?? "-"
                }
                let visBefore = firstVisible()
                push?(rows(pinned: pinned, range: start..<end))
                view.updateNow()
                CATransaction.flush()
                if ProcessInfo.processInfo.environment["CL_DEBUG"] != nil { print("page \(start): first \(visBefore) -> \(firstVisible()) offset \(before) -> \(scroll.scrollOffset.y), content \(scroll.contentSize.height), realised \(view.runtime.lazyForEaches.map { $0.children.count })") }
                failures += check(view, "page \(start) at step \(n) offset \(scroll.scrollOffset.y)")
                for k in 0..<4 {
                    spin()
                    failures += check(view, "page \(start) +\(k) offset \(scroll.scrollOffset.y)")
                }
            }
        }
        if drop { XCTAssertGreaterThan(start, pinned, "the window never moved") }
        XCTAssertEqual(failures, [], failures.prefix(8).joined(separator: "\n"))
    }

    private func firstVisible(_ view: LoomView, _ scroll: Element) -> (key: String, y: CGFloat)? {
        let top = view.absoluteFrame(scroll).minY
        var best: (key: String, y: CGFloat)?
        for fe in view.runtime.lazyForEaches {
            for row in fe.children {
            guard let e = firstLayered(row), let key = view.runtime.rowKey(of: row)?.asString else { continue }
            let y: CGFloat = view.absoluteFrame(e).minY - top
            let h: CGFloat = e.frame.height
            guard h > 2, y + h > 0.5, y < scroll.frame.height else { continue }
            if best == nil || y < best!.y { best = (key, y) }
            }
        }
        return best
    }

    private func scrollStep(_ view: LoomView, _ scroll: Element, _ dy: CGFloat, native: Bool) {
        view.scroll(scroll, by: dy)
        CATransaction.flush()
    }

    private func pageSwapKeepsFirstVisibleRow(native: Bool, structural: Double?, scheduled: Bool = false) throws {
        let (view, win) = try makeView(pinned: 5, rest: 100)
        defer { win.close() }
        if let structural { view.structuralAnimation = structural }
        if native {
            view.hostedViewsFollowScroll = true
            view.updateNow()
            CATransaction.flush()
        }
        guard let scroll = view.firstScroll() else { return XCTFail("no scroll") }
        for _ in 0 ..< 70 { scrollStep(view, scroll, 37, native: native) }
        var failures: [String] = []
        let windows: [(String, Range<Int>)] = [("drop 25 above", 30 ..< 130), ("insert 25 above", 5 ..< 105), ("drop 15 above, grow below", 20 ..< 180), ("insert 10 above, drop below", 10 ..< 90)]
        for (what, range) in windows {
            guard let before = firstVisible(view, scroll) else { return XCTFail("no visible row") }
            push?(rows(pinned: 5, range: range))
            if scheduled {
                waitForPendingUpdates(view)
            } else {
                view.updateNow()
                CATransaction.flush()
            }
            drainMainTurn()
            guard let after = firstVisible(view, scroll) else { return XCTFail("no visible row after \(what)") }
            if after.key != before.key || abs(after.y - before.y) > 0.5 {
                failures.append("\(what): first visible \(before.key)@\(before.y) became \(after.key)@\(after.y), offset \(scroll.scrollOffset.y)")
            }
            failures += check(view, what)
        }
        XCTAssertEqual(failures, [], failures.prefix(8).joined(separator: "\n"))
    }

    func testPageSwapKeepsFirstVisibleRow() throws { try pageSwapKeepsFirstVisibleRow(native: false, structural: nil) }
    func testPageSwapKeepsFirstVisibleRowAnimated() throws { try pageSwapKeepsFirstVisibleRow(native: false, structural: 0.2) }
    func testNativePageSwapKeepsFirstVisibleRow() throws { try pageSwapKeepsFirstVisibleRow(native: true, structural: 0.2) }
    func testScheduledPageSwapKeepsFirstVisibleRow() throws { try pageSwapKeepsFirstVisibleRow(native: false, structural: 0.2, scheduled: true) }
    func testNativeScheduledPageSwapKeepsFirstVisibleRow() throws { try pageSwapKeepsFirstVisibleRow(native: true, structural: 0.2, scheduled: true) }

    private func twoWayHistory(native: Bool) throws {
        let total = 1000, window = 100, half = 50
        var range = 0 ..< window
        let (view, win) = try makeView(pinned: 0, rest: window)
        defer { win.close() }
        view.structuralAnimation = 0.2
        view.lazyKeep = 10
        if native {
            view.hostedViewsFollowScroll = true
            view.updateNow()
            CATransaction.flush()
        }
        guard let scroll = view.firstScroll() else { return XCTFail("no scroll") }
        func y(of key: String) -> CGFloat? {
            let top = view.absoluteFrame(scroll).minY
            for fe in view.runtime.lazyForEaches {
                for row in fe.children where view.runtime.rowKey(of: row)?.asString == key {
                    guard let e = firstLayered(row) else { return nil }
                    return view.absoluteFrame(e).minY - top
                }
            }
            return nil
        }
        var failures: [String] = []
        var requests: [String] = []
        var lastY: CGFloat? = scroll.scrollOffset.y
        func apply(_ next: Range<Int>, top: Bool) {
            guard next != range, let before = firstVisible(view, scroll) else { return }
            let hold = top && scroll.scrollOffset.y <= 0.5 ? view.scrollPosition() : nil
            range = next
            push?(rows(pinned: 0, range: range))
            if let hold {
                view.setScrollPosition(hold)
                view.setScrollPosition(nil)
            } else {
                view.updateNow()
            }
            CATransaction.flush()
            lastY = nil
            guard let after = y(of: before.key) else { return failures.append("window \(range): \(before.key) is gone") }
            if abs(after - before.y) > 0.5 { failures.append("window \(range) (\(top ? "top" : "bottom")): \(before.key) jumped from \(before.y) to \(after)") }
            failures += check(view, "window \(range)")
        }
        func pageIfNeeded() {
            let y = scroll.scrollOffset.y
            if y + scroll.frame.height > scroll.contentSize.height - 1200, range.upperBound < total {
                requests.append("bottom \(range.upperBound)")
                let center = range.upperBound - 1
                apply(max(0, center - half) ..< min(total, center + half), top: false)
            } else if let last = lastY, y < last, y < 1200, range.lowerBound > 0 {
                requests.append("top \(range.lowerBound)")
                let center = range.lowerBound
                apply(max(0, center - half) ..< min(total, center + half), top: true)
            }
            lastY = scroll.scrollOffset.y
        }
        var bottoms = 0, tops = 0, steps = 0
        while bottoms < 5 && steps < 2000 && failures.count < 8 {
            guard let before = firstVisible(view, scroll) else { return XCTFail("no visible row") }
            let y0 = scroll.scrollOffset.y
            scrollStep(view, scroll, 53, native: native)
            steps += 1
            if let after = y(of: before.key), abs((before.y - after) - (scroll.scrollOffset.y - y0)) > 0.5 { failures.append("down step \(steps): \(before.key) moved \(before.y - after), offset \(scroll.scrollOffset.y - y0)") }
            let n = requests.count
            pageIfNeeded()
            bottoms += requests[n...].filter { $0.hasPrefix("bottom") }.count
        }
        XCTAssertEqual(bottoms, 5, "the bottom load fired \(bottoms) times")
        XCTAssertGreaterThanOrEqual(range.lowerBound, 5 * half - half, "the window is at \(range) after five bottom loads")
        while (range.lowerBound > 0 || scroll.scrollOffset.y > 0.5) && steps < 4000 && failures.count < 8 {
            guard let before = firstVisible(view, scroll) else { return XCTFail("no visible row") }
            let y0 = scroll.scrollOffset.y
            scrollStep(view, scroll, -53, native: native)
            steps += 1
            if let after = y(of: before.key), abs((before.y - after) - (scroll.scrollOffset.y - y0)) > 0.5 { failures.append("up step \(steps): \(before.key) moved \(before.y - after), offset \(scroll.scrollOffset.y - y0)") }
            let n = requests.count
            pageIfNeeded()
            tops += requests[n...].filter { $0.hasPrefix("top") }.count
        }
        XCTAssertGreaterThanOrEqual(tops, 5, "the top load fired \(tops) times: \(requests)")
        XCTAssertEqual(range.lowerBound, 0, "scrolling up never reached the newest chats")
        XCTAssertEqual(firstVisible(view, scroll)?.key, "cp0.0.-1")
        XCTAssertEqual(failures, [], failures.prefix(8).joined(separator: "\n"))
    }

    private func mixedRow(_ n: Int) -> Value {
        switch n % 9 {
        case 3: return .record(["id": .string("tall\(n)"), "kind": .string("pending"), "height": .double(104)])
        case 6: return .record(["id": .string("pending\(n)"), "kind": .string("pending"), "height": .double(44)])
        default: return chat(n)
        }
    }

    private func mixedRows(_ order: [Int], _ range: Range<Int>) -> Value {
        .record([
            "head": .list([.record(["id": .string("archive"), "kind": .string("pending"), "height": .double(62)]), .record(["id": .string("space"), "kind": .string("pending"), "height": .double(1)])]),
            "pinned": .list((0..<4).map { chat(10_000 + $0, pinned: true) }),
            "rest": .list(order[range].map { mixedRow($0) }),
        ])
    }

    private func mixedLive(native: Bool, live: Bool) throws {
        let total = 1000, window = 100, half = 50
        var order = Array(0 ..< total)
        var range = 0 ..< window
        let (view, win) = try makeView(pinned: 0, rest: 0)
        defer { win.close() }
        view.structuralAnimation = 0.2
        view.lazyKeep = 10
        if native { view.hostedViewsFollowScroll = true }
        push?(mixedRows(order, range))
        view.updateNow()
        CATransaction.flush()
        guard let scroll = view.firstScroll() else { return XCTFail("no scroll") }
        func spin() { drainMainTurn() }
        func y(of key: String) -> CGFloat? {
            let top = view.absoluteFrame(scroll).minY
            for fe in view.runtime.lazyForEaches {
                for row in fe.children where view.runtime.rowKey(of: row)?.asString == key {
                    guard let e = firstLayered(row) else { return nil }
                    return view.absoluteFrame(e).minY - top
                }
            }
            return nil
        }
        func visibleKeys() -> Set<String> {
            var out = Set<String>()
            let top = view.absoluteFrame(scroll).minY
            for fe in view.runtime.lazyForEaches {
                for row in fe.children {
                    guard let key = view.runtime.rowKey(of: row)?.asString, let e = row.layoutChildren.first else { continue }
                    let y = view.absoluteFrame(e).minY - top
                    if y + e.frame.height > -150 && y < scroll.frame.height + 150 { out.insert(key) }
                }
            }
            return out
        }
        var failures: [String] = []
        var lastY: CGFloat? = scroll.scrollOffset.y
        var tick = 0
        func deliver(_ what: String, top: Bool) {
            guard let before = firstVisible(view, scroll) else { return }
            let hold = top && scroll.scrollOffset.y <= 0.5 ? view.scrollPosition() : nil
            push?(mixedRows(order, range))
            if let hold {
                view.setScrollPosition(hold)
                view.setScrollPosition(nil)
            } else if tick % 2 == 0 {
                view.updateNow()
            } else {
                waitForPendingUpdates(view)
            }
            CATransaction.flush()
            lastY = nil
            guard let after = y(of: before.key) else { return failures.append("\(what): \(before.key) is gone") }
            if abs(after - before.y) > 0.5 { failures.append("\(what) at \(scroll.scrollOffset.y): \(before.key) jumped from \(before.y) to \(after)") }
            for k in 0 ..< 2 {
                spin()
                if let later = y(of: before.key), abs(later - before.y) > 0.5 { failures.append("\(what) +\(k): \(before.key) drifted from \(before.y) to \(later)"); break }
            }
            if !top { RunLoop.current.run(until: Date().addingTimeInterval(view.structuralAnimation + 0.05)) }
            failures += check(view, what)
        }
        func liveUpdate() {
            tick += 1
            guard live else { return }
            let visible = visibleKeys()
            let chats = order.indices.filter { i in
                let n = order[i]
                return n % 9 != 3 && n % 9 != 6 && !visible.contains("cp\(n).\(n).-1") && i > 0
            }
            guard let pick = chats.dropFirst(tick * 7 % max(1, chats.count / 2)).first else { return }
            let n = order.remove(at: pick)
            order.insert(n, at: 0)
            deliver("message \(tick) moves cp\(n) from \(pick) to the top (window \(range))", top: false)
        }
        func pageIfNeeded() {
            let y = scroll.scrollOffset.y
            if y + scroll.frame.height > scroll.contentSize.height - 1200, range.upperBound < total {
                let center = range.upperBound - 1
                range = max(0, center - half) ..< min(total, center + half)
                deliver("bottom page \(range)", top: false)
            } else if let last = lastY, y < last, y < 1200, range.lowerBound > 0 {
                let center = range.lowerBound
                range = max(0, center - half) ..< min(total, center + half)
                deliver("top page \(range)", top: true)
            }
            lastY = scroll.scrollOffset.y
        }
        var steps = 0
        func step(_ dy: CGFloat) {
            guard let before = firstVisible(view, scroll) else { return failures.append("no visible row") }
            let y0 = scroll.scrollOffset.y
            scrollStep(view, scroll, dy, native: native)
            spin()
            steps += 1
            let free = scroll.scrollOffset.y > 0.5 && scroll.scrollOffset.y < scroll.maxScrollOffset - 0.5
            if let after = y(of: before.key), free, abs((before.y - after) - dy) > 0.5 { failures.append("step \(steps) by \(dy): \(before.key) moved \(before.y - after), offset moved \(scroll.scrollOffset.y - y0)") }
            if steps % 5 == 0 { liveUpdate() }
            pageIfNeeded()
        }
        while range.upperBound < 600 && steps < 1500 && failures.count < 8 { step(61) }
        XCTAssertGreaterThanOrEqual(range.upperBound, 600)
        while (range.lowerBound > 0 || scroll.scrollOffset.y > 0.5) && steps < 3500 && failures.count < 8 { step(-61) }
        XCTAssertEqual(range.lowerBound, 0)
        XCTAssertEqual(failures, [], failures.prefix(8).joined(separator: "\n"))
    }

    func testMixedHeightsTwoWayPagingNeverJumps() throws { try mixedLive(native: false, live: false) }
    func testNativeMixedHeightsTwoWayPagingNeverJumps() throws { try mixedLive(native: true, live: false) }
    func testMixedHeightsLiveUpdatesWhileScrollingNeverJump() throws { try mixedLive(native: false, live: true) }
    func testNativeMixedHeightsLiveUpdatesWhileScrollingNeverJump() throws { try mixedLive(native: true, live: true) }

    private func scrollUpFromDeepHistory(native: Bool) throws {
        let (view, win) = try makeView(pinned: 5, rest: 100)
        defer { win.close() }
        view.structuralAnimation = 0.2
        view.lazyKeep = 10
        if native {
            view.hostedViewsFollowScroll = true
            view.updateNow()
            CATransaction.flush()
        }
        guard let scroll = view.firstScroll() else { return XCTFail("no scroll") }
        var start = 5
        for _ in 0 ..< 600 {
            scrollStep(view, scroll, 97, native: native)
            if scroll.scrollOffset.y + scroll.frame.height > scroll.contentSize.height - 1200 {
                start += 50
                push?(rows(pinned: 0, range: start ..< start + 100))
                view.updateNow()
                CATransaction.flush()
            }
            if start >= 500 { break }
        }
        XCTAssertGreaterThanOrEqual(start, 500)
        XCTAssertGreaterThan(scroll.scrollOffset.y, 1000)
        push?(rows(pinned: 5, range: 5 ..< 55))
        view.updateNow()
        view.scroll(scroll, toOffset: 0, animated: true)
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline && scroll.scrollOffset.y > 0.5 { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005)); CATransaction.flush() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        CATransaction.flush()
        XCTAssertEqual(scroll.scrollOffset.y, 0, accuracy: 0.5)
        let first = try XCTUnwrap(firstVisible(view, scroll))
        XCTAssertEqual(first.key, "cp0.0.-1")
        XCTAssertEqual(first.y, 0, accuracy: 0.5)
        let firstUnpinned = try XCTUnwrap(view.element(id: "cp5.5.-1"))
        XCTAssertEqual(view.absoluteFrame(firstUnpinned).minY - view.absoluteFrame(scroll).minY, 350, accuracy: 0.5)
        XCTAssertEqual(check(view, "after scroll up"), [])
    }

    func testScrollUpFromDeepHistoryLandsAtTheTop() throws { try scrollUpFromDeepHistory(native: false) }
    func testNativeScrollUpFromDeepHistoryLandsAtTheTop() throws { try scrollUpFromDeepHistory(native: true) }

    func testTwoWayHistoryNeverJumps() throws { try twoWayHistory(native: false) }
    func testNativeTwoWayHistoryNeverJumps() throws { try twoWayHistory(native: true) }

    private func element(withId id: String, in e: Element) -> Element? {
        if e.style.id == id, e.renderObject is CALayer { return e }
        for c in e.children { if let x = element(withId: id, in: c) { return x } }
        return nil
    }

    private func visibleRows(_ view: LoomView, _ scroll: Element) -> [String: CGFloat] {
        let top = view.absoluteFrame(scroll).minY
        var out: [String: CGFloat] = [:]
        for fe in view.runtime.lazyForEaches {
            for row in fe.children {
                guard let key = view.runtime.rowKey(of: row)?.asString, let e = row.layoutChildren.first else { continue }
                let y: CGFloat = view.absoluteFrame(e).minY - top
                guard e.frame.height > 2, y + e.frame.height > 0.5, y < scroll.frame.height else { continue }
                out[key] = y
                if let p = firstLayered(row), let l = p.renderObject as? CALayer {
                    out[key + "@presented"] = layerFrame(l, in: (scroll.renderObject as! ScrollLayer).content, presented: true).minY - scroll.scrollOffset.y - (view.absoluteFrame(p).minY - top - y)
                }
            }
        }
        return out
    }

    private func selectionKeepsRowsInPlace(native: Bool, scheduled: Bool) throws {
        let (view, win) = try makeView(pinned: 5, rest: 100)
        defer { win.close() }
        view.structuralAnimation = 0.2
        if native {
            view.hostedViewsFollowScroll = true
            view.updateNow()
            CATransaction.flush()
        }
        guard let scroll = view.firstScroll() else { return XCTFail("no scroll") }
        for _ in 0 ..< 40 { scrollStep(view, scroll, 37, native: native) }
        var failures: [String] = []
        let candidates = visibleRows(view, scroll).filter { !$0.key.hasSuffix("@presented") && $0.value >= 0 && $0.value < scroll.frame.height - 70 }.sorted { $0.value < $1.value }.map(\.key)
        XCTAssertGreaterThan(candidates.count, 4)
        for (n, key) in ([candidates[1], candidates[3], candidates[2], candidates[0], ""] as [String]).enumerated() {
            let before = visibleRows(view, scroll)
            view.runtime.set("selected", .string(key))
            _ = view.handle("highlight", [.string(key)])
            if scheduled {
                waitForPendingUpdates(view)
            } else {
                view.updateNow()
                CATransaction.flush()
            }
            for k in 0 ..< 3 {
                let after = visibleRows(view, scroll)
                for (id, y) in before {
                    guard let z = after[id] else { failures.append("select \(n) +\(k): \(id) left the screen"); continue }
                    if abs(z - y) > 0.5 { failures.append("select \(n) \(key) +\(k): \(id) moved from \(y) to \(z)") }
                }
                drainMainTurn()
            }
        }
        XCTAssertEqual(failures, [], failures.prefix(8).joined(separator: "\n"))
    }

    func testSelectingAVisibleChatMovesNothing() throws { try selectionKeepsRowsInPlace(native: false, scheduled: false) }
    func testNativeScheduledSelectingAVisibleChatMovesNothing() throws { try selectionKeepsRowsInPlace(native: true, scheduled: true) }

    func testPageSwapWhileScrollingKeepsRowsApart() throws { try runWindowed(pinned: 0, window: 100, shift: 50, step: 37, structural: nil) }
    func testPageSwapWithPinnedChatsKeepsRowsApart() throws { try runWindowed(pinned: 5, window: 100, shift: 50, step: 37, structural: nil) }
    func testPageSwapWithStructuralAnimationKeepsRowsApart() throws { try runWindowed(pinned: 5, window: 100, shift: 50, step: 37, structural: 0.2) }

    func testNativePageSwapKeepsRowsApart() throws { try runWindowed(pinned: 5, window: 100, shift: 50, step: 37, structural: 0.2, native: true) }
    func testNativeLoadMoreKeepsRowsApart() throws { try runWindowed(pinned: 5, window: 100, shift: 50, step: 37, structural: 0.2, native: true, drop: false) }

    func testScrollingKeepsRowsApart() throws { try run(pinned: 0, rest: 600, step: 37) }
    func testScrollingWithPinnedChatsKeepsRowsApart() throws { try run(pinned: 5, rest: 600, step: 37) }
    func testFastScrollingKeepsRowsApart() throws { try run(pinned: 5, rest: 600, step: 411) }
}
