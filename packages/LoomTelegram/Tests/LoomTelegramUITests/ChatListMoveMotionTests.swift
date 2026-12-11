import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI

final class ChatListMoveMotionTests: XCTestCase {
    private final class Avatars: LoomImageSource {
        let image: CGImage = {
            let context = CGContext(data: nil, width: 50, height: 50, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(red: 0.1, green: 0.45, blue: 0.8, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
            return context.makeImage()!
        }()

        func handles(_ name: String) -> Bool { name.hasPrefix("peer:") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(image, false)
            return nil
        }
    }

    private let rowHeight: CGFloat = 70
    private let viewport = CGRect(x: 0, y: 0, width: 380, height: 490)
    private let duration: Double = 0.2

    private func chat(_ index: Int, pinned: Bool = false, text: String = "Hello", date: String = "09:00", state: String = "") -> Value {
        .record([
            "id": .string("chat-\(index)"), "kind": .string("chat"),
            "avatar": .string("peer:\(index)"), "label": .string("Chat \(index)"),
            "title": .string("Chat \(index)"), "titleColor": .string("text"),
            "date": .string(date), "text": .spans(LoomParsedSpans(plain: text)),
            "badge": .string(""), "typing": .string(""), "status": .string(""),
            "online": .bool(false), "reaction": .bool(false), "canMove": .bool(pinned),
            "compact": .bool(false),
            "topic": .string(""), "topicIcon": .string(""), "ring": .string(""),
            "mark": .string(""), "state": .string(state), "timer": .string(""),
            "inset": .double(70), "height": .double(70), "pinned": .bool(pinned),
            "next": .string(index == 59 ? "" : "chat-\(index + 1)"),
        ])
    }

    private struct Setup {
        var pinned = 2
        var archive = false
        var storySpace: Int?
        var crossfades = false
        var offset: CGFloat = 0
        var selected = ""
    }

    private func makeView(_ setup: Setup) throws -> (LoomView, NSWindow) {
        let packages = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = packages.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.list.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatList.rows") { _, _, _ in {} }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                     modules: LoomScreenBuild.moduleFiles(root: url.deletingLastPathComponent()))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: viewport, images: Avatars(), trust: .app, rendersInitially: false)
        view.structuralAnimation = duration
        view.lazyMargin = 0.25
        view.coalescesListScrollUpdates = true
        view.crossfadesListMoves = setup.crossfades
        view.fadesOffscreenListMoves = !setup.crossfades
        view.listMoveBackdrop = setup.crossfades ? nil : "card"
        view.rigidListRows = true
        view.runtime.rowHeightHint = { _, item in
            guard case let .record(fields) = item, fields["kind"]?.asString != "space",
                  let height = fields["height"]?.asDouble else { return nil }
            return CGFloat(height)
        }
        var head: [Value] = []
        if let storySpace = setup.storySpace {
            view.runtime.set("spaceHeight", .int(storySpace))
            head.append(.record(["id": "space", "kind": "space"]))
        }
        if setup.archive {
            head.append(.record(["id": "archive", "kind": "pending", "height": 1, "next": "chat-0"]))
        }
        view.runtime.set("rows", .record([
            "head": .list(head),
            "pinned": .list((0..<setup.pinned).map { chat($0, pinned: true) }),
            "rest": .list((setup.pinned..<60).map { chat($0) }),
        ]))
        let window = NSWindow(contentRect: viewport.offsetBy(dx: -12000, dy: -12000), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        if !setup.selected.isEmpty { view.runtime.set("selected", .string(setup.selected)) }
        view.updateNow()
        if setup.offset != 0, let scroll = view.firstScroll() {
            view.scroll(scroll, toOffset: setup.offset, animated: false)
            view.updateNow()
        }
        CATransaction.flush()
        return (view, window)
    }

    private func topLayers(in element: Element) -> [CALayer] {
        if let layer = element.renderObject as? CALayer, layer.superlayer != nil { return [layer] }
        return element.children.flatMap(topLayers)
    }

    private func rowLayer(_ view: LoomView, _ key: String) throws -> CALayer {
        try XCTUnwrap(view.element(id: key).map(topLayers)?.first, key)
    }

    private func register(_ view: LoomView, keys: Range<Int>, into map: inout [ObjectIdentifier: (CALayer, String)]) {
        for index in keys {
            guard let element = view.element(id: "chat-\(index)") else { continue }
            for layer in topLayers(in: element) {
                map[ObjectIdentifier(layer)] = (layer, "chat-\(index)")
            }
        }
    }

    private struct Copy {
        let key: String
        let frame: CGRect
        let opacity: Float
    }

    private struct Frame {
        let time: Double
        let offset: CGFloat
        let copies: [Copy]

        func copies(of key: String) -> [Copy] { copies.filter { $0.key == key } }
    }

    private func presentedFrame(_ layer: CALayer, root: CALayer) -> (CGRect, Float)? {
        guard let presented = layer.presentation(), let rootPresented = root.presentation() else { return nil }
        var opacity = presented.opacity
        var ancestor = layer.superlayer
        while let current = ancestor, current !== root {
            opacity *= current.presentation()?.opacity ?? current.opacity
            ancestor = current.superlayer
        }
        return (presented.convert(presented.bounds, to: rootPresented), opacity)
    }

    private func attached(_ layer: CALayer, to root: CALayer) -> Bool {
        var ancestor: CALayer? = layer
        while let current = ancestor {
            if current === root { return true }
            ancestor = current.superlayer
        }
        return false
    }

    private func record(_ view: LoomView, layers: [ObjectIdentifier: (CALayer, String)], steps: Int = 10, span: Double? = nil,
                        updates: [(time: Double, apply: () -> Void)]) throws -> [Frame] {
        let root = try XCTUnwrap(view.layer)
        let scroll = try XCTUnwrap(view.firstScroll())
        let base = root.convertTime(CACurrentMediaTime(), from: nil)
        root.speed = 0
        root.timeOffset = base
        CATransaction.flush()
        func seek(_ time: Double) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            root.timeOffset = base + time
            CATransaction.commit()
            CATransaction.flush()
        }
        var map = layers
        var pending = updates
        var frames: [Frame] = []
        let total = span ?? duration
        for step in 0...steps {
            let time = Double(step) / Double(steps) * total
            while let next = pending.first, next.time <= time + 1e-9 {
                pending.removeFirst()
                seek(next.time)
                next.apply()
                CATransaction.flush()
                register(view, keys: 0..<80, into: &map)
            }
            seek(time)
            var live: [ObjectIdentifier: (CALayer, String)] = [:]
            register(view, keys: 0..<80, into: &live)
            var shown = live
            for (id, entry) in map where live[id] == nil && (entry.0 as? LoomLayer)?.owner == nil {
                shown[id] = entry
            }
            map.merge(live) { _, current in current }
            var copies: [Copy] = []
            for (layer, key) in shown.values where attached(layer, to: root) {
                guard let (frame, opacity) = presentedFrame(layer, root: root), opacity > 0.01,
                      frame.maxY > 0, frame.minY < viewport.height else { continue }
                copies.append(Copy(key: key, frame: frame, opacity: opacity))
            }
            copies.sort { $0.frame.minY < $1.frame.minY }
            frames.append(Frame(time: time, offset: view.visualScrollOffset(of: scroll).y, copies: copies))
        }
        root.speed = 1
        root.timeOffset = 0
        return frames
    }

    private func dump(_ frames: [Frame]) -> String {
        frames.map { frame in
            let rows = frame.copies.map { copy in
                String(format: "%@@%.1f/%.2f", copy.key, copy.frame.minY, copy.opacity)
            }.joined(separator: " ")
            return String(format: "t=%.3f offset=%.1f ", frame.time, frame.offset) + rows
        }.joined(separator: "\n")
    }

    private func sendOps(key: String, from: Int, to: Int) -> [LoomListOp] {
        [
            .move(key: .string(key), to: to, from: from),
            .patch(key: .string(key), fields: [
                "text": .spans(LoomParsedSpans(plain: "test")),
                "date": .string("09:01"),
                "state": .string("icon.chatListClock"),
            ], at: to),
        ]
    }

    private func update(_ view: LoomView, keepingTop: Bool) throws {
        if keepingTop {
            view.updateNow(preservingScrollOffsetOf: try XCTUnwrap(view.firstScroll()))
        } else {
            view.updateNow()
        }
    }

    private func assertSlide(_ frames: [Frame], moved: String, from: CGFloat, to: CGFloat, between: [String], still: [String],
                             offset: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let trace = dump(frames)
        var keys = Set<String>()
        for frame in frames { keys.formUnion(frame.copies.map(\.key)) }
        for frame in frames {
            for key in keys {
                XCTAssertLessThanOrEqual(frame.copies(of: key).count, 1, "two copies of \(key) at \(frame.time)\n\(trace)", file: file, line: line)
            }
            XCTAssertEqual(frame.offset, offset, accuracy: 0.01, "scroll moved at \(frame.time)\n\(trace)", file: file, line: line)
            for key in [moved] + between + still {
                XCTAssertEqual(frame.copies(of: key).first?.opacity ?? 0, 1, accuracy: 0.001, "\(key) faded at \(frame.time)\n\(trace)", file: file, line: line)
            }
        }
        let path = frames.compactMap { $0.copies(of: moved).first?.frame.minY }
        XCTAssertEqual(path.count, frames.count, trace, file: file, line: line)
        XCTAssertEqual(path.first ?? .nan, from, accuracy: 0.01, trace, file: file, line: line)
        XCTAssertEqual(path.last ?? .nan, to, accuracy: 0.01, trace, file: file, line: line)
        let direction: CGFloat = to < from ? -1 : 1
        for (previous, next) in zip(path, path.dropFirst()) {
            XCTAssertGreaterThanOrEqual((next - previous) * direction, -0.01, "\(moved) went back\n\(trace)", file: file, line: line)
        }
        for key in between {
            let ys = frames.compactMap { $0.copies(of: key).first?.frame.minY }
            XCTAssertEqual(ys.count, frames.count, trace, file: file, line: line)
            for (previous, next) in zip(ys, ys.dropFirst()) {
                XCTAssertGreaterThanOrEqual((previous - next) * direction, -0.01, "\(key) went back\n\(trace)", file: file, line: line)
            }
            XCTAssertEqual(abs((ys.last ?? 0) - (ys.first ?? 0)), rowHeight, accuracy: 0.01, trace, file: file, line: line)
        }
        for key in still {
            let ys = Set(frames.compactMap { $0.copies(of: key).first.map { Int(($0.frame.minY * 100).rounded()) } })
            XCTAssertEqual(ys.count, 1, "\(key) moved\n\(trace)", file: file, line: line)
        }
    }

    func testSentMessageSlidesTheChatToItsNewSlotWithoutASecondCopy() throws {
        for setup in [Setup(), Setup(archive: true), Setup(archive: true, offset: 1), Setup(storySpace: 0), Setup(selected: "chat-4")] {
            let (view, window) = try makeView(setup)
            defer { window.close() }
            let lead: CGFloat = setup.archive ? 1 - setup.offset : 0
            var map: [ObjectIdentifier: (CALayer, String)] = [:]
            register(view, keys: 0..<60, into: &map)
            let layer = try rowLayer(view, "chat-4")
            let frames = try record(view, layers: map, updates: [(0, {
                XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", self.sendOps(key: "chat-4", from: 2, to: 0)))
                try? self.update(view, keepingTop: setup.offset > 0)
            })])
            XCTAssertTrue(try rowLayer(view, "chat-4") === layer, "\(setup)")
            assertSlide(frames, moved: "chat-4", from: lead + 4 * rowHeight, to: lead + 2 * rowHeight,
                        between: ["chat-2", "chat-3"], still: ["chat-0", "chat-1", "chat-5", "chat-6"], offset: setup.offset)
        }
    }

    func testTheSlidingChatIsLiftedOverTheRowsItCrosses() throws {
        let (view, window) = try makeView(Setup())
        defer { window.close() }
        XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", sendOps(key: "chat-4", from: 2, to: 0)))
        view.updateNow()
        let moved = try rowLayer(view, "chat-4")
        let backdrop = try XCTUnwrap(moved.animation(forKey: LoomView.listMoveBackdropKey) as? CABasicAnimation)
        let raise = try XCTUnwrap(moved.animation(forKey: LoomView.listMoveRaiseKey) as? CABasicAnimation)
        let card = try XCTUnwrap(LoomTheme.light.colors["card"])
        XCTAssertEqual(backdrop.fromValue as! CGColor, card)
        XCTAssertEqual(backdrop.toValue as! CGColor, card)
        XCTAssertEqual(backdrop.duration, duration, accuracy: 0.0001)
        XCTAssertEqual(raise.toValue as? CGFloat, 1)
        XCTAssertEqual(raise.duration, duration, accuracy: 0.0001)
        XCTAssertNil(moved.backgroundColor)
        XCTAssertEqual(moved.zPosition, 0)
        for key in ["chat-2", "chat-3", "chat-5"] {
            let layer = try rowLayer(view, key)
            XCTAssertNil(layer.animation(forKey: LoomView.listMoveBackdropKey), key)
            XCTAssertNil(layer.animation(forKey: LoomView.listMoveRaiseKey), key)
        }
    }

    func testABurstOfMessagesKeepsOneCopyPerChatAndTheTopInPlace() throws {
        let (view, window) = try makeView(Setup())
        defer { window.close() }
        var map: [ObjectIdentifier: (CALayer, String)] = [:]
        register(view, keys: 0..<60, into: &map)
        func send(_ key: String, from: Int) -> () -> Void {
            {
                XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", self.sendOps(key: key, from: from, to: 0)))
                view.updateNow()
            }
        }
        let frames = try record(view, layers: map, steps: 32, span: 0.32, updates: [
            (0, send("chat-4", from: 2)),
            (0.06, send("chat-6", from: 4)),
            (0.12, send("chat-4", from: 1)),
        ])
        let trace = dump(frames)
        for frame in frames {
            for key in Set(frame.copies.map(\.key)) {
                XCTAssertEqual(frame.copies(of: key).count, 1, "two copies of \(key) at \(frame.time)\n\(trace)")
            }
            XCTAssertEqual(frame.offset, 0, accuracy: 0.01, trace)
            XCTAssertEqual(frame.copies(of: "chat-0").first?.frame.minY ?? .nan, 0, accuracy: 0.01, trace)
            XCTAssertEqual(frame.copies(of: "chat-1").first?.frame.minY ?? .nan, rowHeight, accuracy: 0.01, trace)
        }
        let last = try XCTUnwrap(frames.last)
        for (slot, key) in ["chat-4", "chat-6", "chat-2", "chat-3", "chat-5"].enumerated() {
            XCTAssertEqual(last.copies(of: key).first?.frame.minY ?? .nan, CGFloat(slot + 2) * rowHeight, accuracy: 0.01, "\(key)\n\(trace)")
        }
    }

    private typealias TransactionCounter = @convention(c) () -> UInt32
    private static let transactions: TransactionCounter? = dlopen(nil, RTLD_NOW)
        .flatMap { dlsym($0, "CAGetTransactionCounter") }
        .map { unsafeBitCast($0, to: TransactionCounter.self) }

    private func moveCommits(_ setup: Setup, backdrop: Bool, key: String = "chat-4", slots: (Int, Int) = (2, 0)) throws -> (updates: [Int], slides: [Int], frames: Double) {
        let counter = try XCTUnwrap(Self.transactions)
        let (view, window) = try makeView(setup)
        defer { window.close() }
        if !backdrop { view.listMoveBackdrop = nil }
        window.orderFrontRegardless()
        var updates: [Int] = []
        var slides: [Int] = []
        for round in 0..<8 {
            let from = round % 2 == 0 ? slots.0 : slots.1
            let to = round % 2 == 0 ? slots.1 : slots.0
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            let start = counter()
            XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", sendOps(key: key, from: from, to: to)))
            view.updateNow()
            RunLoop.current.run(until: Date().addingTimeInterval(0.001))
            let updated = counter()
            RunLoop.current.run(until: Date().addingTimeInterval(duration + 0.05))
            if round >= 2 {
                updates.append(Int(updated &- start))
                slides.append(Int(counter() &- updated))
            }
        }
        return (updates, slides, (duration + 0.05) * Double(window.screen?.maximumFramesPerSecond ?? 60))
    }

    func testASlideCommitsOnceAndThenRunsOnTheRenderServer() throws {
        for (name, setup, backdrop) in [("crossfade", Setup(crossfades: true, selected: "chat-4"), false),
                                        ("slide", Setup(selected: "chat-4"), false),
                                        ("slide+lift", Setup(selected: "chat-4"), true)] {
            let measured = try moveCommits(setup, backdrop: backdrop)
            print("chatlist move commits \(name): update \(measured.updates), during the slide \(measured.slides) over \(measured.frames) frames")
            if backdrop {
                XCTAssertTrue(measured.updates.allSatisfy { $0 <= 1 }, "\(measured.updates)")
                XCTAssertTrue(measured.slides.allSatisfy { $0 == 0 }, "\(measured.slides)")
            }
        }
        let arrivals = try moveCommits(Setup(), backdrop: true, key: "chat-40", slots: (38, 0))
        print("chatlist move commits off screen and back: update \(arrivals.updates), during the fade \(arrivals.slides) over \(arrivals.frames) frames")
        XCTAssertTrue(arrivals.updates.allSatisfy { $0 <= 1 }, "\(arrivals.updates)")
        XCTAssertTrue(arrivals.slides.allSatisfy { Double($0) <= arrivals.frames }, "\(arrivals.slides)")
    }

    private func settledRows(_ view: LoomView) -> [String: CGFloat] {
        var rows: [String: CGFloat] = [:]
        for index in 0..<80 {
            guard let element = view.element(id: "chat-\(index)"), !topLayers(in: element).isEmpty else { continue }
            let frame = view.rect(of: element)
            if frame.maxY > 0.5 && frame.minY < viewport.height { rows["chat-\(index)"] = frame.minY }
        }
        return rows
    }

    private func animations(_ layer: CALayer) -> [CAPropertyAnimation] {
        (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CAPropertyAnimation }
    }

    private func restRecords(_ view: LoomView) throws -> [Value] {
        guard case let .record(rows) = view.runtime.value(of: "rows"), let rest = rows["rest"]?.asList else {
            throw XCTSkip("no rows")
        }
        return rest
    }

    func testVisibleChatsKeepTheirPixelsAcrossUpdatesAtAnyOffset() throws {
        let setups = [Setup(), Setup(archive: true, offset: 1), Setup(offset: 13), Setup(offset: 30), Setup(offset: 70 * 10 + 13),
                      Setup(archive: true, offset: 70 * 30 + 29)]
        for setup in setups {
            let (view, window) = try makeView(setup)
            defer { window.close() }
            view.structuralAnimation = 0
            let scroll = try XCTUnwrap(view.firstScroll())
            let lead: CGFloat = setup.archive ? 1 : 0
            func check(_ what: String, insertedAt slot: Int?, update: () throws -> Void) throws {
                let before = settledRows(view)
                let offset = scroll.scrollOffset.y
                XCTAssertFalse(before.isEmpty, "\(setup) \(what)")
                try update()
                view.updateNow()
                let after = settledRows(view)
                let insertionY = slot.map { lead + CGFloat($0) * rowHeight - offset }
                for (key, y) in before {
                    guard let moved = after[key] else { continue }
                    let shifted = insertionY.map { y >= $0 - 0.5 && $0 > -rowHeight + 0.5 } ?? false
                    XCTAssertEqual(moved, shifted ? y + rowHeight : y, accuracy: 0.001, "\(setup) \(what): \(key)")
                }
                let insertedAbove = insertionY.map { $0 <= -rowHeight + 0.5 } ?? false
                XCTAssertEqual(scroll.scrollOffset.y, insertedAbove ? offset + rowHeight : offset, accuracy: 0.001, "\(setup) \(what)")
            }
            try check("read state", insertedAt: nil) {
                XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [
                    .patch(key: .string("chat-6"), fields: ["badge": .string("3")]),
                    .patch(key: .string("chat-50"), fields: ["badge": .string("1")]),
                ]))
            }
            try check("folder refresh", insertedAt: nil) {
                guard case var .record(rows) = view.runtime.value(of: "rows") else { return XCTFail() }
                let rest = try restRecords(view).map { value -> Value in
                    guard case var .record(record) = value else { return value }
                    record["date"] = .string("10:00")
                    return .record(record)
                }
                rows["rest"] = .list(rest)
                view.runtime.setKeyedListSnapshot("rows", .record(rows))
            }
            try check("a chat from below moves to the top", insertedAt: setup.pinned) {
                let rest = try restRecords(view)
                let from = rest.count - 3
                guard case let .record(record) = rest[from], let key = record["id"] else { return XCTFail() }
                XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [.move(key: key, to: 0, from: from)]))
            }
            try check("reconnect with a moved chat", insertedAt: setup.pinned) {
                guard case var .record(rows) = view.runtime.value(of: "rows") else { return XCTFail() }
                var rest = try restRecords(view)
                rest.insert(rest.remove(at: rest.count - 2), at: 0)
                rows["rest"] = .list(rest)
                view.runtime.setKeyedListSnapshot("rows", .record(rows))
            }
        }
    }

    func testAChatFromOffScreenAppearsInItsSlotWithoutSliding() throws {
        for (setup, key, from, to, slot) in [(Setup(), "chat-40", 38, 0, CGFloat(2)), (Setup(offset: 70 * 20), "chat-3", 1, 20, CGFloat(3))] {
            let (view, window) = try makeView(setup)
            defer { window.close() }
            XCTAssertNil(view.element(id: key).map(topLayers)?.first.flatMap { layer in
                view.rect(of: view.element(id: key)!).intersects(viewport) ? layer : nil
            })
            var map: [ObjectIdentifier: (CALayer, String)] = [:]
            register(view, keys: 0..<60, into: &map)
            let frames = try record(view, layers: map, updates: [(0, {
                XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", self.sendOps(key: key, from: from, to: to)))
                view.updateNow()
                if let layer = try? self.rowLayer(view, key) {
                    XCTAssertFalse(self.animations(layer).contains { $0.keyPath == "position" }, "\(key) slides")
                }
            })])
            let trace = "\(setup)\n" + dump(frames)
            var opacity: Float = 0
            for frame in frames {
                for copy in Set(frame.copies.map(\.key)) {
                    XCTAssertEqual(frame.copies(of: copy).count, 1, "two copies of \(copy) at \(frame.time)\n\(trace)")
                }
                guard let arrived = frame.copies(of: key).first else { continue }
                XCTAssertEqual(arrived.frame.minY, slot * rowHeight, accuracy: 0.01, "\(key) moved at \(frame.time)\n\(trace)")
                XCTAssertGreaterThanOrEqual(arrived.opacity, opacity - 0.001, trace)
                opacity = arrived.opacity
            }
            XCTAssertEqual(frames.last?.copies(of: key).first?.opacity ?? 0, 1, accuracy: 0.001, trace)
        }
    }

    func testAVisibleChatLeavingForAnOffScreenSlotFadesWhereItWas() throws {
        let (view, window) = try makeView(Setup(offset: 70 * 20))
        defer { window.close() }
        var map: [ObjectIdentifier: (CALayer, String)] = [:]
        register(view, keys: 0..<60, into: &map)
        let offset = try XCTUnwrap(view.firstScroll()).scrollOffset.y
        let frames = try record(view, layers: map, updates: [(0, {
            XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", self.sendOps(key: "chat-23", from: 21, to: 0)))
            view.updateNow()
        })])
        let trace = dump(frames)
        var opacity: Float = 1
        for frame in frames {
            for copy in Set(frame.copies.map(\.key)) {
                XCTAssertEqual(frame.copies(of: copy).count, 1, "two copies of \(copy) at \(frame.time)\n\(trace)")
            }
            XCTAssertEqual(frame.offset, offset + rowHeight, accuracy: 0.01, trace)
            for (slot, key) in ["chat-20", "chat-21", "chat-22"].enumerated() {
                XCTAssertEqual(frame.copies(of: key).first?.frame.minY ?? .nan, CGFloat(slot) * rowHeight, accuracy: 0.01, "\(key) at \(frame.time)\n\(trace)")
            }
            if let leaving = frame.copies(of: "chat-23").first {
                XCTAssertEqual(leaving.frame.minY, 3 * rowHeight, accuracy: 0.01, "chat-23 moved at \(frame.time)\n\(trace)")
                XCTAssertLessThanOrEqual(leaving.opacity, opacity + 0.001, trace)
                opacity = leaving.opacity
            }
        }
        XCTAssertNil(frames.last?.copies(of: "chat-23").first, trace)
        XCTAssertEqual(frames.last?.copies(of: "chat-24").first?.frame.minY ?? .nan, 3 * rowHeight, accuracy: 0.01, trace)
        let path = frames.compactMap { $0.copies(of: "chat-24").first?.frame.minY }
        XCTAssertEqual(path.first ?? .nan, 4 * rowHeight, accuracy: 0.01, trace)
        for (previous, next) in zip(path, path.dropFirst()) {
            XCTAssertLessThanOrEqual(next, previous + 0.01, trace)
        }
    }

    func testInsertAndDeleteStillFadeWithoutDuplicates() throws {
        let (view, window) = try makeView(Setup())
        defer { window.close() }
        var map: [ObjectIdentifier: (CALayer, String)] = [:]
        register(view, keys: 0..<60, into: &map)
        let frames = try record(view, layers: map, updates: [(0, {
            XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [
                .remove(key: .string("chat-5"), at: 3),
                .insert(at: 0, record: self.chat(70)),
            ]))
            view.updateNow()
        })])
        let trace = dump(frames)
        for frame in frames {
            for key in Set(frame.copies.map(\.key)) {
                XCTAssertEqual(frame.copies(of: key).count, 1, "two copies of \(key) at \(frame.time)\n\(trace)")
            }
            XCTAssertEqual(frame.offset, 0, accuracy: 0.01, trace)
        }
        XCTAssertEqual(frames.last?.copies(of: "chat-70").first?.frame.minY ?? .nan, 2 * rowHeight, accuracy: 0.01, trace)
        XCTAssertNil(frames.last?.copies(of: "chat-5").first, trace)
        XCTAssertEqual(frames.last?.copies(of: "chat-6").first?.frame.minY ?? .nan, 6 * rowHeight, accuracy: 0.01, trace)
    }
}
