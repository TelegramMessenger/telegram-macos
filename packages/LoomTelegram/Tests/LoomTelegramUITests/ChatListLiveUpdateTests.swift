import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI

final class ChatListLiveUpdateTests: XCTestCase {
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

    private final class TypingControl: LoomNativeControl {
        let view = NSView()

        init() {
            view.wantsLayer = true
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private final class TypingLayer: LoomHostedLayer {
        let layer = CALayer()

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
    }

    private let rowHeight: CGFloat = 70
    private let viewport = CGRect(x: 0, y: 0, width: 380, height: 490)

    private func chat(_ index: Int, pinned: Bool = false, compact: Bool = false) -> Value {
        .record([
            "id": .string("chat-\(index)"), "kind": .string("chat"),
            "avatar": .string("peer:\(index)"), "label": .string("Chat \(index)"),
            "title": .string("Chat \(index)"), "titleColor": .string("text"),
            "date": .string("09:00"), "text": .spans(LoomParsedSpans(plain: "Hello")),
            "badge": .string(""), "typing": .string(""), "status": .string(""),
            "online": .bool(false), "reaction": .bool(false), "canMove": .bool(pinned),
            "compact": .bool(compact),
            "topic": .string(""), "topicIcon": .string(""), "ring": .string(""),
            "mark": .string(""), "state": .string(""), "timer": .string(""),
            "inset": .double(70), "height": .double(70), "pinned": .bool(pinned),
            "next": .string(index == 199 ? "" : "chat-\(index + 1)"),
        ])
    }

    private func makeView(pinned: Int = 0, archive: Bool = false, compact: Bool = false, typing: TypingControl? = nil,
                          typingLayer: TypingLayer? = nil, crossfades: Bool = false, storySpace: Int? = nil) throws -> (LoomView, NSWindow) {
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
        let viewport = compact ? CGRect(origin: .zero, size: CGSize(width: 80, height: self.viewport.height)) : self.viewport
        let view = LoomView(document: document, context: context, frame: viewport, images: Avatars(), media: { element, _ in
            element.style.image.hasPrefix("chatlist-activity:") ? typing : nil
        }, layers: { element in
            element.style.image.hasPrefix("chatlist-activity:") ? typingLayer : nil
        }, trust: .app, rendersInitially: false)
        view.structuralAnimation = 0.2
        view.lazyMargin = 0.25
        view.lazyViewportPadding = 0.25
        view.renderMargins = (create: 140, keep: 140)
        view.lazyKeep = 10
        view.coalescesListScrollUpdates = true
        view.animatesEnteringListMoves = !crossfades
        view.crossfadesListMoves = crossfades
        if crossfades { view.hostedViewsFollowScroll = true }
        view.runtime.rowHeightHint = { _, item in
            guard case let .record(fields) = item, let height = fields["height"]?.asDouble else { return nil }
            return CGFloat(height)
        }
        var head: [Value] = []
        if let storySpace {
            view.runtime.set("spaceHeight", .int(storySpace))
            head.append(.record(["id": "space", "kind": "space"]))
        }
        if archive {
            head.append(.record(["id": "archive", "kind": "pending", "height": 1, "next": "chat-0"]))
        }
        view.runtime.set("rows", .record([
            "head": .list(head),
            "pinned": .list((0..<pinned).map { chat($0, pinned: true, compact: compact) }),
            "rest": .list((pinned..<200).map { chat($0, compact: compact) }),
        ]))
        let window = NSWindow(contentRect: viewport.offsetBy(dx: -12000, dy: -12000), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    private func row(_ index: Int, in view: LoomView) throws -> Element {
        try XCTUnwrap(view.element(id: "chat-\(index)"))
    }

    private func layers(in element: Element) -> [CALayer] {
        if let layer = element.renderObject as? CALayer { return [layer] }
        return element.children.flatMap(layers)
    }

    private func projectedRows(_ indices: Range<Int>, in view: LoomView) throws -> [Int: (Element, [CALayer], CGRect)] {
        try Dictionary(uniqueKeysWithValues: indices.map { index in
            let element = try row(index, in: view)
            let layers = layers(in: element)
            XCTAssertFalse(layers.isEmpty, "Chat \(index)")
            return (index, (element, layers, view.rect(of: element)))
        })
    }

    private func identities(_ layers: [CALayer]?) -> [ObjectIdentifier]? {
        layers?.map(ObjectIdentifier.init)
    }

    private func animations(_ layer: CALayer) -> [CAPropertyAnimation] {
        (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CAPropertyAnimation }
    }

    private func allAnimationKeys(_ layer: CALayer) -> [String] {
        let element = (layer as? LoomLayer)?.owner
        let tag = element.map { "\($0.kind) \($0.style.id)" } ?? String(describing: type(of: layer))
        return (layer.animationKeys() ?? []).map { "\(tag) \($0)" } + (layer.sublayers ?? []).flatMap(allAnimationKeys)
    }

    func testInPlaceUpdatesPreserveFramesAndUnaffectedLayers() throws {
        let (view, window) = try makeView(pinned: 2)
        defer { window.close() }
        let scroll = try XCTUnwrap(view.firstScroll())
        let changes: [[String: Value]] = [
            ["text": .spans(LoomParsedSpans(plain: "New message")), "date": .string("09:01")],
            ["state": .string("icon.chatListRead")],
            ["typing": .string("typing")],
            ["online": .bool(true)],
            ["text": .spans(LoomParsedSpans(plain: "Draft: hello"))],
            ["reaction": .bool(true)],
            ["badge": .string("12")],
        ]
        for firstVisible in [0, 100] {
            view.scroll(scroll, by: CGFloat(firstVisible) * rowHeight - scroll.scrollOffset.y)
            let visible = firstVisible..<(firstVisible + 7)
            for index in [0, 4, 100, 104, 199] {
                guard case let .record(original) = chat(index, pinned: index < 2) else { return XCTFail() }
                for fields in changes {
                    let context = "\(firstVisible), chat \(index), \(fields.keys.sorted())"
                    let before = try projectedRows(visible, in: view)
                    let section = index < 2 ? "pinned" : "rest"
                    let key = Value.string("chat-\(index)")
                    XCTAssertTrue(view.runtime.applyListOps("rows", field: section, [.patch(key: key, fields: fields)]), context)
                    view.updateNow()
                    XCTAssertEqual(scroll.scrollOffset.y, CGFloat(firstVisible) * rowHeight, context)
                    let after = try projectedRows(visible, in: view)
                    for key in visible {
                        XCTAssertEqual(after[key]?.2, before[key]?.2, context)
                        if key != index {
                            XCTAssertTrue(after[key]?.0 === before[key]?.0, context)
                            XCTAssertEqual(identities(after[key]?.1), identities(before[key]?.1), "\(context), unaffected chat \(key)")
                        }
                    }
                    let restored = fields.keys.reduce(into: [String: Value]()) { result, field in
                        result[field] = original[field]
                    }
                    XCTAssertTrue(view.runtime.applyListOps("rows", field: section, [.patch(key: key, fields: restored)]), context)
                    view.updateNow()
                }
            }
        }
    }

    func testBumpingTheFirstVisibleChatDoesNotFollowItToTheTop() throws {
        let (view, window) = try makeView(pinned: 2)
        defer { window.close() }
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: 100 * rowHeight + 13)
        let visible = 101..<107
        let before = try projectedRows(visible, in: view)
        let offset = scroll.scrollOffset.y
        XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [.move(key: .string("chat-100"), to: 0, from: 98)]))
        view.updateNow()
        XCTAssertEqual(scroll.scrollOffset.y, offset)
        let after = try projectedRows(visible, in: view)
        for index in visible {
            XCTAssertEqual(after[index]?.2, before[index]?.2)
            XCTAssertEqual(identities(after[index]?.1), identities(before[index]?.1))
        }
    }

    func testStorySpacerMovesRowsWithoutAbsorbingTheScroll() throws {
        let (view, window) = try makeView(crossfades: true, storySpace: 165)
        defer { window.close() }
        view.structuralAnimation = 0
        let scroll = try XCTUnwrap(view.firstScroll())

        for (offset, height) in [(190, 130), (214, 90)] {
            view.scroll(scroll, toOffset: CGFloat(offset), animated: false)
            XCTAssertEqual(scroll.scrollOffset.y, CGFloat(offset), accuracy: 0.01)
            view.runtime.set("spaceHeight", .int(height))
            view.updateNow(preservingScrollOffsetOf: scroll)
            XCTAssertEqual(scroll.scrollOffset.y, CGFloat(offset), accuracy: 0.01)
            XCTAssertEqual(view.rect(of: try row(1, in: view)).minY, CGFloat(height - offset) + rowHeight, accuracy: 0.01)
        }

        let anchoredRow = try row(3, in: view)
        let position = view.rect(of: anchoredRow).minY
        view.runtime.set("spaceHeight", .int(165))
        view.updateNow()
        XCTAssertEqual(scroll.scrollOffset.y, 289, accuracy: 0.01)
        XCTAssertEqual(view.rect(of: anchoredRow).minY, position, accuracy: 0.01)
    }

    func testVisibleBumpUsesPositionAnimationAtTheTop() throws {
        let (view, window) = try makeView(pinned: 2)
        defer { window.close() }
        let scroll = try XCTUnwrap(view.firstScroll())
        let before = try projectedRows(0..<7, in: view)
        XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [.move(key: .string("chat-5"), to: 0, from: 3)]))
        view.updateNow()
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        let after = try projectedRows(0..<7, in: view)
        for index in 0..<7 {
            XCTAssertEqual(identities(after[index]?.1), identities(before[index]?.1))
        }
        XCTAssertEqual(after[5]?.2.minY, 2 * rowHeight)
        let movedLayers = try XCTUnwrap(after[5]?.1)
        let moved = movedLayers.flatMap(animations)
        XCTAssertTrue(moved.contains { $0.keyPath == "position" && $0.duration == 0.2 })
        XCTAssertFalse(moved.contains { $0.keyPath == "opacity" })
        for layer in movedLayers {
            XCTAssertLessThanOrEqual(animations(layer).filter { $0.keyPath == "position" }.count, 1)
        }
        for index in [0, 1, 6] {
            XCTAssertEqual(after[index]?.2, before[index]?.2)
            XCTAssertTrue(try XCTUnwrap(after[index]?.1).flatMap(animations).isEmpty)
        }
        for index in 2...4 {
            XCTAssertEqual(after[index]?.2, before[index]?.2.offsetBy(dx: 0, dy: rowHeight))
        }
    }

    func testIncomingMessageCrossfadesTheMovedChatAndSlidesTheNeighbors() throws {
        for snapshot in [false, true] {
            let (view, window) = try makeView(pinned: 2, archive: true, crossfades: true)
            defer { window.close() }
            let selected = snapshot
            if selected {
                view.runtime.set("selected", .string("chat-5"))
                view.updateNow()
            }
            let before = try projectedRows(0..<7, in: view)
            let old = try XCTUnwrap(before[5]?.1.first)
            let oldPosition = old.position
            let key = Value.string("chat-5")
            let fields: [String: Value] = [
                "text": .spans(LoomParsedSpans(plain: "A new message")),
                "date": .string("09:01"),
                "badge": .string("12"),
            ]
            if snapshot {
                guard case var .record(value) = view.runtime.value(of: "rows"),
                      var rest = value["rest"]?.asList,
                      case var .record(record) = rest.remove(at: 3) else { return XCTFail() }
                for (field, next) in fields { record[field] = next }
                rest.insert(.record(record), at: 0)
                value["rest"] = .list(rest)
                view.runtime.setKeyedListSnapshot("rows", .record(value))
            } else {
                XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [
                    .move(key: key, to: 0, from: 3),
                    .patch(key: key, fields: fields, at: 0),
                ]))
            }
            view.updateNow()

            let after = try projectedRows(0..<7, in: view)
            let new = try XCTUnwrap(after[5]?.1.first)
            XCTAssertTrue(after[5]?.0 === before[5]?.0)
            XCTAssertFalse(old === new)
            XCTAssertNotNil(old.superlayer)
            XCTAssertEqual(old.position, oldPosition)
            XCTAssertEqual(after[5]?.2.minY, before[2]?.2.minY)
            try assertFade(old, key: "retire", from: 1, to: 0)
            try assertFade(new, key: "loom.listMove.enter", from: 0, to: 1)
            XCTAssertFalse(animations(old).contains { $0.keyPath == "position" })
            XCTAssertFalse(animations(new).contains { $0.keyPath == "position" })
            for neighbor in [2, 3, 4] {
                let layer = try XCTUnwrap(after[neighbor]?.1.first)
                XCTAssertTrue(before[neighbor]?.1.first === layer)
                XCTAssertEqual(after[neighbor]?.2.minY, (before[neighbor]?.2.minY ?? 0) + rowHeight)
                XCTAssertEqual(animations(layer).filter { $0.keyPath == "position" }.map(\.duration), [0.2])
            }
            for stationary in [0, 1, 6] {
                let layer = try XCTUnwrap(after[stationary]?.1.first)
                XCTAssertTrue(before[stationary]?.1.first === layer)
                XCTAssertTrue(animations(layer).isEmpty)
            }
        }
    }

    func testOffscreenMovedChatIncludesTheHostedTypingLayerInItsFade() throws {
        let typing = TypingLayer()
        let (view, window) = try makeView(pinned: 2, typingLayer: typing, crossfades: true)
        defer { window.close() }
        let key = Value.string("chat-26")
        XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [
            .move(key: key, to: 0, from: 24),
            .patch(key: key, fields: ["typing": .string("typing")], at: 0),
        ]))
        view.updateNow()

        let rowLayer = try XCTUnwrap(layers(in: row(26, in: view)).first)
        var ancestor = typing.layer.superlayer
        while ancestor != nil, ancestor !== rowLayer { ancestor = ancestor?.superlayer }
        XCTAssertTrue(ancestor === rowLayer)
        try assertFade(rowLayer, key: "loom.listMove.enter", from: 0, to: 1)
    }

    func testOffscreenMovedChatFadesInWithItsNativeTypingControl() throws {
        let typing = TypingControl()
        let (view, window) = try makeView(pinned: 2, typing: typing, crossfades: true)
        defer { window.close() }
        let key = Value.string("chat-26")
        XCTAssertNil(view.element(id: key.text))
        XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [
            .move(key: key, to: 0, from: 24),
            .patch(key: key, fields: ["typing": .string("typing")], at: 0),
        ]))
        view.updateNow()

        let moved = try row(26, in: view)
        let layer = try XCTUnwrap(layers(in: moved).first)
        let native = try XCTUnwrap(typing.view.layer)
        XCTAssertEqual(view.rect(of: moved).minY, 2 * rowHeight)
        try assertFade(layer, key: "loom.listMove.enter", from: 0, to: 1)
        try assertFade(native, key: "loom.listMove.enter", from: 0, to: 1)
        XCTAssertFalse(animations(layer).contains { $0.keyPath == "position" })
        XCTAssertFalse(animations(native).contains { $0.keyPath == "position" })
    }

    func testMovingChatRetiresARemovedTypingControlWithoutKeepingItsView() throws {
        let typing = TypingControl()
        let (view, window) = try makeView(pinned: 2, typing: typing, crossfades: true)
        defer { window.close() }
        window.orderFrontRegardless()
        let key = Value.string("chat-5")
        XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [
            .patch(key: key, fields: ["typing": .string("typing")], at: 3),
        ]))
        view.updateNow()
        CATransaction.flush()
        XCTAssertNotNil(typing.view.superview)
        XCTAssertNotNil(typing.view.layer?.superlayer)
        let old = try XCTUnwrap(layers(in: row(5, in: view)).first)
        let oldChildren = Set((old.sublayers ?? []).map(ObjectIdentifier.init))

        XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [
            .move(key: key, to: 0, from: 3),
            .patch(key: key, fields: ["typing": .string(""), "text": .spans(LoomParsedSpans(plain: "Sent"))], at: 0),
        ]))
        view.updateNow()

        XCTAssertNil(typing.view.superview)
        try assertFade(old, key: "retire", from: 1, to: 0)
        XCTAssertTrue(old.sublayers?.contains { !oldChildren.contains(ObjectIdentifier($0)) && $0.contents != nil } == true)
        try assertFade(try XCTUnwrap(layers(in: row(5, in: view)).first), key: "loom.listMove.enter", from: 0, to: 1)
    }

    func testMovedChatRendersWhenItsOffscreenDestinationScrollsIntoView() throws {
        let (view, window) = try makeView(pinned: 2, crossfades: true)
        defer { window.close() }
        view.renderMargins = (create: 0, keep: 140)
        let scroll = try XCTUnwrap(view.firstScroll())
        let first = try row(2, in: view)
        let old = try XCTUnwrap(layers(in: first).first)
        XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [
            .move(key: .string("chat-2"), to: 6, from: 0),
        ]))
        view.updateNow()
        try assertFade(old, key: "retire", from: 1, to: 0)
        XCTAssertTrue(try row(2, in: view) === first)
        XCTAssertTrue(layers(in: first).isEmpty)
        view.scroll(scroll, by: 3 * rowHeight)

        let projection = try XCTUnwrap(layers(in: first).first)
        XCTAssertNotNil(projection.superlayer)
        XCTAssertFalse(old === projection)
        XCTAssertNil(projection.animation(forKey: "loom.listMove.enter"))
    }

    func testCoalescedMoveBackToTheOriginalSlotKeepsTheProjection() throws {
        let (view, window) = try makeView(pinned: 2, crossfades: true)
        defer { window.close() }
        let key = Value.string("chat-5")
        let before = try row(5, in: view)
        let layer = try XCTUnwrap(layers(in: before).first)
        let frame = view.rect(of: before)
        XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [
            .move(key: key, to: 0, from: 3),
            .move(key: key, to: 3, from: 0),
        ]))
        view.updateNow()

        let after = try row(5, in: view)
        XCTAssertTrue(before === after)
        XCTAssertTrue(layers(in: after).first === layer)
        XCTAssertEqual(view.rect(of: after), frame)
        XCTAssertTrue(animations(layer).isEmpty)
    }

    func testAChatLeavingTheViewportFadesAtItsOldSlotWithoutFollowingIt() throws {
        let (view, window) = try makeView(pinned: 2, crossfades: true)
        defer { window.close() }
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: 100 * rowHeight + 13)
        let before = try projectedRows(100..<107, in: view)
        let offset = scroll.scrollOffset.y
        let old = try XCTUnwrap(before[100]?.1.first)
        let oldPosition = old.position
        XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [
            .move(key: .string("chat-100"), to: 0, from: 98),
        ]))
        view.updateNow()

        try assertFade(old, key: "retire", from: 1, to: 0)
        XCTAssertEqual(old.position, oldPosition)
        XCTAssertEqual(scroll.scrollOffset.y, offset)
        let after = try projectedRows(101..<107, in: view)
        for index in 101..<107 {
            XCTAssertTrue(after[index]?.1.first === before[index]?.1.first)
            XCTAssertEqual(after[index]?.2, before[index]?.2)
        }
    }

    private func assertFade(_ layer: CALayer, key: String, from: Float, to: Float, file: StaticString = #filePath, line: UInt = #line) throws {
        let fade = try XCTUnwrap(layer.animation(forKey: key) as? CABasicAnimation, file: file, line: line)
        XCTAssertEqual(fade.keyPath, "opacity", file: file, line: line)
        XCTAssertEqual(fade.duration, 0.2, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual((fade.fromValue as? NSNumber)?.floatValue, from, file: file, line: line)
        XCTAssertEqual((fade.toValue as? NSNumber)?.floatValue, to, file: file, line: line)
        let expected = CAMediaTimingFunction(name: .easeOut)
        let actual = try XCTUnwrap(fade.timingFunction, file: file, line: line)
        for index in 0..<4 {
            var actualPoint: [Float] = [0, 0]
            var expectedPoint: [Float] = [0, 0]
            actual.getControlPoint(at: index, values: &actualPoint)
            expected.getControlPoint(at: index, values: &expectedPoint)
            XCTAssertEqual(actualPoint, expectedPoint, file: file, line: line)
        }
    }

    func testOffscreenBumpsSlideIntoTheTop() throws {
        for (index, pinned) in [(100, 0), (199, 2)] {
            let typing = TypingControl()
            let (view, window) = try makeView(pinned: pinned, typing: typing)
            defer { window.close() }
            let scroll = try XCTUnwrap(view.firstScroll())
            let key = Value.string("chat-\(index)")
            XCTAssertNil(view.element(id: key.text))
            XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [
                .move(key: key, to: 0, from: index - pinned),
                .patch(key: key, fields: ["typing": .string("typing")], at: 0),
            ]))
            view.updateNow()
            XCTAssertEqual(scroll.scrollOffset.y, 0)
            let moved = try row(index, in: view)
            XCTAssertEqual(view.rect(of: moved).minY, CGFloat(pinned) * rowHeight)
            let motion = layers(in: moved).flatMap(animations)
            XCTAssertTrue(motion.contains { $0.keyPath == "position" && $0.duration == 0.2 })
            XCTAssertFalse(motion.contains { $0.keyPath == "opacity" })
            XCTAssertNotNil(typing.view.superview)
            let typingMotion = animations(try XCTUnwrap(typing.view.layer))
            XCTAssertTrue(typingMotion.contains { $0.keyPath == "position" && $0.duration == 0.2 })
            XCTAssertFalse(typingMotion.contains { $0.keyPath == "opacity" })
        }
    }

    func testBumpsOutsideTheMiddleViewportPreserveAllVisibleRows() throws {
        let (view, window) = try makeView(pinned: 2)
        defer { window.close() }
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: 100 * rowHeight + 13)
        let visible = 100..<107
        let before = try projectedRows(visible, in: view)
        let offset = scroll.scrollOffset.y
        for index in [5, 199] {
            XCTAssertTrue(view.runtime.applyListOps("rows", field: "rest", [.move(key: .string("chat-\(index)"), to: 0, from: index - 2)]))
            view.updateNow()
            XCTAssertEqual(scroll.scrollOffset.y, offset + (index == 199 ? rowHeight : 0))
            let after = try projectedRows(visible, in: view)
            for key in visible {
                XCTAssertEqual(after[key]?.2, before[key]?.2)
                XCTAssertEqual(identities(after[key]?.1), identities(before[key]?.1))
                XCTAssertTrue(try XCTUnwrap(after[key]?.1).flatMap(animations).isEmpty)
            }
        }
    }

    func testSnapshotWithArchiveRetainsTheViewportWhenTheAnchorChatMoves() throws {
        let (view, window) = try makeView(pinned: 2, archive: true)
        defer { window.close() }
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: 100 * rowHeight + 14)
        let offset = scroll.scrollOffset.y
        let before = try projectedRows(101..<107, in: view)
        guard case var .record(snapshot) = view.runtime.value(of: "rows"),
              var rest = snapshot["rest"]?.asList else { return XCTFail() }
        rest.insert(rest.remove(at: 98), at: 0)
        snapshot["rest"] = .list(rest)
        view.runtime.setKeyedListSnapshot("rows", .record(snapshot))
        view.updateNow()
        XCTAssertEqual(scroll.scrollOffset.y, offset)
        let after = try projectedRows(101..<107, in: view)
        for index in 101..<107 {
            XCTAssertEqual(after[index]?.2, before[index]?.2)
            XCTAssertEqual(identities(after[index]?.1), identities(before[index]?.1))
        }
    }

    func testSelectionAndDeselectionHaveNoLayerAnimations() throws {
        func clearAnimations(_ layer: CALayer) {
            layer.removeAllAnimations()
            layer.sublayers?.forEach(clearAnimations)
        }
        for compact in [false, true] {
            let (view, window) = try makeView(pinned: 2, compact: compact)
            defer { window.close() }
            let root = try XCTUnwrap(view.layer)
            clearAnimations(root)
            for slot in ["selected", "highlighted"] {
                for id in ["chat-0", "chat-3", ""] {
                    view.runtime.set(slot, .string(id))
                    view.updateNow()
                    XCTAssertEqual(allAnimationKeys(root), [], "\(slot) \(id), compact=\(compact)")
                }
            }
        }
    }
}
