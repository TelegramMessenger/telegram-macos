import LoomApp; import ColorPalette
@testable import LoomUI
import InputTextView
import LottiePlayer
import PlatformServices
import TelegramCore
#if canImport(AppKit)
import LoomAppKit
#endif
@testable import ChatUI

final class ChatLoomTextBubbleTests: ChatUITestCase {
    private final class LinkValue: NSObject {}

    func text(_ string: String, width: CGFloat = 200, extra: [NSAttributedString.Key: Any] = [:]) -> TelegramTextLayout {
        var attrs: [NSAttributedString.Key: Any] = [.font: LoomFont.systemFont(ofSize: 13), .foregroundColor: PlatformColor.black.textValue]
        attrs.merge(extra) { _, added in added }
        return TelegramTextLayout(NSAttributedString(string: string, attributes: attrs), width: width)
    }

    func image(color: CGFloat = 1) throws -> LoomPixelImage { try makeChatTestImage(CGSize(width: 64, height: 64), gray: color) }

    func bubble(_ layout: TelegramTextLayout, mask: LoomPixelImage, edited: Bool = true, x: CGFloat = 20, fill: LoomPixelImage? = nil) -> ChatLoomTextBubble {
        let time = text("14:30"), edit = text("edited")
        var extras = ChatLoomTextBubble.Extras()
        if edited { extras.lead = .init(origin: CGPoint(x: x + 43, y: 31), texts: [("le", .init(edit, drawingSize: edit.layoutSize, origin: .zero))], marks: []) }
        return ChatLoomTextBubble(
            backdrop: ChatLoomBubbleBackdrop(frame: CGRect(x: x, y: 3, width: 130, height: 48), fill: fill ?? mask, mask: mask, slice: "slice 12 13 12 12", assetScale: 1),
            body: .init(layout, drawingSize: layout.layoutSize, origin: CGPoint(x: x + 8, y: 8)),
            time: .init(time, drawingSize: time.layoutSize, origin: CGPoint(x: x + 82, y: 31)),
            state: nil, read: nil, extras: extras
        )
    }

    func boundView(_ document: Document, scope: ChatLoomDrawnRows, theme: LoomTheme, frame: CGRect,
                           began: ((LoomLazyRowLifetime) -> Void)? = nil, candidate: @escaping (Int) -> ChatLoomDrawnRows.Candidate) throws -> any LoomPageView {
        var context = LoomUIContext(theme: theme, localize: { $0 })
        context.libraries = context.libraries.merged(with: LoomLibraries.rowData(scope))
        let view = LoomPlatformView.openPage(document: document, context: context, initialState: ["rows": .list([])], frame: frame, hostTextRegistry: scope.registry, startsSources: false, rendersInitially: false)
        try bind(view, scope: scope, palette: theme.identity, began: began, candidate: candidate)
        view.runtime.activateSources()
        return view
    }

    func bind(_ view: any LoomPageView, scope: ChatLoomDrawnRows, palette: Int,
                      began: ((LoomLazyRowLifetime) -> Void)? = nil, candidate: @escaping (Int) -> ChatLoomDrawnRows.Candidate) throws {
        XCTAssertTrue(view.bindRowResources(prepare: { lifetime, value in
            guard let row = LoomTableRow.identity(value), lifetime.key == .int(row.key) else { return XCTFail("Bad row") }
            began?(lifetime)
            scope.begin(lifetime, key: row.key, revision: row.revision, palette: palette, candidate: candidate(row.key))
        }, retire: { scope.end($0) }))
    }

    func publish(_ rows: [(key: Int, revision: Int)], in view: any LoomPageView) {
        view.runtime.set("rows", .list(rows.map { .record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(60), .int(0), .int($0.key), .int($0.revision), .null])) }))
        view.updateNow()
    }

    private func observedCost(_ candidate: ChatLoomTextBubble, palette: Int) throws -> Int {
        let scope = ChatLoomDrawnRows()
        scope.begin(NSObject(), key: 1, revision: 1, palette: palette, candidate: .bubble(candidate))
        return try XCTUnwrap(scope.registration(for: 1)).cost
    }

    private func assertRegisteredPaint(_ row: ChatLoomTextBubble.Registered, key: Int, expectedText: String, in view: any LoomPageView) throws {
        let reg = try XCTUnwrap(row.registrations.first)
        let painted = try XCTUnwrap(ChatLiveRowsScene(view).realizedRowPart(key: key, last: true) { part in
            guard part.kind == .text, case let .record(span)? = part.style.spans.asList?.first else { return false }
            return span["host"]?.asString == reg.id && span["gen"]?.asInt == Int(exactly: reg.gen) && span["text"]?.asString == expectedText
        })
        XCTAssertFalse(view.rect(of: painted).intersection(view.bounds).isEmpty)
        #if canImport(AppKit)
        try assertInkAndSpokenText(painted, expectedText: expectedText, in: view)
        #endif
    }

    func testPublicationStagesReplacementLateEndAndSpeculativeLookup() throws {
        let palette = LoomTheme.light.identity, mask = try image()
        let originalLayout = text("Original body"), sameSizeLayout = text("Original body")
        XCTAssertEqual(sameSizeLayout.layoutSize, originalLayout.layoutSize)

        for measures in [false, true] {
            let scope = ChatLoomDrawnRows(options: .init(measures: measures)), token = NSObject()
            scope.begin(token, key: 7, revision: 1, palette: palette, candidate: .bubble(bubble(originalLayout, mask: mask)))
            let prev = try XCTUnwrap(scope.registration(for: 7))
            let prevCount = scope.registry.count, prevCost = scope.registry.cost
            scope.stage([(7, 2)], palette: palette) { _ in .bubble(self.bubble(sameSizeLayout, mask: mask, edited: false, x: 35)) }
            let next = try XCTUnwrap(scope.registration(for: 7))
            XCTAssertTrue(prev.value != next.value && scope.token(for: 7) == ObjectIdentifier(token) && prev.isValid(in: scope.registry, palette: palette) && next.isValid(in: scope.registry, palette: palette))
            XCTAssertTrue(scope.presentation(key: 7, revision: 1) == prev.value && scope.presentation(key: 7, revision: 2) == next.value)
            XCTAssertTrue(Set(prev.registrations.map(\.gen)).isDisjoint(with: next.registrations.map(\.gen)) && next.registrations.count == 2)
            guard case let .record(record) = next.value, case let .list(spans) = record["text"], case let .record(span) = spans.first else { return XCTFail("Missing span") }
            XCTAssertTrue(record["x"] == .double(35) && record["lead"] == nil && span["host"]?.asString == next.registrations[0].id)
            if measures {
                XCTAssertTrue(scope.starts == [7: 1] && scope.attempts == [7: 2] && scope.stagedAttempts == 1 && scope.admissions == 2 && scope.peakCount == prevCount + 2)
            }
            scope.finishPublication(previousCount: prevCount, previousCost: prevCost)
            XCTAssertTrue(scope.presentation(key: 7, revision: 1) == .null && prev.registrations.allSatisfy { scope.registry.entry($0.id) == nil })
            scope.end(token)
            XCTAssertTrue(scope.registry.count == 0 && scope.registry.cost == 0 && scope.retiredIDs == (measures ? 5 : 0))
            if !measures { XCTAssertTrue(scope.starts.isEmpty && scope.attempts.isEmpty && scope.admissions == 0) }
        }

        let scope = ChatLoomDrawnRows(options: .init(measures: true))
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

    func testCountByteImageBudgetsLimitsAndDuplicateBeginRollbacks() throws {
        for limit in [-3, 0, 1, Int.max] {
            let s = ChatLoomDrawnRows(options: .init(entryLimit: limit, costLimit: limit))
            XCTAssertEqual(s.committedEntryLimit, limit == Int.max ? ChatLoomDrawnRows.entryLimit / 2 : 0)
            XCTAssertEqual(s.committedCostLimit, limit == Int.max ? ChatLoomDrawnRows.costLimit / 2 : 0)
        }
        let scope = ChatLoomDrawnRows(options: .init(entryLimit: 9, measures: true))
        let mask = try image()
        let stable = bubble(text("Stable"), mask: mask, edited: false)
        let initial = bubble(text("Original"), mask: mask, edited: false)
        let replacement = bubble(text("Replacement"), mask: mask, edited: false)
        let rejected = bubble(text("Rejected"), mask: try image(color: 0.5))
        var theme = LoomTheme.light; theme.images = { [weak images = scope.images] in images?.image($0) }
        let palette = theme.identity
        let view = try boundView(ChatLiveRowsScene.document(), scope: scope, theme: theme, frame: CGRect(x: 0, y: 0, width: 240, height: 240)) { $0 == 1 ? .bubble(stable) : ($0 == 2 ? .bubble(initial) : .hosted) }
        #if canImport(AppKit)
        final class ScaleWindow: Window { override var backingScaleFactor: CGFloat { 1 } }
        let window = ScaleWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        #else
        let window = UITestBootstrap.window(size: view.bounds.size)
        #endif
        window.mount(view); defer { window.close() }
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
            publish([(1, 1), (2, revision), (3, revision)], in: view); window.showChanges()
            try assertRegisteredPaint(unaffected, key: 1, expectedText: "Stable", in: view)
            try assertRegisteredPaint(next, key: 2, expectedText: nextCandidate.body.layout.attributedString.string, in: view)
            XCTAssertTrue(view.element(withId: "m3") != nil && view.subviews.isEmpty)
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
        let byteScope = ChatLoomDrawnRows(options: .init(costLimit: 2 * committed + 1, imageLimit: 2, measures: true))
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

        let dupScope = ChatLoomDrawnRows(options: .init(entryLimit: 9, measures: true))
        let d1 = NSObject(), d2 = NSObject(), d3 = NSObject()
        dupScope.begin(d1, key: 1, revision: 1, palette: palette, candidate: .bubble(stable))
        dupScope.begin(d2, key: 2, revision: 1, palette: palette, candidate: .bubble(costly))
        dupScope.begin(d2, key: 2, revision: 1, palette: palette, candidate: .bubble(stable))
        dupScope.begin(d3, key: 3, revision: 1, palette: palette, candidate: .bubble(stable))
        XCTAssertTrue(Set(dupScope.registered.keys) == [1, 3] && dupScope.attempts == [1: 1, 2: 1, 3: 1] && dupScope.textRejects == 1)
        [d1, d2, d3].forEach(dupScope.end)

        let other = bubble(text("replacement"), mask: try image(color: 0.5), fill: try image(color: 0.25))
        let imgScope = ChatLoomDrawnRows(options: .init(imageLimit: 2, measures: true))
        let i1 = NSObject(), i2 = NSObject()
        imgScope.begin(i1, key: 1, revision: 1, palette: palette, candidate: .bubble(bubble(text("body"), mask: mask)))
        let live = try XCTUnwrap(imgScope.registration(for: 1)), liveCount = imgScope.registry.count, liveCost = imgScope.registry.cost
        imgScope.begin(i2, key: 2, revision: 1, palette: palette, candidate: .bubble(other))
        let otherCost = try observedCost(other, palette: palette)
        XCTAssertTrue(imgScope.imageRejects == 1 && imgScope.images.count == 1 && imgScope.registry.count == liveCount && imgScope.peakCost == liveCost + otherCost && live.isValid(in: imgScope.registry, palette: palette))
        withExtendedLifetime((i1, i2)) {}
    }

    final class TranslatedRow {
        let quoteText = "Fields of Silence\nIsle of Prayer", translatedText: String
        let source: ChatLoomTextBubble, translation: ChatLoomTextBubble
        let view: any LoomPageView
        private let scope = ChatLoomDrawnRows()
        let original: (String?, CGFloat) -> ChatLoomTextBubble

        init(_ test: ChatLoomTextBubbleTests) throws {
            let mask = try test.image(), quoteText = self.quoteText
            func original(opening: String?, width: CGFloat) -> ChatLoomTextBubble {
                let quote = TextViewBlockQuoteData(id: 1, colors: .init(main: PlatformColor(0xff0000).cgColor, secondary: nil, tertiary: nil))
                let layouts = (opening.map { [test.text($0)] } ?? []) + [test.text(quoteText, width: width, extra: [TextInputAttributes.quote: quote]), test.text("Closing remarks")]
                let whole = NSMutableAttributedString(string: "")
                for layout in layouts {
                    if whole.length > 0 { whole.append(NSAttributedString(string: "\n", attributes: layout.attributedString.attributes(at: 0, effectiveRange: nil).filter { $0.key != TextInputAttributes.quote })) }
                    whole.append(layout.attributedString)
                }
                let folded = ChatLoomFoldedText(string: whole, revealed: [], interactions: TextViewInteractions(), strokeLinks: false, spoilerColor: nil, mayItems: true, selectText: PlatformColor(0x0000ff), width: width)
                let parts = folded.blocks.map { ChatLoomTextBubble.Text($0.text, drawingSize: $0.text.layoutSize, origin: CGPoint(x: 28, y: 8 + $0.y), fold: $0.fold) }
                var result = ChatLoomTextBubble(backdrop: test.bubble(layouts[0], mask: mask, edited: false).backdrop, body: parts[0], time: nil, state: nil, read: nil)
                result.extras.parts = parts.dropFirst().enumerated().map { .init(suffix: "t\($0 + 1)", text: $1) }
                result.families = .richText
                return result
            }
            source = original(opening: "Opening remarks", width: 200)
            translatedText = "Introduction\n\(quoteText)\nConclusion"
            var translation = test.bubble(test.text(translatedText), mask: mask, edited: false)
            let footer = test.text("Link preview")
            translation.extras.parts = [.init(suffix: "preview", text: .init(footer, drawingSize: footer.layoutSize, origin: CGPoint(x: 28, y: 104)))]
            self.translation = translation
            self.original = original
            let source = self.source, scope = self.scope
            var theme = LoomTheme.light; theme.images = { [weak images = scope.images] in images?.image($0) }
            view = try test.boundView(ChatLiveRowsScene.document(), scope: scope, theme: theme, frame: CGRect(x: 0, y: 0, width: 260, height: 160)) { _ in .bubble(source) }
            view.structuralAnimation = 0
        }

        func step(_ rev: Int, _ next: ChatLoomTextBubble, morph: Bool) {
            let count = scope.registry.count, cost = scope.registry.cost
            if rev > 1 { scope.stage([(1, rev)], palette: view.theme.identity) { _ in .bubble(next) } }
            view.runtime.set("rows", .list([.record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(160), .int(0), .int(1), .int(rev), morph ? .bool(true) : .null]))]))
            view.updateNow(); scope.finishPublication(previousCount: count, previousCost: cost)
        }

        func element(_ expected: String) -> Element? {
            ChatLiveRowsScene(view).realizedRowPart(key: 1, last: true) { part in
                guard part.kind == .text, case let .record(span)? = part.style.spans.asList?.first else { return false }
                return span["text"]?.asString == expected
            }.flatMap { $0.style.id.isEmpty ? $0 : view.element(withId: $0.style.id) }
        }
    }

    func testTranslationReplacesTheQuoteAndBringsItBackToItsPlace() throws {
        let row = try TranslatedRow(self), view = row.view
        row.step(1, row.source, morph: false)
        let initial = try XCTUnwrap(row.element(row.quoteText)), frame = view.rect(of: initial), id = initial.style.id
        row.step(2, row.translation, morph: true)
        XCTAssertNil(row.element(row.quoteText))
        XCTAssertNotNil(row.element(row.translatedText))
        XCTAssertNotNil(row.element("Link preview"))
        row.step(3, row.source, morph: true)
        let restored = try XCTUnwrap(row.element(row.quoteText))
        XCTAssertTrue(restored.style.id == id && view.rect(of: restored) == frame)
        XCTAssertNil(row.element(row.translatedText))
        row.step(4, row.original(nil, 110), morph: true)
        let moved = try XCTUnwrap(row.element(row.quoteText))
        let instance = (restored.renderObject as? LoomRowReference)?.handle.last
        XCTAssertTrue(instance == nil ? moved === restored : (moved.renderObject as? LoomRowReference)?.handle.last == instance)
        XCTAssertLessThan(view.rect(of: moved).minY, frame.minY)
    }

    func testRowSignalsFamiliesExtrasLinksListBackdropAndGating() throws {
        let settled = Value.record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(44), .int(0), .int(3), .int(9), .null]))
        let inserted = Value.record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(44), .int(9), .int(3), .int(9), .null]))
        let morphing = Value.record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(44), .int(0), .int(3), .int(9), .bool(true)]))
        XCTAssertTrue(LoomTableRow.height(settled) == 44)
        XCTAssertTrue(LoomTableRow.identity(inserted)?.key == 3 && LoomTableRow.insertion(inserted) == 9 && !LoomTableRow.hasTransition(settled) && LoomTableRow.hasTransition(morphing))

        let familyCases: [(String, ChatLoomBubbleFamilies)] = [
            ("", []), ("all", .all), ("nope, status", .status), ("gradient,links", [.gradient, .links]), ("chrome", .chrome),
            ("sending,authorStatus", [.sending, .authorStatus]), ("rich", .rich), ("markup,poll", [.markup, .poll]),
            ("stickers,dice,bigEmoji", [.stickers, .dice, .bigEmoji]), ("files,music,voice,round", [.files, .music, .voice, .roundVideo]),
            ("service", .service), ("richtext", .richText), ("webpage", .webpage)
        ]
        for (list, expected) in familyCases { XCTAssertTrue(ChatLoomBubbleFamilies(list: list) == expected && ChatLoomBubbleFamilies.all.isSuperset(of: expected), list) }
        XCTAssertTrue(ChatLoomHostTextFeatures(list: "spoilers, emoji") == [.spoilers, .emoji] && ChatLoomHostTextFeatures(list: "nope") == [])
        XCTAssertTrue(ChatLoomDrawnAudio.Kind.allCases.allSatisfy { !$0.family.isEmpty })

        let base: [NSAttributedString.Key: Any] = [.font: LoomFont.systemFont(ofSize: 13), .foregroundColor: PlatformColor.black.textValue]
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

        let palette = LoomTheme.light.identity, scope = ChatLoomDrawnRows(options: .init(measures: true, families: .all))
        let link = LinkValue(), mutable = NSMutableAttributedString(string: "Struck and underlined link", attributes: base)
        mutable.addAttribute(.strikethroughStyle, value: true, range: NSRange(location: 0, length: 6))
        mutable.addAttribute(.underlineStyle, value: true, range: NSRange(location: 11, length: 10))
        mutable.addAttribute(.link, value: link, range: NSRange(location: 22, length: 4))
        let mask = try image(), icon = try image(color: 0.6), name = text("Alice"), header = text("Reply")
        var candidate = bubble(TelegramTextLayout(mutable, width: 300), mask: mask, edited: false)
        candidate.fillMode = ChatLoomTextBubble.viewportFill(width: 600, height: 800)
        candidate.extras.parts = [.init(suffix: "n", text: .init(name, drawingSize: name.layoutSize, origin: CGPoint(x: 28, y: 6))), .init(suffix: "rh", text: .init(header, drawingSize: header.layoutSize, origin: CGPoint(x: 36, y: 22)))]
        candidate.extras.marks = [.init(image: icon, frame: CGRect(x: 90, y: 30, width: 12, height: 10))]
        candidate.extras.boxes = [.init(frame: CGRect(x: 28, y: 20, width: 100, height: 38), color: PlatformColor(0x007aff).withAlphaComponent(0.1), radius: 5, bar: ChatLoomReplyBar(colors: PeerNameColors.Colors(main: PlatformColor(0x007aff), secondary: nil, tertiary: nil), frame: CGRect(x: 0, y: 0, width: 3, height: 38)))]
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
        let listScope = ChatLoomDrawnRows()
        listScope.begin(listToken, key: 1, revision: 1, palette: palette, candidate: .bubble(ChatLoomTextBubble(backdrop: backdrop, body: .init(name, drawingSize: name.layoutSize, origin: .zero), time: nil, state: .init(image: icon, frame: CGRect(x: 210, y: 16, width: 16, height: 16)), read: nil, isList: true)))
        guard case let .record(listRec) = listScope.registration(for: 1)?.value else { return XCTFail("Missing list row") }
        XCTAssertTrue(listRec["list"] == .bool(true) && listRec["fill"] == nil && listScope.images.count == 1)
        listScope.end(listToken)

        let blue = PlatformColor(red: 0, green: 0.48, blue: 1, alpha: 1), red = PlatformColor(red: 1, green: 0.23, blue: 0.19, alpha: 1), barFrame = CGRect(x: 0, y: 2, width: 3, height: 38)
        let dashed = try XCTUnwrap(ChatLoomReplyBar(colors: PeerNameColors.Colors(main: blue, secondary: red, tertiary: blue), frame: barFrame))
        XCTAssertTrue(!dashed.monochrome && dashed.secondary == ChatLoomTextBubble.color(red))
        XCTAssertTrue(try XCTUnwrap(ChatLoomReplyBar(colors: PeerNameColors.Colors(main: blue, secondary: blue.withAlphaComponent(0.2), tertiary: nil), frame: barFrame)).monochrome)
        XCTAssertNil(ChatLoomReplyBar(colors: PeerNameColors.Colors(main: blue, secondary: nil, tertiary: nil), frame: .zero))

        let gated = ChatLoomDrawnRows(options: .init(measures: true, families: [.links]))
        var gradient = bubble(text("Night"), mask: mask); gradient.families = .gradient
        let g1 = NSObject(), g2 = NSObject(), g3 = NSObject()
        gated.begin(g1, key: 1, revision: 1, palette: palette, candidate: .bubble(gradient))
        XCTAssertTrue(gated.registration(for: 1) == nil && gated.familyRejects == 1)
        var reactions = bubble(text("Reactions"), mask: mask); reactions.families = .reactions
        scope.begin(g2, key: 2, revision: 1, palette: palette, candidate: .bubble(reactions))
        XCTAssertNil(scope.registration(for: 2))
        scope.rowItem = { _ in nil }
        scope.begin(g3, key: 3, revision: 1, palette: palette, candidate: .bubble(reactions))
        guard case let .record(rRec) = scope.registration(for: 3)?.value else { return XCTFail("Missing reactions row") }
        XCTAssertTrue(rRec["media"]?.asList?.count == 0 && scope.mediaControl(source: "chatreactions:3", size: NSSize(width: 80, height: 24)) == nil)
        withExtendedLifetime((g1, g2, g3)) {}
    }

    final class StubFrameSource: FrameSourceProviding {
        var descriptors: [FrameSourceDescriptor] = [], active = 0, cancelled = 0
        private var keys: [FrameSourceDescriptor: String] = [:]
        func register(_ descriptor: FrameSourceDescriptor, load: @escaping FrameSourceLoader) -> FrameSourceRegistration? {
            descriptors.append(descriptor)
            let key = keys[descriptor] ?? "fs_\(keys.count + 1)"
            keys[descriptor] = key
            active += 1
            return FrameSourceRegistration(key: key) { [weak self] in
                self?.active -= 1
                self?.cancelled += 1
            }
        }
        func resolve(_: String, _: @escaping (String) -> FrameSourceResolved?) {}
        func open(_: String) {}
        func frames(_: UInt64, key _: String, first _: Int, count _: Int, step _: Int, width _: Int32, height _: Int32) {}
        func close(_: String) {}
        func attach(_: FrameSourceSink?) {}
    }

    func testCustomEmojiFramesDeduplicateCloseConcealAndKeepText() throws {
        let base: [NSAttributedString.Key: Any] = [.font: LoomFont.systemFont(ofSize: 15), .foregroundColor: PlatformColor.black.textValue]
        func tgsFile(_ id: Int64, singleColor: Bool = false) -> TelegramMediaFile {
            localTestFile(id, mime: "application/x-tgsticker", attributes: [
                .FileName(fileName: "e\(id).tgs"), .CustomEmoji(isPremium: false, isSingleColor: singleColor, alt: "😀", packReference: nil)
            ])
        }
        func emoji(_ id: Int64, _ file: TelegramMediaFile? = nil, _ policy: LottiePlayPolicy = .loop) -> InlineStickerItem {
            InlineStickerItem(source: .attribute(TextInputTextCustomEmojiAttribute(fileId: id, file: file, emoji: "😀")), playPolicy: policy)
        }
        let loop = emoji(701, tgsFile(701, singleColor: true)), link = LinkValue(), mask = try image(), palette = LoomTheme.light.identity
        let webp = localTestFile(702, mime: "image/webp", attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil)])
        let webm = localTestFile(707, mime: "video/webm", attributes: [.FileName(fileName: "e.webm"), .CustomEmoji(isPremium: false, isSingleColor: false, alt: "😀", packReference: nil)])
        func rowBubble(_ stickers: [InlineStickerItem], spoiler: Bool = false, withLink: Bool = false) -> ChatLoomTextBubble {
            let s = NSMutableAttributedString(string: "", attributes: base)
            for sticker in stickers {
                let range = NSRange(location: s.length, length: 2)
                s.append(NSAttributedString(string: "🤡 ", attributes: base))
                s.addAttribute(TextInputAttributes.embedded, value: sticker, range: range)
                if spoiler { s.addAttribute(TextInputAttributes.spoiler, value: true as NSNumber, range: range) }
            }
            if withLink { s.append(NSAttributedString(string: "tap", attributes: base.merging([.link: link]) { _, b in b })) }
            var b = bubble(TelegramTextLayout(s, width: 320).selectable(spoilerColor: spoiler ? PlatformColor(0xff0000) : nil), mask: mask, edited: false)
            b.families = withLink ? [.links, .richText] : .richText
            return b
        }
        let twelve = rowBubble(Array(repeating: loop, count: 12), withLink: true)
        let noSource = ChatLoomDrawnRows(), noToken = NSObject()
        FrameSource.install(nil)
        noSource.begin(noToken, key: 1, revision: 1, palette: palette, candidate: .bubble(twelve))
        XCTAssertEqual(noSource.registry.entry(try XCTUnwrap(noSource.registration(for: 1)).registrations[0].id)?.layout.emojis.count, 12)
        noSource.end(noToken)

        let stub = StubFrameSource(), scope = ChatLoomDrawnRows()
        FrameSource.install(stub)
        defer { FrameSource.install(nil) }
        var theme = LoomTheme.light
        theme.images = { [weak images = scope.images] in images?.image($0) }
        let view = try boundView(ChatLiveRowsScene.document(), scope: scope, theme: theme, frame: CGRect(x: 0, y: 0, width: 360, height: 180)) { _ in .bubble(twelve) }
        view.structuralAnimation = 0
        publish([(1, 1)], in: view)
        let row = try XCTUnwrap(scope.registration(for: 1)), host = try XCTUnwrap(scope.registry.entry(row.registrations[0].id)?.layout)
        XCTAssertTrue(stub.descriptors == [FrameSourceDescriptor(kind: .lottie, contentId: "emoji/701", tintable: true)] && stub.active == 1)
        XCTAssertTrue(host.emojis.isEmpty && (host.string as String).contains("tap") && (scope.link("\(row.registrations[0].id)#0")?.value as? LinkValue) === link)
        func assertFrames(_ mode: String) {
            let frames = view.elements(where: { $0.kind == .media && $0.style.image.hasPrefix("frames:") })
            XCTAssertEqual(frames.count, 12)
            for frame in frames {
                XCTAssertEqual(frame.style.image, "frames:fs_1:\(mode):tint")
                XCTAssertEqual(frame.style.foreground, .rgba(0x000000ff))
                XCTAssertTrue(frame.style.hitThrough)
                XCTAssertEqual(frame.style.accessibilityRole, "none")
            }
        }
        assertFrames("loop")
        view.runtime.set("reducedMotion", .bool(true))
        view.updateNow()
        assertFrames("still")

        let (prevCount, prevCost) = (scope.registry.count, scope.registry.cost)
        scope.stage([(1, 2)], palette: theme.identity) { _ in .bubble(twelve) }
        XCTAssertEqual(stub.active, 2)
        scope.finishPublication(previousCount: prevCount, previousCost: prevCost)
        XCTAssertTrue(stub.active == 1 && stub.cancelled == 1)
        publish([], in: view)
        XCTAssertTrue(stub.active == 0 && stub.cancelled == 2)

        var shared = rowBubble([loop])
        var chrome = ChatLoomDrawnRowChrome(families: .richText)
        chrome.parts.append(.init(suffix: "author", text: shared.body))
        shared.chrome = chrome
        let lifetime = NSObject()
        scope.begin(lifetime, key: 2, revision: 1, palette: palette, candidate: .bubble(shared))
        XCTAssertEqual(scope.registration(for: 2)?.registrations.count, 3)
        XCTAssertEqual(stub.active, 1)
        scope.end(lifetime)
        XCTAssertEqual(stub.active, 0)

        func field(_ value: Value?, _ key: String) -> Value? {
            guard case let .record(record)? = value else { return nil }
            return record[key]
        }
        let cases: [([InlineStickerItem], Bool, Int, [String], Int)] = [
            ([loop], true, 0, [], 0), ([loop], false, 0, ["loop"], 1),
            ([emoji(702, webp), emoji(707, webm), emoji(708, nil), emoji(703, tgsFile(703), .once), emoji(704, tgsFile(704), .onceEnd),
              emoji(705, tgsFile(705), .playCount(2)), emoji(706, tgsFile(706), .framesCount(1))],
             false, 0, ["still", "loop", "loop", "once:end=first", "once:end=last", "once:count=2:end=first", "still"], 7),
        ]
        for (i, c) in cases.enumerated() {
            let token = NSObject(), before = stub.descriptors.count
            scope.begin(token, key: 10 + i, revision: 1, palette: palette, candidate: .bubble(rowBubble(c.0, spoiler: c.1)))
            let reg = try XCTUnwrap(scope.registration(for: 10 + i)), em = field(field(reg.value, "tf"), "em")?.asList ?? []
            XCTAssertTrue(scope.registry.entry(reg.registrations[0].id)?.layout.emojis.count == c.2 && em.compactMap { field($0, "m")?.asString } == c.3 && stub.descriptors.count - before == c.4)
            if i == 2 {
                XCTAssertEqual(Array(stub.descriptors[before...].map(\.kind).prefix(3)), [.stillImage, .videoWebm, .auto])
                XCTAssertEqual(em.map { field($0, "p") == .bool(true) }, [false, false, true, false, false, false, false])
                let widths = Set(em.compactMap { field($0, "w")?.asDouble }), heights = Set(em.compactMap { field($0, "h")?.asDouble })
                XCTAssertTrue(widths.count == 1 && widths == heights)
            }
            scope.end(token)
        }
        var regs: [FrameSourceRegistration] = [], seen: [FrameSourceDescriptor: FrameSourceRegistration] = [:]
        let lite = scope.inlineEmoji.extractFrames(from: try XCTUnwrap(ChatLoomPreparedText(TelegramTextLayout(twelve.body.layout.attributedString, width: 320)).hostLayout()), registrations: &regs, seen: &seen, still: true)
        XCTAssertTrue(lite.emojis.count == 12 && lite.emojis.allSatisfy { field($0, "m")?.asString == "still" } && stub.active == 1)
        regs.forEach { $0.cancel() }
        XCTAssertEqual(stub.active, 0)
    }
}
