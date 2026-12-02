import AppKit
import XCTest
@testable import LoomUI
import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChatHistoryDrawnFlowTests: XCTestCase {
    private func screen(_ suffix: String) throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.history.list\(suffix)")
        let source = try String(contentsOf: file.appendingPathExtension("loom"), encoding: .utf8)
        let path = file.appendingPathExtension("loom").standardizedFileURL.resolvingSymlinksInPath()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app,
                                                modules: LoomModules.fileResolver(root: path.deletingLastPathComponent()), sourceID: path.path)
        XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: file.appendingPathExtension("loomb"), profile: .telegram))
        return document
    }

    private func span(_ part: String) -> Value {
        .list([.record(["host": .string("scope/3.1.\(part)"), "gen": .int(19), "text": .string(part)])])
    }

    private func bubble(edited: Bool = true, sent: Bool = true, read: Bool = true, direct: Bool = false) -> Value {
        .record([
            "fill": .string("fill"), "fm": .string("stretch"), "mask": .string("mask"),
            "direct": .bool(direct), "slice": .string("slice 16 21 15 16"), "assetScale": .double(2),
            "x": .int(31), "y": .int(3), "w": .int(109), "h": .int(41),
            "text": span("t"), "tx": .int(42), "ty": .int(9),
            "time": span("d"), "dx": .int(84), "dy": .int(28),
            "edit": edited ? span("e") : .null, "ex": .int(61), "ey": .int(28),
            "state": sent ? .string("sent") : .null, "sx": .int(114), "sy": .int(30), "sw": .int(9), "sh": .int(7),
            "read": read ? .string("read") : .null, "rx": .int(119), "ry": .int(30), "rw": .int(9), "rh": .int(7)
        ])
    }

    private func row(_ key: Int, _ height: Double, revision: Int = 1) -> Value {
        .record(["h": .double(height), "k": .int(key), "r": .int(revision)])
    }

    private func drawnRuntime(_ payloads: [Int: Value]) throws -> LoomRuntime {
        let document = try screen(".drawn")
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard arguments.count == 2, arguments[0] == .int(3), let revision = arguments[1].asInt else { return .null }
            return payloads[revision] ?? .null
        }
        return LoomRuntime(document: document, libraries: libraries, trust: .app)
    }

    private func taggedRows(_ runtime: LoomRuntime, _ rows: [Value]) throws -> [Element] {
        runtime.set("rows", .list(rows))
        _ = runtime.flush()
        return try taggedRows(runtime, count: rows.count)
    }

    private func taggedRows(_ runtime: LoomRuntime, count: Int) throws -> [Element] {
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        XCTAssertEqual(list.rowCount, count)
        return try (0 ..< list.rowCount).map { index in
            let row = try XCTUnwrap(runtime.realize(list, row: index), "Missing lazy row at index \(index)")
            var tagged: [Element] = []
            row.forEachDescendant { if $0.style.id.hasPrefix("m") { tagged.append($0) } }
            XCTAssertEqual(tagged.count, 1, "Expected a single displayed node for row \(index)")
            return try XCTUnwrap(tagged.first)
        }
    }

    private func parts(_ row: Element) -> [Element] {
        var result: [Element] = []
        row.forEachDescendant { if $0.kind == .image || $0.kind == .text { result.append($0) } }
        return result
    }

    func testPlainBodyTextsMorphWhenTheirTextChangesAndFoldedBlocksDoNot() throws {
        guard case var .record(payload) = bubble() else { return XCTFail("bubble payload") }
        payload["parts"] = .list([
            .record(["s": span("t1"), "x": .int(42), "y": .int(39), "f": .null]),
            .record(["s": span("t2"), "x": .int(42), "y": .int(60), "f": .record(["h": .double(22), "w": .double(80), "r": .double(4), "k": .string("q2")])])
        ])
        let runtime = try drawnRuntime([1: .record(payload)])
        let drawn = try XCTUnwrap(taggedRows(runtime, [row(3, 120)]).first)
        let texts = parts(drawn).filter { $0.kind == .text }
        XCTAssertEqual(try XCTUnwrap(texts.first { $0.style.spans == span("t") }).style.contentTransition, "textMorph")
        XCTAssertEqual(try XCTUnwrap(texts.first { $0.style.spans == span("t1") }).style.contentTransition, "textMorph")
        XCTAssertEqual(try XCTUnwrap(texts.first { $0.style.spans == span("t2") }).style.contentTransition, "")
        XCTAssertEqual(try XCTUnwrap(texts.first { $0.style.spans == span("d") }).style.contentTransition, "textMorph")
    }

    func testFoldedHostTextBlocksSitInARoundedClipOnTheRowCurveAndPlainBlocksStayBare() throws {
        guard case var .record(payload) = bubble() else { return XCTFail("bubble payload") }
        payload["tf"] = .record(["h": .double(30), "w": .double(90), "r": .double(4), "k": .string("q0")])
        payload["parts"] = .list([
            .record(["s": span("t1"), "x": .int(42), "y": .int(39), "f": .null]),
            .record(["s": span("t2"), "x": .int(42), "y": .int(60), "f": .record(["h": .double(22), "w": .double(80), "r": .double(4), "k": .string("q2")])])
        ])
        let runtime = try drawnRuntime([1: .record(payload)])
        let drawn = try XCTUnwrap(taggedRows(runtime, [row(3, 120)]).first)
        let texts = parts(drawn).filter { $0.kind == .text }
        let body = try XCTUnwrap(texts.first { $0.style.spans == span("t") })
        let clip = try XCTUnwrap(body.layoutParent)
        XCTAssertEqual(clip.style.id, "q0")
        XCTAssertEqual(clip.style.offsetX, 42)
        XCTAssertEqual(clip.style.offsetY, 9)
        XCTAssertEqual(clip.style.width, 90)
        XCTAssertEqual(clip.style.height, 30)
        XCTAssertEqual(clip.style.cornerRadius, 4)
        XCTAssertTrue(clip.style.clip)
        XCTAssertEqual(clip.style.animation, 0)
        XCTAssertEqual(body.style.offsetX, 0)
        let plain = try XCTUnwrap(texts.first { $0.style.spans == span("t1") })
        XCTAssertEqual(plain.style.offsetX, 42)
        XCTAssertEqual(plain.style.offsetY, 39)
        let folded = try XCTUnwrap(texts.first { $0.style.spans == span("t2") })
        XCTAssertEqual(folded.layoutParent?.style.id, "q2")
        XCTAssertEqual(folded.layoutParent?.style.height, 22)
    }

    func testRichDocumentSlideshowUsesLoomPagesForStillsAndHostsPlayback() throws {
        guard case var .record(payload) = bubble() else { return XCTFail("Missing bubble payload") }
        payload["x5"] = .list([.record([
            "k": .string("rtSlide"), "i": .string("slideshow"), "row": .int(3), "first": .int(0),
            "x": .int(15), "y": .int(30), "w": .int(110), "h": .int(80), "r": .int(8),
            "c": .string("#000000"), "pc": .bool(false), "position": .int(0),
            "pages": .list([
                .record(["id": .int(0), "image": .string("fixture-photo")]),
                .record(["id": .int(1), "native": .string("m.1.0.0.0.")])
            ])
        ])])
        let runtime = try drawnRuntime([1: .record(payload)])
        let row = try XCTUnwrap(taggedRows(runtime, [self.row(3, 120)]).first)
        var pages: Element?
        var still: Element?
        var player: Element?
        row.forEachDescendant {
            if $0.style.pager { pages = $0 }
            if $0.style.image == "fixture-photo" { still = $0 }
            if $0.style.image == "chatrich:3:rt:m.1.0.0.0." { player = $0 }
        }
        XCTAssertEqual(pages?.kind, .hscroll)
        XCTAssertEqual(pages?.style.width, 110)
        XCTAssertEqual(still?.kind, .image)
        XCTAssertEqual(player?.kind, .media)
    }

    func testBothBundledDocumentsKeepTheSameListMetaAndTheDefaultHostsBareRows() throws {
        let original = try screen("")
        let drawn = try screen(".drawn")
        XCTAssertEqual(original.meta, drawn.meta)
        let runtime = LoomRuntime(document: original, trust: .app)
        let row = try XCTUnwrap(taggedRows(runtime, [.record(["h": .double(36), "k": .int(1)])]).first)
        XCTAssertEqual(row.kind, .media)
        XCTAssertEqual(row.style.image, "chathistory:1")
        XCTAssertEqual(row.style.height, 36)
    }

    func testPrependingAHostedRowAndEditingADrawnRowInOneBatch() throws {
        let runtime = try drawnRuntime([1: bubble(edited: false), 2: bubble()])
        let packed = Value.int(36 * 4_294_967_296 + 1)
        let before = try taggedRows(runtime, [packed, row(3, 52)])
        let prepend = Value.int(30 * 4_294_967_296 + 2)
        XCTAssertTrue(runtime.applyListOps("rows", [
            .insert(at: 0, record: prepend),
            .update(key: .int(3), record: row(3, 60, revision: 2), at: 2)
        ]))

        _ = runtime.flush()
        let after = try taggedRows(runtime, count: 3)
        XCTAssertEqual(after.map(\.style.id), ["m2", "m1", "m3"])
        XCTAssertEqual(after.map(\.style.height), [30, 36, 60])
        XCTAssertTrue(after.contains { $0 === before[0] })
        let edited = try XCTUnwrap(after.last)
        XCTAssertTrue(parts(edited).contains { $0.style.spans == span("e") })
    }

    func testMixedDrawnAndHostedRowsPreserveKeysOrderHeightsAndPlacedParts() throws {
        let runtime = try drawnRuntime([1: bubble()])
        let rows = try taggedRows(runtime, [row(1, 36), row(3, 52), row(4, 32.5)])
        XCTAssertEqual(runtime.root.kind, .scroll)
        XCTAssertTrue(runtime.root.anchorsBottom)
        XCTAssertEqual(rows.map(\.style.id), ["m1", "m3", "m4"])
        XCTAssertEqual(rows.map { $0.style.height }, [36, 52, 32.5])
        let firstHosted = try XCTUnwrap(rows.first { $0.style.id == "m1" })
        let drawn = try XCTUnwrap(rows.first { $0.style.id == "m3" })
        let lastHosted = try XCTUnwrap(rows.first { $0.style.id == "m4" })
        XCTAssertEqual([firstHosted, lastHosted].map(\.kind), [.media, .media])
        XCTAssertEqual([firstHosted, lastHosted].map(\.style.image), ["chathistory:1", "chathistory:4"])
        var media = 0
        drawn.forEachDescendant { if $0.kind == .media { media += 1 } }
        XCTAssertEqual(media, 0)

        let images = parts(drawn).filter { $0.kind == .image }
        XCTAssertEqual(images.map(\.style.image), ["fill", "mask", "sent", "read"])
        let fill = try XCTUnwrap(images.first { $0.style.image == "fill" })
        let mask = try XCTUnwrap(images.first { $0.style.image == "mask" })
        XCTAssertEqual(fill.style.contentMode, "stretch")
        XCTAssertEqual(mask.style.contentMode, "slice 16 21 15 16")
        XCTAssertEqual(images.prefix(2).map { $0.style.width }, [109, 109])
        XCTAssertEqual(images.prefix(2).map { $0.style.height }, [41, 41])
        var maskOwner: Element?
        drawn.forEachDescendant {
            if $0.style.mask == .string("content") { maskOwner = $0 }
        }
        let owner = try XCTUnwrap(maskOwner)
        XCTAssertEqual(owner.style.offsetX, 31)
        XCTAssertEqual(owner.style.offsetY, 3)
        let texts = parts(drawn).filter { $0.kind == .text }
        XCTAssertEqual(texts.map(\.style.spans), [span("t"), span("d"), span("e")])
        XCTAssertEqual(texts.map(\.style.offsetX), [42, 84, 61])
        XCTAssertEqual(texts.map(\.style.offsetY), [9, 28, 28])
        XCTAssertEqual(images.suffix(2).map(\.style.offsetX), [114, 119])
    }

    func testPackedHostedRowsPreserveTheKeyWhenPromotedToADrawnRow() throws {
        let runtime = try drawnRuntime([1: bubble()])
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        var preparedKeys: [Value] = []
        XCTAssertTrue(runtime.bindLazyRowResources(to: list, prepare: { lifetime, _ in
            preparedKeys.append(lifetime.key)
        }, retire: { _ in }))
        let packed = Value.int(43 * 4_294_967_296 + 3)
        runtime.set("rows", .list([packed]))
        _ = runtime.flush()
        XCTAssertNotNil(runtime.realizeRow(withId: "m3"))
        let hosted = try XCTUnwrap(taggedRows(runtime, [packed]).first)
        XCTAssertEqual(hosted.kind, .media)
        XCTAssertEqual(hosted.style.id, "m3")
        XCTAssertEqual(hosted.style.image, "chathistory:3")
        XCTAssertEqual(hosted.style.height, 43)
        XCTAssertEqual(preparedKeys, [.int(3)])

        let drawn = try XCTUnwrap(taggedRows(runtime, [row(3, 52)]).first)
        XCTAssertEqual(drawn.style.id, "m3")
        XCTAssertEqual(drawn.style.height, 52)
        XCTAssertNotEqual(drawn.kind, .media)
        XCTAssertEqual(preparedKeys, [.int(3)])
    }

    func testDirectMaskRecordUsesTheControlAssetsAndPartPlacement() throws {
        let runtime = try drawnRuntime([1: bubble(), 2: bubble(direct: true)])
        let control = try XCTUnwrap(taggedRows(runtime, [row(3, 52)]).first)
        let controlParts = parts(control).filter { $0.style.image != "mask" }.map(\.style.snapshot)
        var controlOffset: CGPoint?
        control.forEachDescendant {
            if $0.style.mask == .string("content") {
                controlOffset = CGPoint(x: $0.style.offsetX, y: $0.style.offsetY)
            }
        }
        let direct = try XCTUnwrap(taggedRows(runtime, [row(3, 52, revision: 2)]).first)
        var directOwner: Element?
        direct.forEachDescendant {
            if $0.style.mask != .null { directOwner = $0 }
        }
        let owner = try XCTUnwrap(directOwner)
        XCTAssertEqual(owner.kind, .image)
        XCTAssertEqual(owner.style.image, "fill")
        XCTAssertEqual(owner.style.mask, .record(["image": .string("mask"), "slice": .string("slice 16 21 15 16"), "assetScale": .double(2), "flipOwner": .bool(true)]))
        XCTAssertEqual(owner.style.width, 109)
        XCTAssertEqual(owner.style.height, 41)
        XCTAssertEqual(CGPoint(x: owner.style.offsetX, y: owner.style.offsetY), try XCTUnwrap(controlOffset))
        XCTAssertTrue(owner.children.isEmpty)
        let directParts = parts(direct)
        XCTAssertTrue(directParts.first === owner)
        var expectedFill = try XCTUnwrap(controlParts.first)
        expectedFill.mask = owner.style.mask
        expectedFill.offsetX = owner.style.offsetX
        expectedFill.offsetY = owner.style.offsetY
        XCTAssertEqual(owner.style.snapshot, expectedFill)
        XCTAssertEqual(Array(directParts.dropFirst().map(\.style.snapshot)), Array(controlParts.dropFirst()))
    }

    func testSameKeyDropsOptionalPartsThenSwitchesToHostedAndBack() throws {
        let runtime = try drawnRuntime([1: bubble(), 2: bubble(edited: false, read: false), 3: bubble(edited: false, sent: false, read: false)])
        _ = try taggedRows(runtime, [row(3, 52)])
        let sent = try XCTUnwrap(taggedRows(runtime, [row(3, 52, revision: 2)]).first)
        XCTAssertEqual(parts(sent).filter { $0.kind == .text }.map(\.style.spans), [span("t"), span("d")])
        XCTAssertEqual(parts(sent).filter { $0.kind == .image }.map(\.style.image), ["fill", "mask", "sent"])
        let incoming = try XCTUnwrap(taggedRows(runtime, [row(3, 52, revision: 3)]).first)
        XCTAssertEqual(parts(incoming).filter { $0.kind == .image }.map(\.style.image), ["fill", "mask"])
        let hosted = try XCTUnwrap(taggedRows(runtime, [row(3, 52, revision: 4)]).first)
        XCTAssertEqual(hosted.kind, .media)
        XCTAssertEqual(hosted.style.id, "m3")
        XCTAssertEqual(hosted.style.image, "chathistory:3")
        let drawn = try XCTUnwrap(taggedRows(runtime, [row(3, 52)]).first)
        XCTAssertEqual(drawn.style.id, "m3")
        XCTAssertEqual(parts(drawn).filter { $0.kind == .text }.map(\.style.spans), [span("t"), span("d"), span("e")])
    }
    func testAuthoredIDProbeDoesNotPrepareUntilTheActualRowBegins() throws {
        let document = try screen(".drawn")
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        var prepared: [Int: Value] = [:]
        var began: [Int] = []
        var firstLookups: [Int: Value] = [:]
        let payload = bubble()
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard let key = arguments.first?.asInt else { return .null }
            let result = prepared[key] ?? .null
            if firstLookups[key] == nil { firstLookups[key] = result }
            return result
        }
        let runtime = LoomRuntime(document: document, initialState: ["rows": .list([])], libraries: libraries, trust: .app)
        runtime.rowHeightHint = { _, raw in
            guard case let .record(row) = raw, let height = row["h"]?.asDouble else { return nil }
            return CGFloat(height)
        }
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        XCTAssertTrue(runtime.bindLazyRowResources(to: list, prepare: { lifetime, raw in
            guard let key = lifetime.key.asInt, case let .record(record) = raw else {
                return XCTFail("Missing original keyed record")
            }
            XCTAssertEqual(record["k"], .int(key))
            XCTAssertEqual(record["r"], .int(1))
            prepared[key] = payload
            began.append(key)
        }, retire: { _ in }))
        runtime.set("rows", .list([row(1, 36), row(2, 37), row(3, 52)]))
        _ = runtime.flush()
        XCTAssertNil(runtime.realizeRow(withId: "missing", in: list))
        XCTAssertTrue(began.isEmpty)
        XCTAssertTrue(prepared.isEmpty)
        XCTAssertTrue(list.children.isEmpty)

        firstLookups.removeAll()
        let revealed = try XCTUnwrap(runtime.realizeRow(withId: "m3"))
        XCTAssertTrue(list.lazyRows?[2] === revealed)
        XCTAssertEqual(began, [3])
        XCTAssertEqual(Set(prepared.keys), [3])
        XCTAssertEqual(firstLookups[3], payload)
        XCTAssertEqual(parts(revealed).filter { $0.kind == .text }.map(\.style.spans), [span("t"), span("d"), span("e")])
    }

    private final class HostedRow: LoomNativeControl {
        let view = NSView()

        init() {
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.red.cgColor
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    func testMixedHistoryPaintsEveryVisibleRowDuringScrollAndArrival() throws {
        try checkScrollFrames(plainTextOnly: false)
    }

    func testPlainTextHistoryPaintsEveryVisibleRowDuringScrollAndArrival() throws {
        try checkScrollFrames(plainTextOnly: true)
    }

    private func checkScrollFrames(plainTextOnly: Bool) throws {
        let pattern: [(kind: String, height: CGFloat)] = plainTextOnly
            ? [52, 62, 58, 70, 52].map { ("text", $0) }
            : [("text", 52), ("reply", 92), ("media", 160), ("text", 52), ("reactions", 70), ("service", 40), ("date", 30)]
        func fixture(_ key: Int) -> (kind: String, height: CGFloat) { pattern[key % pattern.count] }
        let document = try screen(".drawn")
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        let registry = LoomHostText()
        let template = bubble(edited: false, sent: false, read: false, direct: true)
        var presentations: [Int: Value] = [:]
        libraries.implement("chatHistoryDrawn.presentation") { args in
            args.first?.asInt.flatMap { presentations[$0] } ?? .null
        }
        let frame = NSRect(x: 0, y: 0, width: 350, height: 430)
        let pixels = try XCTUnwrap(CGContext(data: nil, width: 218, height: 82, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        pixels.setFillColor(NSColor.blue.cgColor)
        pixels.fill(CGRect(x: 0, y: 0, width: 218, height: 82))
        let image = try XCTUnwrap(pixels.makeImage())
        var theme = LoomTheme.light
        theme.images = { _ in image }
        var context = LoomUIContext(theme: theme, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: frame,
                            media: { _, _ in HostedRow() }, trust: .app, rendersInitially: false, hostTextRegistry: registry)
        view.hostedViewsFollowScroll = true
        view.mediaFollowsScroll = true
        view.retainsFollowedMedia = true
        view.lazyViewportPadding = 0.125
        view.lazyMargin = 0.125
        view.lazyKeep = 2
        view.renderMargins = (0, 0)
        view.runtime.rowHeightHint = { _, value in
            guard case let .record(row) = value else { return nil }
            return row["h"]?.asDouble.map { CGFloat($0) }
        }
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertTrue(view.bindLazyRowResources(to: list, prepare: { lease, _ in
            guard let key = lease.key.asInt, fixture(key).kind == "text", case var .record(payload) = template else { return }
            let string = NSAttributedString(string: "Body \(key)", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black])
            let line = CTLineCreateWithAttributedString(string)
            guard let layout = LoomHostTextLayout(lines: [line], origins: [CGPoint(x: 0, y: 13)], size: CGSize(width: 72, height: 18),
                                                  lineHeight: 18, string: string, paletteIdentity: theme.identity, supported: true) else {
                return XCTFail("invalid host layout")
            }
            let id = "row/\(key)"
            let generation = registry.register(id, layout)
            payload["text"] = .list([.record(["host": .string(id), "gen": .int(Int(generation)), "text": .string(string.string)])])
            presentations[key] = .record(payload)
        }, retire: { lifetime in
            guard let key = lifetime.key.asInt else { return }
            registry.unregister("row/\(key)")
            presentations[key] = nil
        }))
        var count = 420
        func publish() {
            view.runtime.set("rows", .list((0 ..< count).map { row($0, fixture($0).height) }))
            view.updateNow()
        }
        view.setScrollInsets(top: 64, bottom: 0)
        publish()
        let windowFrame = frame.offsetBy(dx: -14000, dy: 0)
        let window = NSWindow(contentRect: windowFrame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        defer { window.close() }
        let scroll = try XCTUnwrap(view.firstScroll())
        let root = try XCTUnwrap(view.layer)
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: Int(frame.width), height: Int(frame.height), bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let data = try XCTUnwrap(bitmap.data?.assumingMemoryBound(to: UInt8.self))
        func pixelOffset(x: Int, y: Int) -> Int {
            (bitmap.height - 1 - y) * bitmap.bytesPerRow + x * 4
        }
        func assertRows(_ phase: String) throws {
            window.displayIfNeeded()
            CATransaction.flush()
            bitmap.clear(view.bounds)
            root.render(in: bitmap)
            var top = scroll.contentInsetTop - scroll.scrollOffset.y
            for key in 0 ..< count {
                let (kind, height) = fixture(key)
                let expected = CGRect(x: 0, y: top, width: frame.width, height: height)
                top += height
                guard expected.intersects(view.bounds) else { continue }
                let label = "\(phase) \(kind) row \(key)"
                let expectedPaint = kind == "text" ? CGRect(x: 31, y: expected.minY + 3, width: 109, height: 41) : expected
                let sample = expectedPaint.intersection(view.bounds)
                if sample.height >= 2 {
                    let x = Int(sample.maxX) - 7
                    let y = Int(sample.midY)
                    let at = pixelOffset(x: x, y: y)
                    let pixel = Array(UnsafeBufferPointer(start: data + at, count: 4))
                    let expectedColor = kind == "text" ? [0, 0, 255, 255] : [255, 0, 0, 255]
                    XCTAssertEqual(pixel.map(Int.init), expectedColor, "\(label) pixel at \(x), \(y)")
                }
                let element = try XCTUnwrap(view.element(id: "m\(key)"), label)
                XCTAssertEqual(view.rect(of: element), expected, label)
                if kind == "text" {
                    let body = try XCTUnwrap(parts(element).first { $0.kind == .text }, label)
                    let layer = try XCTUnwrap(body.renderObject as? CALayer, label)
                    XCTAssertNotNil(registry.entry("row/\(key)"), label)
                    let bodyRect = layer.convert(layer.bounds, to: root)
                    let expectedBody = CGRect(x: 42, y: expected.minY + 9, width: 72, height: 18)
                    XCTAssertEqual(bodyRect, expectedBody, label)
                    if view.bounds.contains(expectedBody) {
                        let hasInk = (Int(bodyRect.minY) ..< Int(bodyRect.maxY)).contains { y in
                            (Int(bodyRect.minX) ..< Int(bodyRect.maxX)).contains { x in
                                let i = pixelOffset(x: x, y: y)
                                return data[i + 2] < 40 && data[i + 3] > 240
                            }
                        }
                        XCTAssertTrue(hasInk, "\(label) missing body text")
                    }
                } else {
                    let native = try XCTUnwrap(view.nativeView(for: element), label)
                    XCTAssertTrue(native.window === window, label)
                    XCTAssertEqual(native.convert(native.bounds, to: view), expected, label)
                }
            }
        }
        try assertRows("open")
        view.renderMargins = (0, 240)
        let steps = Array(stride(from: 31, through: 1860, by: 31))
        let distances = [40, 95, 170, 720, 670, 4400, 8120, 300, 96, 0] + steps + steps.reversed()
        for distance in distances {
            view.scroll(scroll, toOffset: scroll.maxScrollOffset - CGFloat(distance), animated: false)
            try assertRows("scroll \(distance)")
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
            try assertRows("prefetch \(distance)")
        }
        XCTAssertGreaterThan(view.metrics.idleRenders, 0)
        for distance in [3800, 4300, 4050] {
            view.scroll(scroll, toOffset: scroll.maxScrollOffset - CGFloat(distance), animated: false)
            try assertRows("fling \(distance)")
        }
        count += 7
        publish()
        try assertRows("arrival while scrolled up")
        view.scroll(scroll, toOffset: scroll.maxScrollOffset, animated: false)
        try assertRows("return to latest")
        count += 7
        publish()
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset, accuracy: 1)
        try assertRows("arrival at bottom")
    }

    private func hostedBackdrop() -> Value {
        .record([
            "hosted": .bool(true), "base": .string("#ffffff"), "fill": .string("fill"), "mask": .string("mask"),
            "slice": .string("slice 16 21 15 16"), "assetScale": .double(2), "r": .int(4),
            "x": .int(31), "y": .int(3), "w": .int(109), "h": .int(41)
        ])
    }

    private func keyedRuntime(_ payload: @escaping (_ key: Int, _ revision: Int) -> Value) throws -> LoomRuntime {
        let document = try screen(".drawn")
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard arguments.count == 2, let key = arguments[0].asInt, let revision = arguments[1].asInt else { return .null }
            return payload(key, revision)
        }
        return LoomRuntime(document: document, libraries: libraries, trust: .app)
    }

    private func isHosted(_ row: Element, key: Int) -> Bool {
        var media: [Element] = []
        if row.kind == .media { media.append(row) }
        row.forEachDescendant { if $0.kind == .media { media.append($0) } }
        return media.count == 1 && media.first?.style.image == "chathistory:\(key)"
    }

    private func firstChildPath(from row: Element, to id: String) -> Element? {
        var element = row
        for _ in 0 ..< 5 {
            if element.style.id == id { return element }
            guard let child = element.children.first else { return nil }
            element = child
        }
        return element.style.id == id ? element : nil
    }

    func testPromotingADrawnRowSwapsOnlyThatRowToItsHostedMediaAtTheSameKeyAndHeight() throws {
        let runtime = try keyedRuntime { key, revision in
            key == 5 || revision == 1 ? self.bubble() : .null
        }
        let before = try taggedRows(runtime, [row(3, 52), row(4, 36), row(5, 44)])
        XCTAssertEqual(before.map { isHosted($0, key: Int($0.style.id.dropFirst())!) }, [false, false, false])
        let promoted = try taggedRows(runtime, [row(3, 52), row(4, 36, revision: 2), row(5, 44)])
        XCTAssertEqual(promoted.map(\.style.id), ["m3", "m4", "m5"])
        XCTAssertEqual(promoted.map { $0.style.height }, [52, 36, 44])
        XCTAssertEqual([isHosted(promoted[0], key: 3), isHosted(promoted[1], key: 4), isHosted(promoted[2], key: 5)], [false, true, false])
        XCTAssertTrue(promoted[0] === before[0])
        XCTAssertTrue(promoted[2] === before[2])
    }

    func testDemotionReturnsTheSameKeyToTheDrawnBubbleWithoutTouchingItsNeighbours() throws {
        let runtime = try keyedRuntime { key, revision in
            key == 4 && revision == 2 ? .null : self.bubble()
        }
        let drawn = try taggedRows(runtime, [row(3, 52), row(4, 36), row(5, 44)])
        let hosted = try taggedRows(runtime, [row(3, 52), row(4, 36, revision: 2), row(5, 44)])
        XCTAssertTrue(isHosted(hosted[1], key: 4))
        let back = try taggedRows(runtime, [row(3, 52), row(4, 36, revision: 3), row(5, 44)])
        XCTAssertFalse(isHosted(back[1], key: 4))
        XCTAssertEqual(back.map(\.style.id), ["m3", "m4", "m5"])
        XCTAssertEqual(back.map { $0.style.height }, [52, 36, 44])
        XCTAssertEqual(parts(back[1]).filter { $0.kind == .text }.map(\.style.spans), parts(drawn[1]).filter { $0.kind == .text }.map(\.style.spans))
        XCTAssertTrue(back[0] === drawn[0])
        XCTAssertTrue(back[2] === drawn[2])
    }

    func testASelectionDragPromotesSeveralRowsInOnePublication() throws {
        let runtime = try keyedRuntime { _, revision in
            revision == 1 ? self.bubble() : .null
        }
        let before = try taggedRows(runtime, [row(1, 40), row(2, 41), row(3, 42), row(4, 43)])
        let after = try taggedRows(runtime, [row(1, 40), row(2, 41, revision: 2), row(3, 42, revision: 2), row(4, 43)])
        XCTAssertEqual(after.map { isHosted($0, key: Int($0.style.id.dropFirst())!) }, [false, true, true, false])
        XCTAssertEqual(after.map { $0.style.height }, [40, 41, 42, 43])
        XCTAssertTrue(after[0] === before[0])
        XCTAssertTrue(after[3] === before[3])
    }

    func testAPromotedRowWithAHostedBackdropKeepsTheBackdropInvisibleUnderTheHostedRow() throws {
        let runtime = try keyedRuntime { _, revision in
            revision == 1 ? self.bubble() : self.hostedBackdrop()
        }
        _ = try taggedRows(runtime, [row(3, 52)])
        let promoted = try XCTUnwrap(taggedRows(runtime, [row(3, 52, revision: 2)]).first)
        XCTAssertEqual(promoted.style.id, "m3")
        XCTAssertEqual(promoted.style.height, 52)
        XCTAssertTrue(isHosted(promoted, key: 3))
        var backdrop: Element?
        promoted.forEachDescendant { if $0.style.id == "bubbleBackdrop4" { backdrop = $0 } }
        XCTAssertNotNil(backdrop)
        var texts = 0
        promoted.forEachDescendant { if $0.kind == .text { texts += 1 } }
        XCTAssertEqual(texts, 0)
    }

    func testEveryRowVariantReachesItsTaggedElementThroughFirstChildren() throws {
        let runtime = try keyedRuntime { key, _ in
            switch key {
            case 1: return self.bubble()
            case 2: return self.hostedBackdrop()
            default: return .null
            }
        }
        runtime.set("rows", .list([row(1, 40), row(2, 41), row(3, 42)]))
        _ = runtime.flush()
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        for (index, key) in [1, 2, 3].enumerated() {
            let realized = try XCTUnwrap(runtime.realize(list, row: index))
            XCTAssertTrue(list.lazyRows?[index] === realized)
            let tagged = try XCTUnwrap(firstChildPath(from: realized, to: "m\(key)"), "row \(key) is not reachable through first children")
            XCTAssertEqual(tagged.style.height, CGFloat([40, 41, 42][index]))
        }
        XCTAssertEqual(list.realizedSpan, 0 ... 2)
    }

    private func arrivingRow(_ key: Int, _ height: Double, revision: Int, insert: Int) -> Value {
        .record(["h": .double(height), "ins": .int(insert), "k": .int(key), "r": .int(revision)])
    }

    func testAnArrivingOutgoingRowHostedForTheSendFlightKeepsItsTagHeightAndNeighboursThenReturnsDrawn() throws {
        let runtime = try keyedRuntime { key, revision in
            key == 5 && revision == 2 ? .null : self.bubble(edited: false, sent: false, read: false)
        }
        let arrived = try taggedRows(runtime, [row(3, 52), row(4, 36), arrivingRow(5, 44, revision: 1, insert: 1)])
        XCTAssertEqual(arrived.map(\.style.id), ["m3", "m4", "m5"])
        XCTAssertEqual(arrived.map { isHosted($0, key: Int($0.style.id.dropFirst())!) }, [false, false, false])

        let flying = try taggedRows(runtime, [row(3, 52), row(4, 36), arrivingRow(5, 44, revision: 2, insert: 1)])
        XCTAssertEqual(flying.map(\.style.id), ["m3", "m4", "m5"])
        XCTAssertEqual(flying.map { $0.style.height }, [52, 36, 44])
        XCTAssertEqual([isHosted(flying[0], key: 3), isHosted(flying[1], key: 4), isHosted(flying[2], key: 5)], [false, false, true])
        XCTAssertTrue(flying[0] === arrived[0])
        XCTAssertTrue(flying[1] === arrived[1])

        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        let hostedRoot = try XCTUnwrap(runtime.realize(list, row: 2))
        XCTAssertTrue(firstChildPath(from: hostedRoot, to: "m5") === flying[2], "the flight-hosted row must stay reachable for the row motion")

        let landed = try taggedRows(runtime, [row(3, 52), row(4, 36), row(5, 44, revision: 3)])
        XCTAssertEqual(landed.map(\.style.id), ["m3", "m4", "m5"])
        XCTAssertEqual(landed.map { $0.style.height }, [52, 36, 44])
        XCTAssertFalse(isHosted(landed[2], key: 5))
        XCTAssertEqual(parts(landed[2]).filter { $0.kind == .text }.map(\.style.spans), parts(arrived[2]).filter { $0.kind == .text }.map(\.style.spans))
        XCTAssertTrue(landed[0] === arrived[0])
        XCTAssertTrue(landed[1] === arrived[1])
        let drawnRoot = try XCTUnwrap(runtime.realize(list, row: 2))
        XCTAssertTrue(firstChildPath(from: drawnRoot, to: "m5") === landed[2], "the landed drawn row must stay reachable for the row motion")
    }

    private func chromeRecord(shift: Double = 0, overlay: Bool = false) -> Value {
        .record([
            "sx": .double(shift),
            "av": .list([.record(["n": .string("peer:7"), "x": .int(40), "y": .int(4), "w": .int(18), "h": .int(18), "bw": .double(1.5), "bc": .string("#ffffffff")])]),
            "boxes": .list([.record(["c": .string("#00000026"), "x": .int(31), "y": .int(44), "w": .int(109), "h": .double(0.5), "r": .int(0),
                                     "bi": .null, "bx": .int(0), "by": .int(0), "bw": .int(0), "bh": .int(0)])]),
            "parts": .list([.record(["s": span("cc0"), "x": .int(70), "y": .int(56)])]),
            "marks": .list([.record(["n": .string("failed"), "x": .int(100), "y": .int(30), "w": .int(12), "h": .int(12)])]),
            "dots": .list([.record(["c": .string("#3390ecff"), "x": .int(90), "y": .int(60), "w": .int(6), "h": .int(6)])]),
            "lines": .list([]),
            "clock": .record(["f": .string("clockFace"), "fw": .int(12), "fh": .int(12), "hr": .string("clockHour"), "hx": .int(5), "hy": .int(2),
                              "hw": .int(2), "hh": .int(8), "mn": .string("clockMinute"), "mx": .int(5), "my": .int(3), "mw": .int(2), "mh": .int(6),
                              "x": .int(110), "y": .int(30), "w": .int(12), "h": .int(12)]),
            "share": .record(["i": .string("shareIcon"), "ix": .int(4), "iy": .int(4), "iw": .int(24), "ih": .int(24), "fill": .null,
                              "blur": .null, "r": .double(15.5), "x": .int(150), "y": .int(10), "w": .int(31), "h": .int(31),
                              "ps": .double(1.03), "pid": .string("csh3")]),
            "overlay": overlay ? .record(["i": .string("commentsIcon"), "ix": .int(8), "iy": .int(5), "iw": .int(16), "ih": .int(16), "fill": .string("#00000033"),
                                          "blur": .null, "hide": .bool(false), "r": .double(16), "x": .int(150), "y": .int(50), "w": .int(32), "h": .int(42),
                                          "ps": .double(1.03), "pid": .string("cov3")]) : .null,
            "op": .list(overlay ? [.record(["s": span("co0"), "x": .int(160), "y": .int(73)])] : []),
            "ospin": .null,
            "spins": .list([.record(["c": .string("#3390ecff"), "x": .int(116), "y": .int(57), "w": .int(16), "h": .int(16)])]),
            "media": .list([.record(["s": .string("chatchrome:status:3"), "x": .int(80), "y": .int(4), "w": .int(16), "h": .int(16)])])
        ])
    }

    private func chromeBubble(shift: Double = 0, list: Bool = false, overlay: Bool = false) -> Value {
        .record([
            "fill": .string("fill"), "mask": .string("mask"),
            "direct": .bool(false), "slice": .string("slice 16 21 15 16"), "assetScale": .double(2),
            "x": .int(31), "y": .int(3), "w": .int(109), "h": .int(41),
            "text": span("t"), "tx": .int(42), "ty": .int(9),
            "time": span("d"), "dx": .int(84), "dy": .int(28),
            "edit": .null, "ex": .int(0), "ey": .int(0),
            "state": .null, "sx": .int(0), "sy": .int(0), "sw": .int(0), "sh": .int(0),
            "read": .null, "rx": .int(0), "ry": .int(0), "rw": .int(0), "rh": .int(0),
            "chrome": chromeRecord(shift: shift, overlay: overlay), "list": .bool(list)
        ])
    }

    func testChromeRecordDrawsAvatarsClockMarksPartsDotsAndStatusMediaAfterTheBubble() throws {
        let runtime = try drawnRuntime([1: chromeBubble()])
        let drawn = try XCTUnwrap(taggedRows(runtime, [row(3, 70)]).first)
        let images = parts(drawn).filter { $0.kind == .image }.map(\.style.image)
        for name in ["peer:7", "failed", "clockFace", "clockHour", "clockMinute"] {
            XCTAssertTrue(images.contains(name), name)
        }
        XCTAssertFalse(images.contains("shareIcon"))
        XCTAssertLessThan(try XCTUnwrap(images.firstIndex(of: "mask")), try XCTUnwrap(images.firstIndex(of: "peer:7")))
        let texts = parts(drawn).filter { $0.kind == .text }
        XCTAssertEqual(texts.last?.style.spans, span("cc0"))
        var media: [Element] = []
        drawn.forEachDescendant { if $0.kind == .media { media.append($0) } }
        XCTAssertEqual(media.map(\.style.image), ["chatchrome:status:3"])
        XCTAssertEqual(media.first?.style.width, 16)
        var avatar: Element?
        drawn.forEachDescendant { if $0.kind == .image, $0.style.image == "peer:7" { avatar = $0 } }
        XCTAssertEqual(avatar?.style.offsetX, 40)
        XCTAssertEqual(avatar?.style.width, 18)
    }

    func testChromeUnderMarksDrawBelowTheForwardHeaderAndOutsideTheShiftedChromeGroup() throws {
        guard case var .record(payload) = chromeBubble(shift: -32), case var .record(chrome) = payload["chrome"] else { return XCTFail("chrome payload") }
        chrome["um"] = .list([.record(["n": .string("psa"), "x": .int(76), "y": .int(9), "w": .int(18), "h": .int(18)])])
        payload["chrome"] = .record(chrome)
        payload["parts"] = .list([.record(["s": span("f"), "x": .int(42), "y": .int(9)])])
        let runtime = try drawnRuntime([1: .record(payload)])
        let drawn = try XCTUnwrap(taggedRows(runtime, [row(3, 70)]).first)
        let leaves = parts(drawn)
        XCTAssertEqual(leaves.filter { $0.style.image == "psa" }.count, 1)
        let psa = try XCTUnwrap(leaves.firstIndex { $0.kind == .image && $0.style.image == "psa" })
        let forward = try XCTUnwrap(leaves.firstIndex { $0.kind == .text && $0.style.spans == span("f") })
        let failed = try XCTUnwrap(leaves.firstIndex { $0.kind == .image && $0.style.image == "failed" })
        XCTAssertLessThan(try XCTUnwrap(leaves.firstIndex { $0.style.image == "mask" }), psa)
        XCTAssertLessThan(psa, forward)
        XCTAssertLessThan(forward, failed)
        XCTAssertEqual(leaves[psa].style.offsetX, 76)
        var parent = leaves[psa].parent
        while let node = parent, node !== drawn {
            XCTAssertNotEqual(node.style.offsetX, -32)
            parent = node.parent
        }
    }

    func testChromeShareButtonFollowsTheHoveredRowAndTheSelectionShiftMovesTheChromeGroup() throws {
        let runtime = try drawnRuntime([1: chromeBubble(shift: -32)])
        _ = try taggedRows(runtime, [row(3, 70)])
        runtime.set("chromeHover", .int(3))
        let hovered = try XCTUnwrap(taggedRows(runtime, [row(3, 70)]).first)
        XCTAssertTrue(parts(hovered).contains { $0.style.image == "shareIcon" })
        var shifted = false
        hovered.forEachDescendant { if $0.style.offsetX == -32 { shifted = true } }
        XCTAssertTrue(shifted)
        runtime.set("chromeHover", .int(9))
        let other = try XCTUnwrap(taggedRows(runtime, [row(3, 70)]).first)
        XCTAssertFalse(parts(other).contains { $0.style.image == "shareIcon" })
    }

    func testCommentsOverlayButtonAndCountShowWithoutHover() throws {
        let runtime = try drawnRuntime([1: chromeBubble(overlay: true)])
        let resting = try XCTUnwrap(taggedRows(runtime, [row(3, 70)]).first)
        XCTAssertTrue(parts(resting).contains { $0.style.image == "commentsIcon" })
        XCTAssertTrue(parts(resting).contains { $0.kind == .text && $0.style.spans == span("co0") })
        runtime.set("chromeHover", .int(3))
        let hovered = try XCTUnwrap(taggedRows(runtime, [row(3, 70)]).first)
        XCTAssertTrue(parts(hovered).contains { $0.style.image == "commentsIcon" })
        XCTAssertTrue(parts(hovered).contains { $0.kind == .text && $0.style.spans == span("co0") })
    }

    func testShareAndCommentsOverlayButtonsPressScaleLikeLegacyWithTheOverlayCountInside() throws {
        let runtime = try drawnRuntime([1: chromeBubble(overlay: true)])
        runtime.set("chromeHover", .int(3))
        let hovered = try XCTUnwrap(taggedRows(runtime, [row(3, 70)]).first)
        var share: Element?
        var overlay: Element?
        hovered.forEachDescendant {
            if $0.style.id == "csh3" { share = $0 }
            if $0.style.id == "cov3" { overlay = $0 }
        }
        let shareButton = try XCTUnwrap(share)
        let overlayButton = try XCTUnwrap(overlay)
        XCTAssertEqual(shareButton.style.pressScale, 1.03, accuracy: 0.0001)
        XCTAssertEqual(overlayButton.style.pressScale, 1.03, accuracy: 0.0001)
        XCTAssertTrue(parts(shareButton).contains { $0.style.image == "shareIcon" })
        XCTAssertTrue(parts(overlayButton).contains { $0.style.image == "commentsIcon" })
        XCTAssertTrue(parts(overlayButton).contains { $0.kind == .text && $0.style.spans == span("co0") })
        var current: Element? = overlayButton
        while let node = current, node !== hovered {
            XCTAssertNil(node.style.onTap)
            current = node.parent
        }
    }

    func testListRowsSkipTheBubbleBackdropAndKeepTheirChromeAndSpinners() throws {
        let runtime = try drawnRuntime([1: chromeBubble(list: true)])
        let drawn = try XCTUnwrap(taggedRows(runtime, [row(3, 70)]).first)
        let images = parts(drawn).filter { $0.kind == .image }.map(\.style.image)
        XCTAssertFalse(images.contains("fill"))
        XCTAssertFalse(images.contains("mask"))
        XCTAssertTrue(images.contains("peer:7"))
        var spinners = 0
        drawn.forEachDescendant { if $0.kind == .spinner { spinners += 1 } }
        XCTAssertEqual(spinners, 1)
    }

    private func interactionRow(_ runtime: LoomRuntime, _ entries: [String: Value]) throws -> Element {
        runtime.set("ix", .record(LoomRecord(entries)))
        return try XCTUnwrap(taggedRows(runtime, [row(3, 52)]).first)
    }

    private func descendants(_ row: Element, _ kind: NodeKind) -> [Element] {
        var result: [Element] = []
        row.forEachDescendant { if $0.kind == kind { result.append($0) } }
        return result
    }

    func testAPlainTextRowMaterialisesOneElementPerAbsentOptionalGroup() throws {
        let runtime = try drawnRuntime([1: bubble(edited: false, sent: false, read: false, direct: true)])
        let row = try interactionRow(runtime, [:])
        let flow = descendants(row, .conditional) + descendants(row, .forEach)
        XCTAssertEqual(row.subtreeCount, 22)
        XCTAssertEqual(descendants(row, .conditional).count, 14)
        XCTAssertEqual(descendants(row, .forEach).count, 2)
        XCTAssertEqual(flow.filter { $0.children.isEmpty }.count, 10)
        XCTAssertEqual(parts(row).filter { $0.kind == .image }.map(\.style.image), ["fill"])
        XCTAssertEqual(parts(row).filter { $0.kind == .text }.count, 2)

        let rich = try drawnRuntime([1: bubble(edited: true, sent: true, read: true, direct: true)])
        let full = try interactionRow(rich, [:])
        XCTAssertEqual(parts(full).filter { $0.kind == .image }.map(\.style.image), ["fill", "sent", "read"])
        XCTAssertEqual(parts(full).filter { $0.kind == .text }.count, 3)
        XCTAssertEqual(full.subtreeCount, 28)
    }

    func testDrawnDocumentsDecodeWithinTheDefaultTreeDepth() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let loom = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        for name in ["chat.history.list.drawn", "peermedia.savedmessages", "chat.settings.preview"] {
            let data = try LoomScreenBuild.binary(at: loom.appendingPathComponent("\(name).loomb"), profile: .telegram)
            XCTAssertNoThrow(try Document(data: data), name)
        }
    }

    func testAnIdleDrawnRowHasNoInteractionLayers() throws {
        let runtime = try drawnRuntime([1: bubble()])
        let row = try interactionRow(runtime, [:])
        XCTAssertEqual(row.style.id, "m3")
        XCTAssertEqual(parts(row).filter { $0.kind == .image }.map(\.style.image), ["fill", "mask", "sent", "read"])
        XCTAssertTrue(descendants(row, .rect).isEmpty)
        XCTAssertEqual(row.style.accessibilityLabel, "")
    }

    func testInteractionStateDrawsSelectionFocusSlideCheckAndReplyArrowWithoutTouchingThePresentation() throws {
        let runtime = try drawnRuntime([1: bubble()])
        let check: Value = .record([
            "x": .int(300), "y": .int(14), "w": .int(22), "h": .int(22),
            "u": .string("toggle"), "uw": .int(22), "uh": .int(22), "ux": .int(0), "uy": .int(0),
            "si": .string("toggled"), "sw": .int(22), "sh": .int(22), "sx": .int(0), "sy": .int(0), "s": .bool(true)
        ])
        let arrow: Value = .record([
            "x": .int(280), "y": .int(9), "dd": .int(0), "sf": .string("#00000099"), "c": .string("#000000ff"),
            "sp": .double(0.5), "p": .double(0.5), "fp": .double(0.6), "s": .double(0.86), "o": .int(1), "co": .int(1),
            "ok": .bool(false), "out": .bool(false), "ra": .null, "rao": .int(0), "fa": .null,
            "i": .string("reply"), "iw": .int(16), "ih": .int(16), "ix": .double(8.5), "iy": .double(8.5)
        ])
        let focus: Value = .record(["c": .string("#3390ec80"), "v": .list([.int(0), .double(0.3), .int(0)]),
                                    "t": .list([.int(0), .double(0.5), .int(1)]), "d": .int(1), "n": .int(1)])
        let row = try interactionRow(runtime, ["3": .record([
            "dx": .int(-32), "dd": .double(0.2), "sp": .string("M42 9 L72 9 L72 25 L42 25 Z"), "sw": .int(30), "sh": .int(16), "sc": .string("#3390ec40"),
            "ck": check, "rp": arrow, "fo": focus, "fb": .bool(false)
        ])])
        XCTAssertEqual(row.style.id, "m3")
        let images = parts(row).filter { $0.kind == .image }.map(\.style.image)
        XCTAssertEqual(images, ["fill", "mask", "sent", "read", "reply", "toggle", "toggled"])
        let texts = parts(row).filter { $0.kind == .text }
        XCTAssertEqual(texts.map(\.style.spans), [span("t"), span("d"), span("e")])
        let rects = descendants(row, .rect)
        XCTAssertTrue(rects.contains { $0.style.width == 30 && $0.style.height == 16 })
        XCTAssertTrue(rects.contains { $0.style.height == 52 })
        var shifted = false
        row.forEachDescendant { if $0.style.offsetX == -32 { shifted = true } }
        XCTAssertTrue(shifted)
    }

    func testASelectionCheckEnteringSelectionModeSlidesInFromTheRowEdge() throws {
        let runtime = try drawnRuntime([1: bubble()])
        func checkElement(_ slide: Value) throws -> Element {
            let check: Value = .record([
                "x": .int(300), "y": .int(14), "w": .int(22), "h": .int(22),
                "u": .string("toggle"), "uw": .int(22), "uh": .int(22), "ux": .int(0), "uy": .int(0),
                "si": .string("toggled"), "sw": .int(22), "sh": .int(22), "sx": .int(0), "sy": .int(0), "s": .bool(false), "in": slide
            ])
            let row = try interactionRow(runtime, ["3": .record(["dx": .int(-32), "dd": .double(0.2), "sel": .list([]), "ck": check])])
            var found: Element?
            row.forEachDescendant { if $0.style.width == 22, $0.style.height == 22, $0.style.offsetX == 300 { found = $0 } }
            return try XCTUnwrap(found)
        }
        func slide(_ element: Element) -> [Double]? {
            var values: [Double]?
            element.forEachDescendant { if values == nil, let x = $0.style.keyframes?.values["x"] { values = x } }
            return values
        }
        let entering = try checkElement(.int(100))
        XCTAssertNil(entering.style.keyframes?.values["x"])
        XCTAssertEqual(slide(entering), [100, 0])
        XCTAssertEqual(entering.style.transition, "fade|shrink@0.01+x20")
        let settled = try checkElement(.null)
        XCTAssertEqual(slide(settled), [0, 0])
    }

    func testAListRowWithItsMenuOpenDrawsTheSelectMessageBackdropUnderItsContent() throws {
        let runtime = try drawnRuntime([1: bubble()])
        let row = try interactionRow(runtime, ["3": .record(["dx": .int(0), "dd": .int(0), "sel": .list([]), "mh": .string("#3390ec26")])])
        let rects = descendants(row, .rect)
        let backdrop = try XCTUnwrap(rects.first { $0.style.height == 52 && $0.style.background == ColorRef(.string("#3390ec26")) })
        var order: [Element] = []
        row.forEachDescendant { order.append($0) }
        let firstText = try XCTUnwrap(order.firstIndex { $0.kind == .text })
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex { $0 === backdrop }), firstText)
    }

    func testAQuoteFocusDrawsItsHighlightUnderTheBodyText() throws {
        let runtime = try drawnRuntime([1: bubble()])
        let row = try interactionRow(runtime, ["3": .record([
            "dx": .int(0), "dd": .int(0), "sel": .list([]),
            "qh": .list([.record(["i": .string("quote"), "x": .int(40), "y": .int(8), "w": .int(50), "h": .int(18)])])
        ])])
        let order = parts(row).map { $0.kind == .image ? $0.style.image : "text" }
        let quote = try XCTUnwrap(order.firstIndex(of: "quote"))
        let body = try XCTUnwrap(order.firstIndex(of: "text"))
        XCTAssertLessThan(quote, body)
        var highlight: Element?
        row.forEachDescendant { if $0.style.image == "quote" { highlight = $0 } }
        XCTAssertEqual(highlight?.style.offsetX, 40)
        XCTAssertEqual(highlight?.style.offsetY, 8)
        XCTAssertEqual(highlight?.style.opacity, 0.5)
    }

    func testAQuoteAcrossTextBlocksDrawsOneFadingHighlightPerBlock() throws {
        let runtime = try drawnRuntime([1: bubble()])
        let row = try interactionRow(runtime, ["3": .record([
            "dx": .int(0), "dd": .int(0), "sel": .list([]),
            "qh": .list([
                .record(["i": .string("quote-a"), "x": .int(40), "y": .int(8), "w": .int(120), "h": .int(18)]),
                .record(["i": .string("quote-b"), "x": .int(52), "y": .int(64), "w": .int(80), "h": .int(36)])
            ])
        ])])
        var highlights: [String: Element] = [:]
        row.forEachDescendant { if $0.kind == .image, $0.style.image.hasPrefix("quote") { highlights[$0.style.image] = $0 } }
        XCTAssertEqual(Set(highlights.keys), ["quote-a", "quote-b"])
        let second = try XCTUnwrap(highlights["quote-b"])
        XCTAssertEqual(second.style.offsetX, 52)
        XCTAssertEqual(second.style.offsetY, 64)
        XCTAssertEqual(second.style.width, 80)
        XCTAssertEqual(second.style.height, 36)
        for highlight in highlights.values {
            XCTAssertEqual(highlight.style.opacity, 0.5)
            XCTAssertEqual(highlight.style.transition, "fade|fade", "the quote fades in and fades out")
            XCTAssertEqual(highlight.style.animation, 0.2, accuracy: 0.0001)
        }
    }

    func testASucceededReplyArrowSwapsTheProgressRingForTheSuccessShapes() throws {
        let runtime = try drawnRuntime([1: bubble()])
        let arrow: Value = .record([
            "x": .int(280), "y": .int(9), "dd": .int(0), "sf": .string("#00000099"), "c": .string("#000000ff"),
            "sp": .int(1), "p": .int(1), "fp": .int(1), "s": .double(1.05), "o": .int(1), "co": .int(1),
            "ok": .bool(true), "out": .bool(false),
            "ra": .string("M0 0 L0 0 M73 73 L73 73 M36.5 18 C40 18 55 33 55 36.5 Z"), "rao": .double(0.6),
            "fa": .string("M0 0 L0 0 M73 73 L73 73 M36.5 20 C40 20 53 33 53 36.5 Z"),
            "i": .string("reply"), "iw": .int(16), "ih": .int(16), "ix": .double(8.5), "iy": .double(8.5)
        ])
        let row = try interactionRow(runtime, ["3": .record(["dx": .int(-40), "dd": .int(0), "sel": .list([]), "rp": arrow])])
        var rings: [Element] = []
        row.forEachDescendant { if $0.style.width == 73 && $0.style.height == 73 { rings.append($0) } }
        XCTAssertEqual(rings.count, 2)
        XCTAssertEqual(rings.map(\.style.offsetX), [-20, -20])
        XCTAssertTrue(rings.contains { $0.style.opacity == 0.6 })
    }

    func testVoiceOverFieldsTurnTheDrawnRowIntoOneLabelledGroup() throws {
        let runtime = try drawnRuntime([1: bubble()])
        let row = try interactionRow(runtime, ["3": .record([
            "dx": .int(0), "dd": .int(0), "sel": .list([]),
            "al": .string("Alice, Hello"), "av": .string("12:00"), "ah": .string("help"), "aa": .list([.string("Reply"), .string("Open Message Menu")])
        ])])
        XCTAssertEqual(row.style.accessibilityLabel, "Alice, Hello")
        XCTAssertEqual(row.style.accessibilityRole, "group")
        XCTAssertNotNil(row.style.onMenu)
        XCTAssertEqual(row.style.accessibilityActions, ["Reply", "Open Message Menu"])
    }

    private func offsets(_ row: Element) -> [Double] {
        var result: [Double] = []
        row.forEachDescendant { result.append(Double($0.style.offsetX)) }
        return result
    }

    func testARealizedRowFollowsInteractionChangesInPlace() throws {
        let runtime = try drawnRuntime([1: bubble()])
        let row = try interactionRow(runtime, [:])
        XCTAssertFalse(offsets(row).contains(-32))
        runtime.set("ix", .record(LoomRecord(["3": .record(["dx": .int(-32), "dd": .double(0.2), "sel": .list([])])])))
        _ = runtime.flush()
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        let again = try XCTUnwrap(runtime.realize(list, row: 0))
        var tagged: Element?
        again.forEachDescendant { if $0.style.id == "m3" { tagged = $0 } }
        let current = try XCTUnwrap(tagged)
        XCTAssertTrue(current === row)
        XCTAssertTrue(offsets(current).contains(-32))
        runtime.set("ix", .record(LoomRecord([String: Value]())))
        _ = runtime.flush()
        XCTAssertFalse(offsets(current).contains(-32))
    }
}

extension ChatHistoryDrawnFlowTests {
    func testKeyframedChromeAvatarKeepsItsFrameAndOffsetOnARenderedElement() throws {
        let keys: Value = .record([
            "ax": .double(0.5), "ay": .double(0.5), "b": .list([]), "bd": .double(0.2), "c": .string("linear"), "d": .double(0.45), "delay": .double(0),
            "m": .list([]), "md": .double(0.2), "ms": .double(0), "mt": .list([]), "o": .list([.double(0), .double(1)]), "ob": .double(0),
            "oc": .string("linear"), "od": .double(0.2), "ot": .list([.double(0), .double(1)]), "rep": .bool(false), "s": .list([.double(0.4), .double(1)]),
            "since": .double(0), "t": .list([.double(0), .double(1)]), "x": .list([]), "y": .list([])
        ])
        guard case var .record(bubble) = chromeBubble(), case var .record(chrome)? = bubble["chrome"] else { return XCTFail("chrome payload") }
        chrome["av"] = .list([.record(["n": .string("peer:7"), "x": .int(40), "y": .int(4), "w": .int(18), "h": .int(18), "bw": .double(1.5),
                                       "bc": .string("#ffffffff"), "kf": keys])])
        bubble["chrome"] = .record(chrome)
        let runtime = try drawnRuntime([1: .record(bubble)])
        let drawn = try XCTUnwrap(taggedRows(runtime, [row(3, 70)]).first)
        var avatar: Element?
        drawn.forEachDescendant { element in
            if element.kind == .image, element.style.image == "peer:7" { avatar = element }
            guard element.kind.isTransparent else { return }
            XCTAssertEqual(element.style.offsetX, 0)
            XCTAssertEqual(element.style.offsetY, 0)
            XCTAssertNil(element.style.width)
        }
        let image = try XCTUnwrap(avatar)
        XCTAssertEqual(image.style.borderWidth, 1.5)
        var placed: Element? = image.parent
        while let node = placed, node.style.offsetX == 0, node.style.offsetY == 0 { placed = node.parent }
        let wrapper = try XCTUnwrap(placed)
        XCTAssertFalse(wrapper.kind.isTransparent)
        XCTAssertEqual(wrapper.style.offsetX, 40)
        XCTAssertEqual(wrapper.style.offsetY, 4)
        XCTAssertEqual(wrapper.style.width, 18)
        XCTAssertEqual(wrapper.style.height, 18)
    }
}

extension ChatHistoryDrawnFlowTests {
    private static let editMorph: Value = .record(["duration": .double(0.2), "curve": .string("easeOut")])

    private func editedBubble(direct: Bool) -> Value {
        guard case var .record(bubble) = chromeBubble() else { return .null }
        bubble["direct"] = .bool(direct)
        bubble["edit"] = span("e")
        bubble["ex"] = .int(61)
        bubble["ey"] = .int(28)
        bubble["state"] = .string("sent")
        bubble["sx"] = .int(114)
        bubble["sy"] = .int(30)
        bubble["sw"] = .int(9)
        bubble["sh"] = .int(7)
        bubble["boxes"] = .list([.record(["c": .string("#3390ec33"), "x": .int(40), "y": .int(20), "w": .int(90), "h": .int(16), "r": .int(4),
                                          "bi": .null, "bx": .int(0), "by": .int(0), "bw": .int(0), "bh": .int(0)])])
        bubble["parts"] = .list([.record(["s": span("p1"), "x": .int(42), "y": .int(22), "f": .null])])
        bubble["marks"] = .list([.record(["n": .string("quoteMark"), "x": .int(120), "y": .int(22), "w": .int(8), "h": .int(8)])])
        return .record(bubble)
    }

    private func editRow(_ revision: Int, morph: Bool) -> Value {
        .record(["h": .double(70), "ins": .int(0), "k": .int(3), "r": .int(revision), "upd": morph ? Self.editMorph : .null])
    }

    private func morphTargets(_ row: Element) -> [String: Element] {
        var found: [String: Element] = [:]
        row.forEachDescendant { element in
            switch element.kind {
            case .image:
                let name = element.style.image
                if ["fill", "mask", "quoteMark", "sent", "peer:7", "failed"].contains(name), found[name] == nil { found[name] = element }
            case .text:
                for part in ["t", "d", "e", "p1", "cc0"] where element.style.spans == span(part) { found[part] = element }
            case .rect:
                if element.style.background == ColorRef(.string("#3390ec33")) { found["box"] = element }
                if element.style.background == ColorRef(.string("#00000026")) { found["chromeBox"] = element }
            default:
                break
            }
        }
        return found
    }

    func testAnEditedRowMorphsItsBubbleTextTimeMarksAndChromeForThatUpdateOnlyLikeTheLegacyUpdateTransition() throws {
        let runtime = try drawnRuntime([1: editedBubble(direct: true), 2: editedBubble(direct: true), 3: editedBubble(direct: true)])
        let resting = try XCTUnwrap(taggedRows(runtime, [editRow(1, morph: false)]).first)
        let restingTargets = morphTargets(resting)
        for (name, element) in restingTargets where name != "sent" {
            XCTAssertEqual(element.style.animation, 0, name)
            XCTAssertNil(element.style.animationCurve, name)
        }

        let edited = try XCTUnwrap(taggedRows(runtime, [editRow(2, morph: true)]).first)
        XCTAssertTrue(edited === resting)
        let targets = morphTargets(edited)
        for name in ["fill", "quoteMark", "sent", "peer:7", "failed", "t", "d", "e", "p1", "cc0", "box", "chromeBox"] {
            let element = try XCTUnwrap(targets[name], name)
            XCTAssertTrue(element === restingTargets[name], "\(name) must update in place to animate")
            XCTAssertEqual(element.style.animation, 0.2, accuracy: 0.0001, name)
            XCTAssertEqual(element.style.animationCurve?.kind, .timing("easeOut"), name)
        }
        let fill = try XCTUnwrap(targets["fill"])
        XCTAssertEqual(fill.style.mask, .record(["image": .string("mask"), "slice": .string("slice 16 21 15 16"), "assetScale": .double(2), "flipOwner": .bool(true)]))

        let settled = try XCTUnwrap(taggedRows(runtime, [editRow(3, morph: false)]).first)
        XCTAssertTrue(settled === resting)
        for (name, element) in morphTargets(settled) where name != "sent" {
            XCTAssertEqual(element.style.animation, 0, name)
            XCTAssertNil(element.style.animationCurve, name)
        }
    }

    func testAMaskedBackdropMorphsItsFillItsContainerAndItsMaskTogether() throws {
        let runtime = try drawnRuntime([1: editedBubble(direct: false)])
        let edited = try XCTUnwrap(taggedRows(runtime, [editRow(1, morph: true)]).first)
        let targets = morphTargets(edited)
        let fill = try XCTUnwrap(targets["fill"])
        let mask = try XCTUnwrap(targets["mask"])
        var container: Element? = fill.parent
        while let node = container, node.style.mask != .string("content") { container = node.parent }
        let owner = try XCTUnwrap(container)
        for element in [fill, mask, owner] {
            XCTAssertEqual(element.style.animation, 0.2, accuracy: 0.0001)
            XCTAssertEqual(element.style.animationCurve?.kind, .timing("easeOut"))
        }
    }
}
