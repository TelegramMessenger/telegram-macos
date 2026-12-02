import AppKit
import XCTest
@testable import LoomUI
import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChatHistoryDrawnReactionsFlowTests: XCTestCase {
    private func document() throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn.loom").standardizedFileURL.resolvingSymlinksInPath()
        let source = try String(contentsOf: file, encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app,
                                                modules: LoomModules.fileResolver(root: file.deletingLastPathComponent()), sourceID: file.path)
        XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: file.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        return document
    }

    private func span(_ part: String) -> Value {
        .list([.record(["host": .string("scope/3.1.\(part)"), "gen": .int(19), "text": .string(part)])])
    }

    private func chip(_ id: String, x: Int, count: String = "2", selected: Bool = false, stars: Bool = false, avatars: [Value] = [], image: String? = nil, emoji: String? = nil) -> Value {
        var fields: [String: Value] = [
            "id": .string(id), "x": .int(x), "y": .int(50), "w": .int(56), "h": .int(30),
            "ix": .int(8), "iy": .int(6), "iw": .int(18), "bg": .string("#3390ec33"), "fg": .string("#3390ecff"), "tx": .int(30),
            "tip": .string(count), "label": .string("Reaction \(id)"), "image": .string(image ?? "icon.\(id)")
        ]
        if let emoji {
            fields["image"] = nil
            fields["emoji"] = .string(emoji)
        }
        if avatars.isEmpty {
            fields["text"] = .string(count)
            fields["count"] = .bool(true)
            fields["ty"] = .int(7)
            fields["tw"] = .int(26)
        } else {
            fields["avatars"] = .list(avatars)
            fields["avatarSize"] = .int(20)
            fields["avatarY"] = .int(5)
        }
        if selected {
            fields["selected"] = .bool(true)
            fields["selection"] = .string("#3390ecff")
        }
        if stars { fields["stars"] = .bool(true) }
        return .record(LoomRecord(fields))
    }

    private func replyPayload() -> Value {
        .record([
            "x": .int(42), "y": .int(9), "w": .int(180), "h": .int(32),
            "outer": .string("clear"), "background": .string("#3390ec1a"), "main": .string("#3390ecff"),
            "radius": .int(4), "bar": .record(["x": .int(0), "y": .int(0), "w": .int(3), "h": .int(32)]),
            "pattern": .list([]), "images": .list([]), "loading": .list([]),
            "text": .list([.record(["id": .string("title"), "x": .int(8), "y": .int(4), "lines": .int(1), "spans": span("r")])]),
            "label": .string("Reply"), "infoLabel": .string("")
        ])
    }

    private func payload(_ chips: [Value]?, reply: Bool = false, height: Int = 41) -> Value {
        var fields: [String: Value] = [
            "fill": .string("fill"), "fm": .string("stretch"), "mask": .string("mask"),
            "direct": .bool(false), "slice": .string("slice 16 21 15 16"), "assetScale": .double(2),
            "x": .int(31), "y": .int(3), "w": .int(300), "h": .int(height),
            "text": span("t"), "tx": .int(42), "ty": .int(9),
            "time": span("d"), "dx": .int(84), "dy": .int(28)
        ]
        if let chips { fields["reactions"] = .list(chips) }
        if reply { fields["reply"] = replyPayload() }
        return .record(LoomRecord(fields))
    }

    private let check: Value = .record([
        "x": .int(360), "y": .int(14), "w": .int(22), "h": .int(22),
        "u": .string("toggle"), "uw": .int(22), "uh": .int(22), "ux": .int(0), "uy": .int(0),
        "si": .string("toggled"), "sw": .int(22), "sh": .int(22), "sx": .int(0), "sy": .int(0), "s": .bool(false)
    ])

    private func view(_ chips: [Value], images: LoomImageSource? = nil, hostedLayers: LoomHostedLayerFactory? = nil) throws -> LoomView {
        let presentation = payload(chips)
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { _ in presentation }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: try document(), context: context, frame: CGRect(x: 0, y: 0, width: 400, height: 90),
                            images: images, trust: .app, rendersInitially: false)
        view.hostedLayers = hostedLayers
        view.runtime.set("rows", .list([.record(["h": .int(90), "k": .int(3), "r": .int(1)])]))
        view.updateNow()
        return view
    }

    private func elementOrNil(_ view: LoomView, id: String) throws -> Element? {
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let row = try XCTUnwrap(list.lazyRows?.first ?? nil)
        var found: Element?
        row.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    private func element(_ view: LoomView, id: String) throws -> Element {
        return try XCTUnwrap(try elementOrNil(view, id: id), "no element \(id)")
    }

    private func solidImage() throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 36, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 36, height: 36))
        return try XCTUnwrap(bitmap.makeImage())
    }

    private func rowRecord(height: Double, revision: Int, morph: Bool = false) -> Value {
        let shape = LoomShape.of(sorted: ["h", "ins", "k", "r", "upd"])
        let upd: Value = morph ? .record(LoomRecord(["duration": .double(0.2), "curve": .string("easeOut")])) : .null
        return .record(LoomRecord(shape: shape, values: [.double(height), .int(0), .int(3), .int(revision), upd]))
    }

    private func assertPillVisible(_ view: LoomView, id: String, localFrame: CGRect, count: String, iconImageLoaded: Bool) throws {
        let row = try element(view, id: "m3")
        let rowRect = view.rect(of: row)
        let expected = localFrame.offsetBy(dx: rowRect.minX, dy: rowRect.minY)
        let pill = try element(view, id: "reaction-\(id)")
        XCTAssertTrue(pill.rendered)
        XCTAssertEqual(view.rect(of: pill), expected)
        let pillLayer = try XCTUnwrap(pill.renderObject as? CALayer)
        XCTAssertNotNil(pillLayer.superlayer)
        XCTAssertFalse(pillLayer.isHidden)
        XCTAssertEqual(pillLayer.opacity, 1)
        let icon = try element(view, id: "reaction-icon-\(id)")
        XCTAssertTrue(icon.rendered)
        let iconLayer = try XCTUnwrap(icon.renderObject as? CALayer)
        XCTAssertNotNil(iconLayer.superlayer)
        XCTAssertFalse(iconLayer.isHidden)
        XCTAssertEqual(iconLayer.opacity, 1)
        if iconImageLoaded {
            XCTAssertNotNil(iconLayer.contents)
        }
        let texts = subtree(pill).filter { $0.kind == .text }
        XCTAssertEqual(texts.map(\.style.text), [count])
    }

    private func subtree(_ element: Element) -> [Element] {
        var all: [Element] = [element]
        element.forEachDescendant { all.append($0) }
        return all
    }

    private func press(_ view: LoomView, _ element: Element, at local: CGPoint? = nil, hold: TimeInterval = 0) throws {
        let frame = view.rect(of: element)
        let point = view.convert(CGPoint(x: frame.minX + (local?.x ?? frame.width / 2), y: frame.minY + (local?.y ?? frame.height / 2)), to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                             windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown))
        if hold > 0 { RunLoop.current.run(until: Date().addingTimeInterval(hold)) }
        view.mouseUp(with: try event(.leftMouseUp))
    }

    func testAPillIsItsOwnHitTargetWithoutWrapperOrHitRectElements() throws {
        let view = try view([chip("builtin.a", x: 40), chip("builtin.b", x: 100, selected: true)])
        let plain = try element(view, id: "reaction-builtin.a")
        XCTAssertEqual(subtree(plain).count, 6)
        XCTAssertEqual(plain.parent?.kind, .group)
        XCTAssertEqual(view.rect(of: plain), CGRect(x: 40, y: 50, width: 56, height: 30))
        XCTAssertEqual(plain.frame.origin, CGPoint(x: 40, y: 50))
        XCTAssertTrue(subtree(plain).filter { $0.kind == .rect }.isEmpty)
        XCTAssertNotNil(plain.style.onTap)
        XCTAssertNotNil(plain.style.onLongPress)
        XCTAssertEqual(plain.style.accessibilityRole, "button")
        XCTAssertEqual(plain.style.accessibilityLabel, "Reaction builtin.a")
        XCTAssertEqual(plain.style.tooltip, "2")
        XCTAssertEqual(plain.style.pressScale, 1.03, accuracy: 0.0001)
        XCTAssertFalse(plain.style.disabled)
        let icon = try element(view, id: "reaction-icon-builtin.a")
        XCTAssertEqual(icon.kind, .image)
        XCTAssertEqual(icon.style.image, "icon.builtin.a")
        XCTAssertEqual(subtree(plain).filter { $0.kind == .text }.map(\.style.counter), ["numeric"])

        let chosen = try element(view, id: "reaction-builtin.b")
        XCTAssertEqual(subtree(chosen).count, 8)
        let surface = try XCTUnwrap(subtree(chosen).first { $0.kind == .rect })
        XCTAssertEqual(surface.style.transition, "springGrow@0.1/0.2|shrink@0.01/0.2")
        XCTAssertEqual(surface.style.width, 56)
    }

    func testAvatarsAreOneImageEachAndOnlyLaterOnesAreMasked() throws {
        let avatars: [Value] = [
            .record(["id": .string("peer.2"), "x": .int(42), "mask": .string("crescent")]),
            .record(["id": .string("peer.1"), "x": .int(30)])
        ]
        let view = try view([chip("builtin.a", x: 40, avatars: avatars)])
        let pill = try element(view, id: "reaction-builtin.a")
        let images = subtree(pill).filter { $0.kind == .image && $0.style.image.hasPrefix("peer.") }
        XCTAssertEqual(images.map(\.style.image), ["peer.2", "peer.1"])
        XCTAssertEqual(images.map(\.style.cornerRadius), [0, 10])
        XCTAssertEqual(images.map(\.style.offsetX), [42, 30])
        XCTAssertEqual(images.map(\.style.transition), ["grow/0.2|shrink/0.2", "grow/0.2|shrink/0.2"])
        XCTAssertEqual(images.map { $0.parent?.kind }, [.group, .group])
        XCTAssertEqual(subtree(pill).count, 11)
        XCTAssertTrue(subtree(pill).filter { $0.kind == .text }.isEmpty)
    }

    func testVideoCustomEmojiLayerMatchesTheStandardReactionIconFrame() throws {
        final class VideoSticker: LoomHostedLayer, LoomInlineMedia, LoomImageSource {
            let layer = CALayer()
            func handles(_ name: String) -> Bool { false }
            func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? { nil }
            func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? { id == "chathost:e:42" ? self : nil }
            func hosted(in view: NSView?) {}
            func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
        }
        let video = VideoSticker()
        let avatar: Value = .record(["id": .string("peer.1"), "x": .int(30)])
        let view = try view([chip("builtin.a", x: 40), chip("custom.42", x: 100, avatars: [avatar], emoji: "chathost:e:42")], images: video, hostedLayers: {
            $0.style.image == "chat-reaction-emoji:chathost:e:42" ? video : nil
        })
        let builtin = try element(view, id: "reaction-icon-builtin.a")
        let custom = try element(view, id: "reaction-icon-custom.42")
        XCTAssertEqual(custom.frame.size, builtin.frame.size)
        XCTAssertEqual(video.layer.frame, CGRect(origin: .zero, size: builtin.frame.size))
        XCTAssertTrue(video.layer.superlayer === (custom.renderObject as? CALayer))
    }

    func testTapsReactInNormalModeAndSelectModeKeepsThePillButIgnoresIt() throws {
        let view = try view([chip("builtin.a", x: 40), chip("stars", x: 100, stars: true)])
        var events: [[Value]] = []
        view.onEmit = { name, args in if name == "drawnReaction" { events.append(args) } }
        let pill = try element(view, id: "reaction-builtin.a")
        let row = try XCTUnwrap(pill.parent?.parent?.parent)
        try press(view, row, at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(events, [])
        try press(view, pill)
        try press(view, pill, at: CGPoint(x: 12, y: 12))
        XCTAssertEqual(events, [[.int(3), .string("builtin.a"), .string("tap")], [.int(3), .string("builtin.a"), .string("tap")]])

        view.runtime.set("ix", .record(LoomRecord(["3": .record(["ck": check])])))
        view.updateNow()
        let selecting = try element(view, id: "reaction-builtin.a")
        XCTAssertTrue(selecting === pill)
        XCTAssertTrue(selecting.style.disabled)
        XCTAssertEqual(selecting.style.pressScale, 1)
        XCTAssertEqual(selecting.style.pressOpacity, 1)
        XCTAssertEqual(selecting.style.tooltip, "")
        XCTAssertEqual(selecting.style.accessibilityRole, "")
        XCTAssertEqual(selecting.style.accessibilityLabel, "")
        try press(view, selecting)
        XCTAssertEqual(events.count, 2)

        view.runtime.set("ix", .record(LoomRecord([String: Value]())))
        view.updateNow()
        XCTAssertTrue(try element(view, id: "reaction-builtin.a") === pill)
        try press(view, pill)
        XCTAssertEqual(events.count, 3)
    }

    func testHoldingAPillSendsHoldInsteadOfATapAndNothingWhileSelecting() throws {
        let saved = LoomView.longPressDelay
        LoomView.longPressDelay = 0.02
        defer { LoomView.longPressDelay = saved }
        let view = try view([chip("stars", x: 40, stars: true), chip("builtin.a", x: 100)])
        var events: [[Value]] = []
        view.onEmit = { name, args in if name == "drawnReaction" { events.append(args) } }
        let stars = try element(view, id: "reaction-stars")
        XCTAssertTrue(subtree(stars).contains { $0.kind == .media && $0.style.image == "chat-reaction-stars-effect" })
        try press(view, stars, hold: 0.15)
        try press(view, stars)
        try press(view, try element(view, id: "reaction-builtin.a"), hold: 0.15)
        XCTAssertEqual(events, [
            [.int(3), .string("stars"), .string("hold")],
            [.int(3), .string("stars"), .string("tap")],
            [.int(3), .string("builtin.a"), .string("hold")]
        ])
        view.runtime.set("ix", .record(LoomRecord(["3": .record(["ck": check])])))
        view.updateNow()
        try press(view, try element(view, id: "reaction-stars"), hold: 0.15)
        XCTAssertEqual(events.count, 3)
    }

    private final class AsyncImageSource: LoomImageSource {
        var pending: [String: (CGImage?, Bool) -> Void] = [:]

        func handles(_ name: String) -> Bool { name.hasPrefix("async.") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            pending[name] = update
            return nil
        }
    }

    func testReactionsArrivingChangingAndDisappearingOnUpdateWithAndWithoutReply() throws {
        for hasReply in [true, false] {
            for structuralAnimation in [0.0, 0.2] {
                let iconName = "chatbubble.test.sticker.heart.\(hasReply).\(structuralAnimation)"
                let asyncIcon = "async.reaction.\(hasReply).\(structuralAnimation)"
                var loadedImage: CGImage? = nil
                LoomImageNames.watch(iconName)
                defer { LoomImageNames.unwatch(iconName) }

                let payloads: [Int: Value] = [
                    1: payload(nil, reply: hasReply, height: 41),
                    2: payload([chip("builtin.heart", x: 40, count: "1", image: iconName)], reply: hasReply, height: 76),
                    3: payload([chip("builtin.heart", x: 40, count: "2", selected: true, image: iconName),
                                chip("builtin.fire", x: 102, count: "1", image: asyncIcon)], reply: hasReply, height: 76),
                    4: payload(nil, reply: hasReply, height: 41)
                ]
                let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
                libraries.implement("chatHistoryDrawn.presentation") { args in
                    guard args.count == 2, args[0] == .int(3), let rev = args[1].asInt else { return .null }
                    return payloads[rev] ?? .null
                }
                let source = AsyncImageSource()
                var theme = LoomTheme.light
                theme.images = { name in name == iconName ? loadedImage : nil }
                var context = LoomUIContext(theme: theme, localize: { $0 })
                context.libraries = libraries
                let view = LoomView(document: try document(), context: context, frame: CGRect(x: 0, y: 0, width: 400, height: 120),
                                    images: source, trust: .app, rendersInitially: false)
                view.structuralAnimation = structuralAnimation
                view.runtime.set("rows", .list([rowRecord(height: 60, revision: 1)]))
                view.updateNow()

                XCTAssertNil(try elementOrNil(view, id: "reaction-builtin.heart"))
                if hasReply {
                    XCTAssertNotNil(try elementOrNil(view, id: "reply-3"))
                } else {
                    XCTAssertNil(try elementOrNil(view, id: "reply-3"))
                }

                XCTAssertTrue(view.runtime.applyListOps("rows", [.update(key: .int(3), record: rowRecord(height: 92, revision: 2, morph: true), at: 0)]))
                view.updateNow()
                try assertPillVisible(view, id: "builtin.heart", localFrame: CGRect(x: 40, y: 50, width: 56, height: 30), count: "1", iconImageLoaded: false)

                let iconBitmap = try solidImage()
                loadedImage = iconBitmap
                LoomImageNames.invalidate([iconName])
                try assertPillVisible(view, id: "builtin.heart", localFrame: CGRect(x: 40, y: 50, width: 56, height: 30), count: "1", iconImageLoaded: true)

                XCTAssertTrue(view.runtime.applyListOps("rows", [.update(key: .int(3), record: rowRecord(height: 92, revision: 3, morph: true), at: 0)]))
                view.updateNow()
                try assertPillVisible(view, id: "builtin.heart", localFrame: CGRect(x: 40, y: 50, width: 56, height: 30), count: "2", iconImageLoaded: true)
                try assertPillVisible(view, id: "builtin.fire", localFrame: CGRect(x: 102, y: 50, width: 56, height: 30), count: "1", iconImageLoaded: false)

                LoomView.beginFrameBatching()
                source.pending[asyncIcon]?(iconBitmap, false)
                LoomView.endFrameBatching()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                try assertPillVisible(view, id: "builtin.fire", localFrame: CGRect(x: 102, y: 50, width: 56, height: 30), count: "1", iconImageLoaded: true)

                XCTAssertTrue(view.runtime.applyListOps("rows", [.update(key: .int(3), record: rowRecord(height: 60, revision: 4, morph: true), at: 0)]))
                view.updateNow()
                XCTAssertNil(try elementOrNil(view, id: "reaction-builtin.heart"))
                XCTAssertNil(try elementOrNil(view, id: "reaction-builtin.fire"))
                if hasReply {
                    XCTAssertNotNil(try elementOrNil(view, id: "reply-3"))
                }
            }
        }
    }

}
