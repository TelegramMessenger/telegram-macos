import AppKit
import CoreText
import InlineStickerLayer
import XCTest
import ChatHistoryModel
import ColorPalette
import LoomCore
import LoomUI
import Postbox
import TelegramTheme
import HostedRows
import LoomAppKit; import Colors; import FoundationUtils
import InputView
@testable import ChatDrawnRows
@testable import ChatUI
import LoomCompiler

final class ChatLoomTextBubbleTests: XCTestCase {
    private final class ScaleWindow: NSWindow {
        var scale: CGFloat = 1
        override var backingScaleFactor: CGFloat { scale }
    }
    private final class HostedProbe: LoomNativeControl {
        let view = NSView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }
    private final class LinkValue: NSObject {}

    override func setUp() { super.setUp(); UITestBootstrap.install() }

    private func text(_ string: String, width: CGFloat = 200, extra: [NSAttributedString.Key: Any] = [:]) -> TelegramTextLayout {
        var attrs: [NSAttributedString.Key: Any] = [.font: LoomFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black]
        attrs.merge(extra) { _, added in added }
        return TelegramTextLayout(NSAttributedString(string: string, attributes: attrs), width: width)
    }

    private func image(color: CGFloat = 1) throws -> CGImage { try makeChatTestImage(CGSize(width: 64, height: 64), gray: color) }

    private func bubble(_ layout: TelegramTextLayout, mask: CGImage, edited: Bool = true, x: CGFloat = 20, fill: CGImage? = nil) -> ChatLoomTextBubble {
        let time = text("14:30"), edit = text("edited")
        return ChatLoomTextBubble(
            backdrop: ChatLoomBubbleBackdrop(frame: CGRect(x: x, y: 3, width: 130, height: 48), fill: fill ?? mask, mask: mask, slice: "slice 12 13 12 12", assetScale: 1),
            body: .init(layout, drawingSize: layout.layoutSize, origin: CGPoint(x: x + 8, y: 8)),
            time: .init(time, drawingSize: time.layoutSize, origin: CGPoint(x: x + 82, y: 31)),
            edit: edited ? .init(edit, drawingSize: edit.layoutSize, origin: CGPoint(x: x + 43, y: 31)) : nil, state: nil, read: nil
        )
    }

    private func drawnDocument() throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        return try Document(data: try LoomScreenBuild.binary(at: packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn.loomb"), profile: .telegram), limits: .bundled)
    }

    private func boundView(_ document: Document, scope: ChatLoomDrawnRows, theme: LoomTheme, frame: CGRect,
                           began: ((LoomLazyRowLifetime) -> Void)? = nil, candidate: @escaping (Int) -> ChatLoomDrawnRows.Candidate) throws -> LoomView {
        var context = LoomUIContext(theme: theme, localize: { $0 })
        context.libraries = context.libraries.merged(with: LoomLibraries.rowData(scope))
        let view = LoomView(document: document, context: context, initialState: ["rows": .list([])], frame: frame, trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: scope.registry)
        try bind(view, scope: scope, palette: theme.identity, began: began, candidate: candidate)
        view.startSources()
        return view
    }

    private func bind(_ view: LoomView, scope: ChatLoomDrawnRows, palette: Int,
                      began: ((LoomLazyRowLifetime) -> Void)? = nil, candidate: @escaping (Int) -> ChatLoomDrawnRows.Candidate) throws {
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertTrue(view.bindLazyRowResources(to: list, prepare: { lifetime, value in
            guard let row = LoomTableRow.identity(value), lifetime.key == .int(row.key) else { return XCTFail("Bad row") }
            began?(lifetime)
            scope.begin(lifetime, key: row.key, revision: row.revision, palette: palette, candidate: candidate(row.key))
        }, retire: { scope.end($0) }))
    }

    private func publish(_ rows: [(key: Int, revision: Int)], in view: LoomView) {
        view.runtime.set("rows", .list(rows.map { .record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(60), .int(0), .int($0.key), .int($0.revision), .null])) }))
        view.updateNow()
    }

    private func observedCost(_ candidate: ChatLoomTextBubble, palette: Int) throws -> Int {
        let scope = ChatLoomDrawnRows(textOffset: 0)
        scope.begin(NSObject(), key: 1, revision: 1, palette: palette, candidate: .bubble(candidate))
        return try XCTUnwrap(scope.registration(for: 1)).cost
    }

    private func assertRegisteredPaint(_ row: ChatLoomTextBubble.Registered, key: Int, expectedText: String, in view: LoomView) throws {
        let reg = try XCTUnwrap(row.registrations.first)
        var body: Element?
        try XCTUnwrap(view.element(id: "m\(key)")).forEachDescendant { part in
            if part.kind == .text, case let .list(spans) = part.style.spans, case let .record(span) = spans.first,
               span["host"]?.asString == reg.id, span["gen"]?.asInt == Int(exactly: reg.gen), span["text"]?.asString == expectedText { body = part }
        }
        let el = try XCTUnwrap(body), layer = try XCTUnwrap(el.renderObject as? CALayer), root = try XCTUnwrap(view.layer)
        let bounds = layer.bounds.insetBy(dx: -2, dy: -3).integral, scale = max(1, layer.contentsScale)
        let w = Int(ceil(bounds.width * scale)), h = Int(ceil(bounds.height * scale))
        let bmp = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bmp.translateBy(x: 0, y: CGFloat(h)); bmp.scaleBy(x: scale, y: -scale); bmp.translateBy(x: -bounds.minX, y: -bounds.minY); layer.render(in: bmp)
        let data = try XCTUnwrap(bmp.makeImage()?.dataProvider?.data as Data?)
        var hasInk = false
        for y in 0 ..< Int(ceil(bounds.height * scale - 0.5)) where !hasInk {
            for x in 0 ..< Int(ceil(bounds.width * scale - 0.5)) where data[y * bmp.bytesPerRow + x * 4 + 3] > 2 { hasInk = true; break }
        }
        XCTAssertTrue(hasInk && !layer.convert(layer.bounds, to: root).intersection(view.bounds).isEmpty)
        let frame = try XCTUnwrap(view.window).convertToScreen(view.convert(view.rect(of: el).intersection(view.bounds), to: nil))
        let labels = (view.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement).flatMap { $0.accessibilityRole() == .staticText && $0.accessibilityFrame() == frame ? $0.accessibilityLabel() : nil } }
        XCTAssertTrue(labels.contains(expectedText))
    }

    func testPublicationStagesReplacementLateEndAndSpeculativeLookup() throws {
        let palette = LoomTheme.light.identity, mask = try image()
        let originalLayout = text("Original body"), sameSizeLayout = text("Original body")
        XCTAssertEqual(sameSizeLayout.layoutSize, originalLayout.layoutSize)

        for measures in [false, true] {
            let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: measures)), token = NSObject()
            scope.begin(token, key: 7, revision: 1, palette: palette, candidate: .bubble(bubble(originalLayout, mask: mask)))
            let prev = try XCTUnwrap(scope.registration(for: 7))
            let prevCount = scope.registry.count, prevCost = scope.registry.cost
            scope.stage([(7, 2)], palette: palette) { _ in .bubble(self.bubble(sameSizeLayout, mask: mask, edited: false, x: 35)) }
            let next = try XCTUnwrap(scope.registration(for: 7))
            XCTAssertTrue(prev.value != next.value && scope.token(for: 7) == ObjectIdentifier(token) && prev.isValid(in: scope.registry, palette: palette) && next.isValid(in: scope.registry, palette: palette))
            XCTAssertTrue(scope.presentation(key: 7, revision: 1) == prev.value && scope.presentation(key: 7, revision: 2) == next.value)
            XCTAssertTrue(Set(prev.registrations.map(\.gen)).isDisjoint(with: next.registrations.map(\.gen)) && next.registrations.count == 2)
            guard case let .record(record) = next.value, case let .list(spans) = record["text"], case let .record(span) = spans.first else { return XCTFail("Missing span") }
            XCTAssertTrue(record["x"] == .double(35) && record["edit"] == nil && span["host"]?.asString == next.registrations[0].id)
            if measures {
                XCTAssertTrue(scope.starts == [7: 1] && scope.attempts == [7: 2] && scope.stagedAttempts == 1 && scope.admissions == 2 && scope.peakCount == prevCount + 2)
            }
            scope.finishPublication(previousCount: prevCount, previousCost: prevCost)
            XCTAssertTrue(scope.presentation(key: 7, revision: 1) == .null && prev.registrations.allSatisfy { scope.registry.entry($0.id) == nil })
            scope.end(token)
            XCTAssertTrue(scope.registry.count == 0 && scope.registry.cost == 0 && scope.retiredIDs == (measures ? 5 : 0))
            if !measures { XCTAssertTrue(scope.starts.isEmpty && scope.attempts.isEmpty && scope.admissions == 0) }
        }

        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let candidate = bubble(text("Same row"), mask: mask), first = NSObject(), second = NSObject()
        scope.begin(first, key: 1, revision: 7, palette: palette, candidate: .bubble(candidate))
        let old = try XCTUnwrap(scope.registration(for: 1))
        scope.stage([(1, nil)], palette: palette) { _ in XCTFail("Removed row must not prepare"); return .hosted }
        scope.finishPublication(previousCount: scope.registry.count, previousCost: scope.registry.cost)
        XCTAssertTrue(scope.presentation(key: 1, revision: 7) == .null && old.isValid(in: scope.registry, palette: palette))
        scope.begin(second, key: 1, revision: 7, palette: palette, candidate: .bubble(candidate))
        let new = try XCTUnwrap(scope.registration(for: 1))
        XCTAssertTrue(scope.token(for: 1) == ObjectIdentifier(second) && Set(new.registrations.map(\.id)).isDisjoint(with: old.registrations.map(\.id)))
        scope.end(first); scope.end(first)
        XCTAssertTrue(scope.presentation(key: 1, revision: 7) == new.value && new.isValid(in: scope.registry, palette: palette) && old.registrations.allSatisfy { scope.registry.entry($0.id) == nil })
        let libs = LoomLibraries.rowData(scope)
        XCTAssertTrue(libs.callPure("app.rowData", [.int(1), .int(7)]) == new.value && libs.callPure("app.rowData", [.int(1), .int(3)]) == .null)
        let returned = expectation(description: "speculative lookup")
        DispatchQueue.global().async { XCTAssertEqual(libs.callPure("app.rowData", [.int(1), .int(7)]), .null); returned.fulfill() }
        wait(for: [returned], timeout: 2)
        scope.end(second)
        XCTAssertTrue(scope.registry.count == 0 && scope.retiredIDs == old.registrations.count + new.registrations.count)
    }

    func testIdleEvictionDocumentReplacementAndPublishedRowStaging() throws {
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let candidate = bubble(text("A realized row"), mask: try image()), document = try drawnDocument()
        var theme = LoomTheme.light; theme.images = { [weak images = scope.images] in images?.image($0) }
        let key = 35
        var lifetimes: [LoomLazyRowLifetime] = []
        let observe: (LoomLazyRowLifetime) -> Void = { if $0.key == .int(key) { lifetimes.append($0) } }
        let view = try boundView(document, scope: scope, theme: theme, frame: CGRect(x: 0, y: 0, width: 240, height: 180), began: observe) { _ in .bubble(candidate) }
        view.lazyMargin = 0; view.lazyRefill = 0; view.lazyKeep = 1
        publish((1 ... 120).map { ($0, 1) }, in: view)
        let lazy = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertNil(scope.token(for: key))
        XCTAssertNotNil(view.runtime.realize(lazy, row: key - 1))
        let old = try XCTUnwrap(scope.registration(for: key)), oldToken = try XCTUnwrap(scope.token(for: key))
        view.updateNow()
        let deadline = Date().addingTimeInterval(2)
        while scope.token(for: key) != nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(scope.token(for: key) == nil && old.registrations.allSatisfy { scope.registry.entry($0.id) == nil })

        XCTAssertTrue(view.reveal(id: "m\(key)", animated: false, flash: false))
        let next = try XCTUnwrap(scope.registration(for: key)), newToken = try XCTUnwrap(scope.token(for: key))
        XCTAssertTrue(newToken != oldToken && scope.starts[key] == 2 && Set(old.registrations.map(\.id)).isDisjoint(with: next.registrations.map(\.id)))
        let viewRow = try XCTUnwrap(view.element(id: "m\(key)"))
        let prevIDs = scope.registered.values.flatMap { $0.registrations.map(\.id) }, retired = scope.retiredIDs
        var replacement = document; replacement.title = "Replacement"
        var ctx = LoomUIContext(theme: theme, localize: { $0 }); ctx.libraries = ctx.libraries.merged(with: LoomLibraries.rowData(scope))
        var rebound = false
        view.update(context: ctx, document: replacement, bindLazyRowResources: { newView in
            XCTAssertTrue(newView === view && scope.registry.count == 0 && scope.retiredIDs == retired + prevIDs.count && viewRow.renderObject == nil)
            XCTAssertTrue(prevIDs.allSatisfy { scope.registry.entry($0) == nil })
            do { try self.bind(newView, scope: scope, palette: theme.identity, began: observe) { _ in .bubble(candidate) }; rebound = true }
            catch { XCTFail("Rebind failed: \(error)") }
        })
        XCTAssertTrue(rebound && view.reveal(id: "m\(key)", animated: false, flash: false))
        XCTAssertTrue(scope.token(for: key) != newToken && Set(lifetimes).count == lifetimes.count && lifetimes.count >= 3)

        let owner = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(measures: true))
        var listCtx = LoomUIContext(theme: .light, localize: { $0 }); listCtx.libraries = listCtx.libraries.merged(with: LoomLibraries.rowData(owner))
        let listView = LoomView(document: document, context: listCtx, initialState: ["rows": .list([])], frame: CGRect(x: 0, y: 0, width: 320, height: 120), trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: owner.registry)
        let list = ChatLoomHistoryList(attaching: listView, presentation: TelegramTheme.theme, owner: owner, context: nil)
        XCTAssertTrue(list.bindAttached()); listView.startSources()
        let base = owner.rowItem
        var leased: [(key: Int, item: HostedRowItem?)] = []
        owner.rowItem = { let item = base?($0); leased.append(($0, item)); return item }
        let peerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: ._internalFromInt64Value(1))
        let entry = ChatHistoryEntry.UnreadEntry(MessageIndex(id: MessageId(peerId: peerId, namespace: 0, id: 10), timestamp: 100), .bubble, TelegramTheme.theme, .init(nil, .init()))
        let item1 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: TelegramTheme.theme, text: "Unread 1"))
        let item2 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: TelegramTheme.theme, text: "Unread 2"))
        let item3 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: TelegramTheme.theme, text: "Unread 3"))
        let inserted = HostedRowItem(NSMakeSize(320, 32), stableId: AnyHashable("inserted"))
        let width = ChatLoomHistoryList.DrawnWidth(points: 320, epoch: 1, isSettled: true)
        list.set(newestFirst: [item1], animated: false, drawnWidth: width)
        let k = list.key(for: item1)
        XCTAssertTrue(owner.token(for: k) != nil && leased.last?.item === item1)
        leased.removeAll(); list.set(newestFirst: [item2], animated: false, drawnWidth: width)
        XCTAssertTrue(owner.stagedAttempts == 1 && !leased.isEmpty && leased.allSatisfy { $0.key == k && $0.item === item2 })
        leased.removeAll(); list.set(newestFirst: [inserted, item3], animated: false, drawnWidth: width)
        XCTAssertTrue(owner.stagedAttempts == 2 && leased.filter { $0.key == k }.allSatisfy { $0.item === item3 })
        list.set(newestFirst: [inserted], animated: false, drawnWidth: width)
        XCTAssertNil(owner.token(for: k))
    }

    func testCountByteImageBudgetsLimitsAndDuplicateBeginRollbacks() throws {
        for limit in [-3, 0, 1, Int.max] {
            let s = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: limit, costLimit: limit))
            XCTAssertEqual(s.committedEntryLimit, limit == Int.max ? ChatLoomDrawnRows.entryLimit / 2 : 0)
            XCTAssertEqual(s.committedCostLimit, limit == Int.max ? ChatLoomDrawnRows.costLimit / 2 : 0)
        }
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: 9, measures: true))
        let mask = try image()
        let stable = bubble(text("Stable"), mask: mask, edited: false)
        let initial = bubble(text("Original"), mask: mask, edited: false)
        let replacement = bubble(text("Replacement"), mask: mask, edited: false)
        let rejected = bubble(text("Rejected"), mask: try image(color: 0.5))
        var theme = LoomTheme.light; theme.images = { [weak images = scope.images] in images?.image($0) }
        let palette = theme.identity
        let view = try boundView(drawnDocument(), scope: scope, theme: theme, frame: CGRect(x: 0, y: 0, width: 240, height: 240)) { $0 == 1 ? .bubble(stable) : ($0 == 2 ? .bubble(initial) : .hosted) }
        let control = HostedProbe(); view.media = { element, _ in element.style.image == "chathistory:3" ? control : nil }
        let window = ScaleWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false; window.contentView = view; defer { window.close() }
        view.structuralAnimation = 0
        publish([(1, 1), (2, 1), (3, 1)], in: view)
        let unaffected = try XCTUnwrap(scope.registration(for: 1)), token = scope.token(for: 2)
        var previous = try XCTUnwrap(scope.registration(for: 2)), prevCandidate = initial
        for revision in 2 ... 5 {
            let cost = scope.registry.cost, nextCandidate = revision.isMultiple(of: 2) ? replacement : initial
            scope.stage([(3, revision), (2, revision)], palette: palette) { .bubble($0 == 3 ? rejected : nextCandidate) }
            let next = try XCTUnwrap(scope.registration(for: 2))
            XCTAssertTrue(scope.token(for: 2) == token && scope.registry.count == 6 && scope.images.count == 1)
            try assertRegisteredPaint(previous, key: 2, expectedText: prevCandidate.body.layout.attributedString.string, in: view)
            publish([(1, 1), (2, revision), (3, revision)], in: view); CATransaction.flush()
            try assertRegisteredPaint(unaffected, key: 1, expectedText: "Stable", in: view)
            try assertRegisteredPaint(next, key: 2, expectedText: nextCandidate.body.layout.attributedString.string, in: view)
            XCTAssertTrue(view.element(id: "m3")?.kind == .media && control.view.window === window && !control.view.isHiddenOrHasHiddenAncestor)
            scope.finishPublication(previousCount: 4, previousCost: cost)
            XCTAssertTrue(previous.registrations.allSatisfy { scope.registry.entry($0.id) == nil } && scope.registry.count == scope.committedEntryLimit)
            previous = next; prevCandidate = nextCandidate
        }
        XCTAssertTrue(scope.textRejects == 4 && scope.generationRejects == 0 && scope.imageRejects == 0)
        publish([(1, 1), (3, 5)], in: view); publish([(1, 1), (2, 5), (3, 5)], in: view)
        XCTAssertTrue(scope.starts[2] == 2 && scope.registration(for: 2)?.registrations.first?.id != previous.registrations.first?.id)

        let first = bubble(text("AAAAAA"), mask: mask, edited: false), second = bubble(text("BBBBBB"), mask: mask, edited: false)
        let costly = bubble(text("CCCCCCCCCC"), mask: mask, fill: try image(color: 0.5))
        let committed = try observedCost(stable, palette: palette) + observedCost(second, palette: palette)
        let rejectedCost = try observedCost(costly, palette: palette)
        let byteScope = ChatLoomDrawnRows(textOffset: 0, options: .init(costLimit: 2 * committed + 1, imageLimit: 2, measures: true))
        let o1 = NSObject(), o2 = NSObject(), o3 = NSObject()
        byteScope.begin(o1, key: 1, revision: 1, palette: palette, candidate: .bubble(stable))
        byteScope.begin(o2, key: 2, revision: 1, palette: palette, candidate: .bubble(first))
        byteScope.begin(o3, key: 3, revision: 1, palette: palette, candidate: .hosted)
        byteScope.stage([(3, 2), (2, 2)], palette: palette) { .bubble($0 == 3 ? costly : second) }
        XCTAssertTrue(byteScope.registration(for: 3) == nil && byteScope.textRejects == 1 && byteScope.images.count == 1 && byteScope.peakCount == 7 && byteScope.peakCost == committed + rejectedCost)
        byteScope.finishPublication(previousCount: 4, previousCost: committed)
        byteScope.end(o2); byteScope.end(o1)
        byteScope.stage([(3, 3)], palette: palette) { _ in .bubble(costly) }
        byteScope.finishPublication(previousCount: 0, previousCost: 0)
        XCTAssertTrue(byteScope.images.count == 2 && byteScope.registry.cost == rejectedCost)

        let dupScope = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: 9, measures: true))
        let d1 = NSObject(), d2 = NSObject(), d3 = NSObject()
        dupScope.begin(d1, key: 1, revision: 1, palette: palette, candidate: .bubble(stable))
        dupScope.begin(d2, key: 2, revision: 1, palette: palette, candidate: .bubble(costly))
        dupScope.begin(d2, key: 2, revision: 1, palette: palette, candidate: .bubble(stable))
        dupScope.begin(d3, key: 3, revision: 1, palette: palette, candidate: .bubble(stable))
        XCTAssertTrue(Set(dupScope.registered.keys) == [1, 3] && dupScope.attempts == [1: 1, 2: 1, 3: 1] && dupScope.textRejects == 1)
        [d1, d2, d3].forEach(dupScope.end)

        let other = bubble(text("replacement"), mask: try image(color: 0.5), fill: try image(color: 0.25))
        let imgScope = ChatLoomDrawnRows(textOffset: 0, options: .init(imageLimit: 2, measures: true))
        let i1 = NSObject(), i2 = NSObject()
        imgScope.begin(i1, key: 1, revision: 1, palette: palette, candidate: .bubble(bubble(text("body"), mask: mask)))
        let live = try XCTUnwrap(imgScope.registration(for: 1)), liveCount = imgScope.registry.count, liveCost = imgScope.registry.cost
        imgScope.begin(i2, key: 2, revision: 1, palette: palette, candidate: .bubble(other))
        let otherCost = try observedCost(other, palette: palette)
        XCTAssertTrue(imgScope.imageRejects == 1 && imgScope.images.count == 1 && imgScope.registry.count == liveCount && imgScope.peakCost == liveCost + otherCost && live.isValid(in: imgScope.registry, palette: palette))
        withExtendedLifetime((i1, i2)) {}
    }

    func testTranslationFadesUnmatchedQuoteAtItsOwnFrame() throws {
        let mask = try image(), quoteText = "Fields of Silence\nIsle of Prayer"
        func original(opening: String?, width: CGFloat) -> ChatLoomTextBubble {
            let quote = TextViewBlockQuoteData(id: 1, colors: .init(main: NSColor.red.cgColor, secondary: nil, tertiary: nil))
            let layouts = (opening.map { [text($0)] } ?? []) + [text(quoteText, width: width, extra: [TextInputAttributes.quote: quote]), text("Closing remarks")]
            let whole = NSMutableAttributedString()
            for layout in layouts {
                if whole.length > 0 { whole.append(NSAttributedString(string: "\n", attributes: layout.attributedString.attributes(at: 0, effectiveRange: nil).filter { $0.key != TextInputAttributes.quote })) }
                whole.append(layout.attributedString)
            }
            let folded = ChatLoomFoldedText(string: whole, revealed: [], interactions: TextViewInteractions(), strokeLinks: false, spoilerColor: nil, mayItems: true, selectText: PlatformColor(0x0000ff), width: width)
            let parts = folded.blocks.map { ChatLoomTextBubble.Text($0.text, drawingSize: $0.text.layoutSize, origin: CGPoint(x: 28, y: 8 + $0.y), fold: $0.fold) }
            var result = ChatLoomTextBubble(backdrop: bubble(layouts[0], mask: mask, edited: false).backdrop, body: parts[0], time: nil, edit: nil, state: nil, read: nil)
            result.extras.parts = parts.dropFirst().enumerated().map { .init(suffix: "t\($0 + 1)", text: $1) }
            result.families = .richText
            return result
        }
        let source = original(opening: "Opening remarks", width: 200), translatedText = "Introduction\n\(quoteText)\nConclusion"
        var translation = bubble(text(translatedText), mask: mask, edited: false)
        let footer = text("Link preview")
        translation.extras.parts = [.init(suffix: "preview", text: .init(footer, drawingSize: footer.layoutSize, origin: CGPoint(x: 28, y: 104)))]

        let scope = ChatLoomDrawnRows(textOffset: 0)
        var theme = LoomTheme.light; theme.images = { [weak images = scope.images] in images?.image($0) }
        let view = try boundView(drawnDocument(), scope: scope, theme: theme, frame: CGRect(x: 0, y: 0, width: 260, height: 160)) { _ in .bubble(source) }
        view.structuralAnimation = 0
        func step(_ rev: Int, _ next: ChatLoomTextBubble, morph: Bool) {
            let count = scope.registry.count, cost = scope.registry.cost
            if rev > 1 { scope.stage([(1, rev)], palette: theme.identity) { _ in .bubble(next) } }
            view.runtime.set("rows", .list([.record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(160), .int(0), .int(1), .int(rev), morph ? .bool(true) : .null]))]))
            view.updateNow(); scope.finishPublication(previousCount: count, previousCost: cost)
        }
        func element(_ expected: String) -> Element? {
            var found: Element?
            view.element(id: "m1")?.forEachDescendant { if $0.kind == .text, case let .record(s) = $0.style.spans.asList?.first, s["text"]?.asString == expected { found = $0 } }
            return found
        }
        let posAnims: (CALayer) -> [String] = { layer in (layer.animationKeys() ?? []).filter { (layer.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath?.hasPrefix("position") == true } }

        step(1, source, morph: false)
        let initial = try XCTUnwrap(element(quoteText)), initialLayer = try XCTUnwrap(initial.renderObject as? CALayer), finalFrame = initialLayer.frame, quoteID = initial.style.id
        step(2, translation, morph: true)
        XCTAssertTrue(element(quoteText) == nil && initialLayer.frame == finalFrame && posAnims(initialLayer).isEmpty && (initialLayer.animation(forKey: "retire") as? CAPropertyAnimation)?.keyPath == "opacity")
        let plain = try XCTUnwrap(element(translatedText)?.renderObject as? CALayer), preview = try XCTUnwrap(element("Link preview")?.renderObject as? CALayer)
        XCTAssertEqual((plain.animation(forKey: "appear") as? CAPropertyAnimation)?.keyPath, "opacity")
        step(3, source, morph: true)
        let restored = try XCTUnwrap(element(quoteText)), restoredLayer = try XCTUnwrap(restored.renderObject as? CALayer)
        XCTAssertTrue(restored.style.id == quoteID && restoredLayer !== preview && restoredLayer.frame == finalFrame && posAnims(restoredLayer).isEmpty && (restoredLayer.animation(forKey: "appear") as? CAPropertyAnimation)?.keyPath == "opacity")
        step(4, original(opening: nil, width: 110), morph: true)
        XCTAssertTrue(try XCTUnwrap(element(quoteText)).renderObject === restoredLayer && restoredLayer.frame.minY < finalFrame.minY && !posAnims(restoredLayer).isEmpty)
    }

    func testRowSignalsFamiliesExtrasLinksListBackdropAndGating() throws {
        let hosted = Value.record(LoomRecord(shape: LoomTableRow.hostedShape, values: [.double(35.5), .int(1)]))
        let settled = Value.record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(44), .int(0), .int(3), .int(9), .null]))
        let inserted = Value.record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(44), .int(9), .int(3), .int(9), .null]))
        let morphing = Value.record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(44), .int(0), .int(3), .int(9), .bool(true)]))
        XCTAssertTrue(LoomTableRow.hostedHeight(hosted) == 35.5 && LoomTableRow.hostedHeight(settled) == nil && LoomTableRow.height(hosted) == nil && LoomTableRow.height(settled) == 44)
        XCTAssertTrue(LoomTableRow.identity(inserted)?.key == 3 && LoomTableRow.insertion(inserted) == 9 && !LoomTableRow.hasTransition(settled) && LoomTableRow.hasTransition(morphing))

        let familyCases: [(String, ChatLoomBubbleFamilies)] = [
            ("", []), ("all", .all), ("nope, status", .status), ("gradient,links", [.gradient, .links]), ("chrome", .chrome),
            ("sending,authorStatus", [.sending, .authorStatus]), ("rich", .rich), ("markup,poll", [.markup, .poll]),
            ("stickers,dice,bigEmoji", [.stickers, .dice, .bigEmoji]), ("files,music,voice,round", [.files, .music, .voice, .roundVideo]),
            ("service", .service), ("richtext", .richText), ("webpage", .webpage), (ChatLoomBubbleFamilies.all.list, .all)
        ]
        for (list, expected) in familyCases { XCTAssertTrue(ChatLoomBubbleFamilies(list: list) == expected && ChatLoomBubbleFamilies.all.isSuperset(of: expected), list) }
        XCTAssertTrue(ChatLoomHostTextFeatures(list: "spoilers, emoji") == [.spoilers, .emoji] && ChatLoomHostTextFeatures(list: ChatLoomHostTextFeatures.all.list) == .all && ChatLoomHostTextFeatures(list: "nope") == [])
        XCTAssertTrue(ChatLoomDrawnAudio.Kind.allCases.allSatisfy { !$0.family.isEmpty })

        let base: [NSAttributedString.Key: Any] = [.font: LoomFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black]
        let quote = TextViewBlockQuoteData(id: 1, colors: .init(main: .black, secondary: nil, tertiary: nil))
        let attrCases: [([NSAttributedString.Key: Any], ChatLoomBubbleFamilies)] = [
            ([:], []), ([.link: LinkValue()], .links), ([TextInputAttributes.bold: true as NSNumber], .entities),
            ([.strikethroughStyle: true, TextInputAttributes.strikethrough: true as NSNumber], .entities), ([.link: LinkValue(), .underlineStyle: true], [.links, .entities]),
            ([TextInputAttributes.spoiler: true as NSNumber], .richText), ([TextInputAttributes.quote: quote], .richText), ([NSAttributedString.Key("LoomTestUnknownAttribute"): 1], [])
        ]
        for (extra, expected) in attrCases {
            let m = NSMutableAttributedString(string: "Family text", attributes: base); m.addAttributes(extra, range: NSRange(location: 0, length: 6))
            XCTAssertEqual(ChatLoomTextBubble.textFamilies(TelegramTextLayout(m, width: 200)), expected)
        }

        let palette = LoomTheme.light.identity, scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
        let link = LinkValue(), mutable = NSMutableAttributedString(string: "Struck and underlined link", attributes: base)
        mutable.addAttribute(.strikethroughStyle, value: true, range: NSRange(location: 0, length: 6))
        mutable.addAttribute(.underlineStyle, value: true, range: NSRange(location: 11, length: 10))
        mutable.addAttribute(.link, value: link, range: NSRange(location: 22, length: 4))
        let mask = try image(), icon = try image(color: 0.6), name = text("Alice"), header = text("Reply")
        var candidate = bubble(TelegramTextLayout(mutable, width: 300), mask: mask, edited: false)
        candidate.fillMode = ChatLoomTextBubble.viewportFill(width: 600, height: 800)
        candidate.extras.parts = [.init(suffix: "n", text: .init(name, drawingSize: name.layoutSize, origin: CGPoint(x: 28, y: 6))), .init(suffix: "rh", text: .init(header, drawingSize: header.layoutSize, origin: CGPoint(x: 36, y: 22)))]
        candidate.extras.marks = [.init(image: icon, frame: CGRect(x: 90, y: 30, width: 12, height: 10))]
        candidate.extras.boxes = [.init(frame: CGRect(x: 28, y: 20, width: 100, height: 38), color: PlatformColor(.systemBlue).withAlphaComponent(0.1), radius: 5, bar: ChatLoomReplyBar(colors: PeerNameColors.Colors(main: PlatformColor(.systemBlue), secondary: nil, tertiary: nil), frame: CGRect(x: 0, y: 0, width: 3, height: 38)))]
        candidate.extras.shimmer = .init(image: icon, frame: CGRect(x: 20, y: 10, width: 80, height: 12))
        candidate.families = [.links, .entities, .gradient, .groups, .headers]

        let token = NSObject()
        scope.begin(token, key: 4, revision: 1, palette: palette, candidate: .bubble(candidate))
        let row = try XCTUnwrap(scope.registration(for: 4)), target = "\(row.registrations[0].id)#0"
        XCTAssertTrue((scope.link(target)?.value as? LinkValue) === link && scope.link(target)?.range == NSRange(location: 22, length: 4))
        let host = try XCTUnwrap(scope.registry.entry(row.registrations[0].id)?.layout)
        XCTAssertTrue(host.links.map(\.target) == [target] && host.fills.count == 2 && host.fills[0].rect.minY < host.fills[1].rect.minY)
        guard case let .record(record) = row.value, case let .record(shimmer) = record["shimmer"], let shimmerName = shimmer["n"]?.asString else { return XCTFail("Missing shimmer") }
        XCTAssertTrue(record["fm"]?.asString == "viewport 0 -30.0 600.0 860.0" && scope.images.image(shimmerName) === icon && scope.images.isReferenced(shimmerName))
        scope.end(token)
        XCTAssertTrue(scope.link(target) == nil && !scope.images.isReferenced(shimmerName) && scope.registry.count == 0)

        let listToken = NSObject(), backdrop = try XCTUnwrap(ChatLoomBubbleBackdrop.list(width: 300, height: 60))
        let listScope = ChatLoomDrawnRows(textOffset: 0)
        listScope.begin(listToken, key: 1, revision: 1, palette: palette, candidate: .bubble(ChatLoomTextBubble(backdrop: backdrop, body: .init(name, drawingSize: name.layoutSize, origin: .zero), time: nil, edit: nil, state: .init(image: icon, frame: CGRect(x: 210, y: 16, width: 16, height: 16)), read: nil, isList: true)))
        guard case let .record(listRec) = listScope.registration(for: 1)?.value else { return XCTFail("Missing list row") }
        XCTAssertTrue(listRec["list"] == .bool(true) && listRec["fill"] == nil && listScope.images.count == 1)
        listScope.end(listToken)

        let blue = PlatformColor(red: 0, green: 0.48, blue: 1, alpha: 1), red = PlatformColor(red: 1, green: 0.23, blue: 0.19, alpha: 1), barFrame = CGRect(x: 0, y: 2, width: 3, height: 38)
        let dashed = try XCTUnwrap(ChatLoomReplyBar(colors: PeerNameColors.Colors(main: blue, secondary: red, tertiary: blue), frame: barFrame))
        XCTAssertTrue(!dashed.monochrome && dashed.secondary == ChatLoomTextBubble.color(red))
        XCTAssertTrue(try XCTUnwrap(ChatLoomReplyBar(colors: PeerNameColors.Colors(main: blue, secondary: blue.withAlphaComponent(0.2), tertiary: nil), frame: barFrame)).monochrome)
        XCTAssertNil(ChatLoomReplyBar(colors: PeerNameColors.Colors(main: blue, secondary: nil, tertiary: nil), frame: .zero))

        let gated = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: [.links]))
        var gradient = bubble(text("Night"), mask: mask); gradient.families = .gradient
        let g1 = NSObject(), g2 = NSObject(), g3 = NSObject()
        gated.begin(g1, key: 1, revision: 1, palette: palette, candidate: .bubble(gradient))
        XCTAssertTrue(gated.registration(for: 1) == nil && gated.familyRejects == 1)
        var reactions = bubble(text("Reactions"), mask: mask); reactions.families = .reactions
        scope.begin(g2, key: 2, revision: 1, palette: palette, candidate: .bubble(reactions))
        XCTAssertTrue(scope.registration(for: 2) == nil && !scope.accepts(reactions))
        scope.rowItem = { _ in nil }
        scope.begin(g3, key: 3, revision: 1, palette: palette, candidate: .bubble(reactions))
        guard case let .record(rRec) = scope.registration(for: 3)?.value else { return XCTFail("Missing reactions row") }
        XCTAssertTrue(rRec["media"]?.asList?.count == 0 && scope.mediaControl(source: "chatreactions:3", size: NSSize(width: 80, height: 24)) == nil)
        withExtendedLifetime((g1, g2, g3)) {}
    }
}
