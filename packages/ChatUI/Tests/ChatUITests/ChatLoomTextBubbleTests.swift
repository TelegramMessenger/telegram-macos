import AppKit
import CoreText
import XCTest
import ChatHistoryModel
import ColorPalette
import LoomCore
import LoomUI
import Postbox
import TelegramTheme
import HostedRows
import TGUIKit
@testable import ChatUI
import LoomTelegram
import LoomCompiler

final class ChatLoomTextBubbleTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String, width: CGFloat = 200, alignment: NSTextAlignment = .left,
                      extra: [NSAttributedString.Key: Any] = [:]) -> TextViewLayout {
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black]
        attributes.merge(extra) { _, added in added }
        let layout = TextViewLayout(NSAttributedString(string: string, attributes: attributes), alignment: alignment)
        layout.measure(width: width)
        return layout
    }

    private func image(color: CGFloat = 1) throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(CGColor(gray: color, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return try XCTUnwrap(bitmap.makeImage())
    }

    private func bubble(_ layout: TextViewLayout, mask: CGImage, edited: Bool = true, x: CGFloat = 20,
                        fill: CGImage? = nil, slice: String = "slice 12 13 12 12", assetScale: CGFloat = 1) -> ChatLoomTextBubble {
        let time = text("14:30")
        let edit = text("edited")
        return ChatLoomTextBubble(frame: CGRect(x: x, y: 3, width: 130, height: 48), fill: fill ?? mask, mask: mask,
                                  slice: slice, assetScale: assetScale,
                                  body: .init(layout, drawingSize: layout.layoutSize, origin: CGPoint(x: x + 8, y: 8)),
                                  time: ChatLoomTextBubble.Text(time, drawingSize: time.layoutSize, origin: CGPoint(x: x + 82, y: 31)),
                                  edit: edited ? .init(edit, drawingSize: edit.layoutSize, origin: CGPoint(x: x + 43, y: 31)) : nil,
                                  state: nil, read: nil)
    }

    func testPlainCorpusAcceptsWrappedAndExplicitLinesButRejectsUnsupportedAttributes() {
        XCTAssertTrue(ChatLoomTextBubble.plain(text("Short 1")))
        let wrapped = text("Message 2: a longer line of text that wraps onto a second and a third line inside the bubble, so the bubble is as wide as it can be and the time sits under the last line.", width: 95)
        XCTAssertGreaterThan(wrapped.lines.count, 2)
        XCTAssertTrue(ChatLoomTextBubble.plain(wrapped))
        XCTAssertTrue(ChatLoomTextBubble.plain(text("Line one of 6\nLine two\nok")))
        let quote = TextViewBlockQuoteData(id: 1, colors: PeerNameColors.Colors(main: .black, secondary: nil, tertiary: nil))
        let invalid: [(NSAttributedString.Key, Any)] = [
            (.link, { "link" }), (.strikethroughStyle, 1), (TextInputAttributes.spoiler, 1),
            (TextInputAttributes.quote, quote)
        ]
        for (key, value) in invalid {
            let layout = text("unsupported", extra: [key: value])
            XCTAssertFalse(ChatLoomTextBubble.plain(layout), key.rawValue)
            XCTAssertNil(ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 42))
        }
        let selected = text("selected")
        selected.selectedRange.range = NSRange(location: 0, length: 1)
        XCTAssertTrue(ChatLoomTextBubble.plain(selected))
    }

    func testPlainAttributeScanMatchesFoundationEnumeration() {
        let allowedKeys: Set<NSAttributedString.Key> = [.font, .foregroundColor, .paragraphStyle]
        func legacyPlain(_ layout: TextViewLayout) -> Bool {
            guard !layout.hasBlock, layout.maskBlockImage.1 == nil, layout.blockQuotes.isEmpty,
                  layout.embeddedItems.isEmpty, !layout.isBigEmoji, layout.cutout == nil,
                  layout.maxGlyphDrawCount == nil,
                  layout.additionalSelections.isEmpty, !layout.lines.isEmpty else { return false }
            let string = layout.attributedString
            var plain = true
            string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
                if !attributes.keys.allSatisfy(allowedKeys.contains) {
                    plain = false
                    stop.pointee = true
                }
            }
            return plain
        }

        let prefix = "a\u{1F642}e\u{0301}"
        let content = prefix + "z"
        let finalRange = NSRange(location: (prefix as NSString).length, length: 1)
        let allKnown: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.black,
            .paragraphStyle: NSParagraphStyle.default
        ]
        let unknown = NSAttributedString.Key("LoomTestUnknownAttribute")
        let allKnownString = NSMutableAttributedString(string: content, attributes: allKnown)
        let mixed = NSMutableAttributedString(attributedString: allKnownString)
        mixed.setAttributes([:], range: NSRange(location: 1, length: 2))

        let replaced = NSMutableAttributedString(attributedString: mixed)
        replaced.removeAttribute(.paragraphStyle, range: finalRange)
        replaced.addAttribute(unknown, value: 1, range: finalRange)
        let added = NSMutableAttributedString(attributedString: mixed)
        added.addAttribute(unknown, value: 1, range: finalRange)

        let fixtures: [(String, NSMutableAttributedString, Bool)] = [
            ("empty string", NSMutableAttributedString(string: ""), false),
            ("empty attributes", NSMutableAttributedString(string: content), true),
            ("three known keys", allKnownString, true),
            ("mixed allowed intervals", mixed, true),
            ("unknown replacement in final interval", replaced, false),
            ("extra unknown key in final interval", added, false)
        ]
        for (name, mutable, expected) in fixtures {
            let variants = [mutable as NSAttributedString, NSAttributedString(attributedString: mutable)]
            for string in variants {
                let layout = TextViewLayout(string)
                layout.measure(width: 200)
                let label = "\(name), \(type(of: string))"
                let legacy = legacyPlain(layout)
                XCTAssertEqual(legacy, expected, label)
                XCTAssertEqual(ChatLoomTextBubble.plain(layout), legacy, label)
            }
        }
    }

    func testHostBaselinesUseTheLegacyCentrePlacementAndPerLineFlush() throws {
        let fixtures: [(String, NSTextAlignment)] = [
            ("One short line", .left), ("A centred line\nand another", .center),
            ("English\nمرحبا بالعالم", .center), ("مرحبا بالعالم", .right)
        ]
        for (string, alignment) in fixtures {
            let layout = text(string, alignment: alignment)
            let drawingSize = CGSize(width: layout.layoutSize.width + 20, height: layout.layoutSize.height + 10)
            let host = try XCTUnwrap(ChatLoomTextBubble.hostLayout(layout, drawingSize: drawingSize, paletteIdentity: 42))
            let start = CGRect(origin: .zero, size: drawingSize).focus(layout.layoutSize).origin
            XCTAssertEqual(host.paletteIdentity, 42)
            XCTAssertEqual(host.size, CGSize(width: ceil(layout.layoutSize.width), height: ceil(layout.layoutSize.height)))
            XCTAssertEqual(host.lines.count, layout.lines.count)
            for (index, line) in layout.lines.enumerated() {
                let flush = layout.penFlush == 0.5 && line.penFlush != 0.5
                    ? start.x : CGFloat(CTLineGetPenOffsetForFlush(line.line, line.penFlush, Double(drawingSize.width)))
                XCTAssertTrue(host.lines[index] === line.line)
                XCTAssertEqual(host.origins[index], CGPoint(x: flush + line.frame.minX, y: start.y + line.frame.minY))
            }
        }
    }

    private final class ScaleWindow: NSWindow {
        var scale: CGFloat = 1
        override var backingScaleFactor: CGFloat { scale }
    }

    private func drawnDocument() throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn.loomb")
        return try Document(data: try LoomScreenBuild.binary(at: file, profile: .telegram))
    }

    private func rawRows(_ rows: [(key: Int, revision: Int)]) -> Value {
        .list(rows.map {
            .record(LoomRecord(shape: ChatLoomHistoryList.drawnRowShape, values: [.double(60), .int(0), .int($0.key), .int($0.revision), .null]))
        })
    }

    private func boundView(_ document: Document, scope: ChatLoomDrawnRows, theme: LoomTheme, frame: CGRect,
                           began: ((LoomLazyRowLifetime) -> Void)? = nil, candidate: @escaping (Int) -> ChatLoomDrawnRows.Candidate) throws -> LoomView {
        var context = LoomUIContext(theme: theme, localize: { $0 })
        context.libraries = context.libraries.merged(with: scope.libraries())
        let view = LoomView(document: document, context: context, initialState: ["rows": .list([])], frame: frame,
                            trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: scope.registry)
        try bind(view, scope: scope, palette: theme.identity, began: began, candidate: candidate)
        view.startSources()
        return view
    }

    private func bind(_ view: LoomView, scope: ChatLoomDrawnRows, palette: Int,
                      began: ((LoomLazyRowLifetime) -> Void)? = nil, candidate: @escaping (Int) -> ChatLoomDrawnRows.Candidate) throws {
        view.runtime.rowHeightHint = { _, item in ChatLoomHistoryList.drawnHintHeight(item) }
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertTrue(view.bindLazyRowResources(to: list, prepare: { lifetime, value in
            guard let row = ChatLoomHistoryList.drawnRow(value), lifetime.key == .int(row.key) else {
                return XCTFail("Expected compact row and resolved raw key")
            }
            began?(lifetime)
            scope.begin(lifetime, key: row.key, revision: row.revision, palette: palette, candidate: candidate(row.key))
        }, retire: { scope.end($0) }))
    }

    private func publish(_ rows: [(key: Int, revision: Int)], in view: LoomView) {
        view.runtime.set("rows", rawRows(rows))
        view.updateNow()
    }

    func testRegisteredBodyMatchesTheLegacyDrawingLayerAtBothScales() throws {
        let document = try drawnDocument()
        let layout = text("Simple message\nwith two lines")
        let rgba = CGColorSpace(name: CGColorSpace.sRGB)!
        let scope = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(measures: true, capturesVerificationGeometry: true))
        let registry = scope.registry
        let images = scope.images
        let previousScale = System.backingScale
        defer { System.updateScaleFactor(previousScale) }
        System.updateScaleFactor(1)
        let (mask, caps) = messageBubbleMaskImage(incoming: false, neighbors: .none)
        let fill = TelegramTheme.theme.icons.chatGradientBubble_outgoing
        let slice = "slice \(caps.top) \(caps.left) \(caps.bottom) \(caps.right)"
        var theme = LoomTheme.light
        theme.images = { [weak images] name in images?.image(name) }
        let candidate = bubble(layout, mask: mask, fill: fill, slice: slice, assetScale: 1)
        let view = try boundView(document, scope: scope, theme: theme, frame: CGRect(x: 0, y: 0, width: 200, height: 60)) { _ in
            .bubble(candidate)
        }
        let window = ScaleWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        view.adoptBacking(of: window)
        window.contentView = view
        publish([(1, 1)], in: view)
        let entry = try XCTUnwrap(scope.registration(for: 1))
        let source = try XCTUnwrap(entry.verificationSnapshot?.bubble)
        let token = try XCTUnwrap(scope.token(for: 1))
        var contentsCenter: CGRect?
        for scale in [CGFloat(1), 2, 1] {
            window.scale = scale
            System.updateScaleFactor(scale)
            view.viewDidChangeBackingProperties()
            XCTAssertEqual(scope.token(for: 1), token)
            XCTAssertEqual(scope.starts[1], 1)
            XCTAssertEqual(scope.attempts[1], 1)
            XCTAssertEqual(registry.count, entry.registrations.count)
            for registration in entry.registrations {
                XCTAssertEqual(registry.entry(registration.id)?.generation, registration.gen)
            }
            CATransaction.flush()
            let element = try XCTUnwrap(view.element(id: "m1"))
            let bodyID = try XCTUnwrap(entry.registrations.first?.id)
            var textLayer: CALayer?
            var imageMask: CALayer?
            element.forEachDescendant { part in
                if case .record = part.style.mask {
                    imageMask = (part.renderObject as? CALayer)?.mask
                }
                guard case let .list(spans) = part.style.spans, case let .record(span) = spans.first,
                      span["host"]?.asString == bodyID else { return }
                textLayer = part.renderObject as? CALayer
            }
            let drawn = try XCTUnwrap(textLayer)
            XCTAssertEqual(drawn.contentsScale, scale)
            let displayedMask = try XCTUnwrap(imageMask)
            XCTAssertTrue((displayedMask.contents as AnyObject?) === mask)
            XCTAssertEqual(displayedMask.contentsScale, source.assetScale)
            XCTAssertEqual(displayedMask.bounds.size, source.frame.size)
            if let contentsCenter {
                XCTAssertEqual(displayedMask.contentsCenter, contentsCenter)
            } else {
                contentsCenter = displayedMask.contentsCenter
            }
            let bounds = CGRect(origin: .zero, size: layout.layoutSize).insetBy(dx: -2, dy: -3).integral
            let legacy = TextViewLayer()
            legacy.contentsScale = scale
            legacy.bounds = bounds
            legacy.update(layout, size: layout.layoutSize)

            func pixels(_ draw: (CGContext) -> Void) throws -> Data {
                let width = Int(bounds.width * scale), height = Int(bounds.height * scale)
                let bitmap = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                     bytesPerRow: 0, space: rgba,
                                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                bitmap.translateBy(x: 0, y: CGFloat(height))
                bitmap.scaleBy(x: scale, y: -scale)
                bitmap.translateBy(x: -bounds.minX, y: -bounds.minY)
                draw(bitmap)
                return Data(bytes: try XCTUnwrap(bitmap.data), count: bitmap.bytesPerRow * height)
            }

            let actual = try pixels { drawn.render(in: $0) }
            let expected = try pixels { legacy.draw(in: $0) }
            XCTAssertFalse(actual.allSatisfy { $0 == 0 })
            XCTAssertEqual(zip(actual, expected).filter { abs(Int($0) - Int($1)) > 1 }.count, 0)
        }
        window.scale = 2
        System.updateScaleFactor(2)
        view.viewDidChangeBackingProperties()
        let (nextMask, _) = messageBubbleMaskImage(incoming: false, neighbors: .none)
        XCTAssertEqual(nextMask.width, mask.width * 2)
        let nextBubble = bubble(layout, mask: nextMask, fill: fill, slice: slice, assetScale: 2)
        let previousCost = registry.cost
        scope.stage([(1, 2)], palette: theme.identity) { _ in .bubble(nextBubble) }
        let next = try XCTUnwrap(scope.registration(for: 1))
        XCTAssertTrue(entry.isValid(in: registry, palette: theme.identity))
        publish([(1, 2)], in: view)
        let element = try XCTUnwrap(view.element(id: "m1"))
        var maskLayer: CALayer?
        element.forEachDescendant { part in
            if case .record = part.style.mask { maskLayer = (part.renderObject as? CALayer)?.mask }
        }
        let shown = try XCTUnwrap(maskLayer)
        XCTAssertTrue((shown.contents as AnyObject?) === nextMask)
        XCTAssertEqual(shown.contentsScale, 2)
        XCTAssertEqual(shown.contentsCenter, contentsCenter)
        XCTAssertEqual(shown.bounds.size, source.frame.size)
        XCTAssertEqual(scope.token(for: 1), token)
        scope.finishPublication(previousCount: entry.registrations.count, previousCost: previousCost)
        XCTAssertTrue(entry.registrations.allSatisfy { registry.entry($0.id) == nil })
        XCTAssertTrue(next.isValid(in: registry, palette: theme.identity))
        window.close()
    }

    func testImageBatchAdmissionKeepsOldNamesAndStrongIdentityAtCapacity() throws {
        let map = ChatLoomBubbleImages(limit: 2)
        let first = try image()
        let second = try image(color: 0.5)
        let third = try image(color: 0.25)
        let name = try XCTUnwrap(map.admit([first, first])?.first)
        XCTAssertEqual(map.admit([first, first]), [name, name])
        XCTAssertNil(map.admit([second, third]))
        let next = try XCTUnwrap(map.admit([second])?.first)
        XCTAssertNotEqual(next, name)
        XCTAssertNil(map.admit([third]))
        XCTAssertTrue(map.image(name) === first)
        XCTAssertTrue(map.image(next) === second)
        XCTAssertEqual(map.admit([second, first]), [next, name])
        let other = ChatLoomBubbleImages()
        XCTAssertNotEqual(other.admit([first])?.first, name)
        XCTAssertNil(other.image(name))
    }

    func testImageBatchKeepsRequestedIdleNamesWithinCapacity() throws {
        let images = ChatLoomBubbleImages(limit: 2, idleLimit: 2)
        let first = try image()
        let second = try image(color: 0.5)
        let third = try image(color: 0.25)
        let oldNames = try XCTUnwrap(images.admit([first, second]))
        images.release(oldNames)

        let updatedNames = try XCTUnwrap(images.admit([first, third]))

        XCTAssertEqual(updatedNames[0], oldNames[0])
        XCTAssertEqual(images.count, 2)
        XCTAssertNil(images.image(oldNames[1]))
    }

    func testBundledDirectMaskUsesTheProductionBubbleAssetsAndLegacyBounds() throws {
        let previousScale = System.backingScale
        defer { System.updateScaleFactor(previousScale) }
        let document = try drawnDocument()
        for scale in [CGFloat(1), 2] {
            System.updateScaleFactor(scale)
            for incoming in [true, false] {
                let (mask, caps) = messageBubbleMaskImage(incoming: incoming, neighbors: .none)
                let width = CGFloat(mask.width) / scale, height = CGFloat(mask.height) / scale
                XCTAssertEqual(caps.left + caps.right + 1, width)
                XCTAssertEqual(caps.top + caps.bottom + 1, height)
                let fill = incoming ? theme.icons.chatGradientBubble_incoming : theme.icons.chatGradientBubble_outgoing
                let slice = "slice \(caps.top) \(caps.left) \(caps.bottom) \(caps.right)"
                let candidate = bubble(text("Production bubble"), mask: mask, fill: fill, slice: slice, assetScale: scale)
                let legacy = ChatMessageBubbleBackdrop()
                legacy.frame = candidate.frame
                legacy.setType(image: (mask, caps), border: nil, background: fill)
                legacy.updateLayout(size: candidate.frame.size, transition: .immediate)
                let reference = try XCTUnwrap(legacy.layer?.mask)

                let scope = ChatLoomDrawnRows(textOffset: 0, shape: .direct)
                var loomTheme = LoomTheme.light
                loomTheme.images = { [weak images = scope.images] name in images?.image(name) }
                let view = try boundView(document, scope: scope, theme: loomTheme, frame: CGRect(x: 0, y: 0, width: 200, height: 60)) { _ in
                    .bubble(candidate)
                }
                publish([(1, 1)], in: view)
                XCTAssertNotNil(scope.registration(for: 1))
                let element = try XCTUnwrap(view.element(id: "m1"))
                var owner: CALayer?
                var displayedFill: CALayer?
                element.forEachDescendant { part in
                    guard let layer = part.renderObject as? CALayer else { return }
                    if case .record = part.style.mask { owner = layer }
                    if (layer.contents as AnyObject?) === fill { displayedFill = layer }
                }
                let actualOwner = try XCTUnwrap(owner)
                let actual = try XCTUnwrap(actualOwner.mask)
                XCTAssertEqual(actualOwner.bounds, legacy.bounds)
                XCTAssertEqual(actual.frame, reference.frame)
                XCTAssertEqual(actual.bounds, reference.bounds)
                XCTAssertEqual(actual.anchorPoint, reference.anchorPoint)
                XCTAssertEqual(actual.contentsGravity, reference.contentsGravity)
                XCTAssertEqual(actual.contentsScale, reference.contentsScale)
                XCTAssertEqual(actual.contentsCenter, reference.contentsCenter)
                XCTAssertTrue((actual.contents as AnyObject?) === mask)
                let actualFill = try XCTUnwrap(displayedFill)
                XCTAssertTrue(actualFill === actualOwner)
                XCTAssertEqual(actualFill.convert(actualFill.bounds, to: actualOwner), actualOwner.bounds)
                withExtendedLifetime((view, scope)) {}
            }
        }
    }

    func testSameKeyRemeasureAndEditRemovalPublishNewSpansBeforeRetiringTheOldIDs() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(capturesVerificationGeometry: true))
        let token = NSObject()
        let mask = try image()
        let layout = text("A longer line which wraps after the measured width becomes narrower", width: 200)
        scope.begin(token, key: 7, revision: 1, palette: palette, candidate: .bubble(bubble(layout, mask: mask)))
        let previous = try XCTUnwrap(scope.registration(for: 7))
        XCTAssertEqual(previous.registrations.count, 3)
        let count = scope.registry.count
        let cost = scope.registry.cost

        layout.measure(width: 85)
        scope.stage([(7, 2)], palette: palette) { _ in .bubble(self.bubble(layout, mask: mask, edited: false, x: 35)) }
        let updated = try XCTUnwrap(scope.registration(for: 7))
        XCTAssertTrue(previous.isValid(in: scope.registry, palette: palette))
        XCTAssertTrue(updated.isValid(in: scope.registry, palette: palette))
        XCTAssertEqual(scope.presentation(key: 7, revision: 1), previous.value)
        XCTAssertEqual(scope.presentation(key: 7, revision: 2), updated.value)
        XCTAssertEqual(scope.token(for: 7), ObjectIdentifier(token))
        XCTAssertEqual(updated.registrations.count, 2)
        XCTAssertEqual(try XCTUnwrap(updated.verificationSnapshot).bubble.frame.minX, 35)
        guard case let .record(record) = updated.value, case let .list(spans) = record["text"], case let .record(span) = spans.first else {
            return XCTFail("Missing registered body span")
        }
        XCTAssertEqual(span["host"]?.asString, updated.registrations[0].id)
        XCTAssertEqual(span["gen"]?.asInt, Int(updated.registrations[0].gen))
        XCTAssertEqual(record["edit"], .null)
        scope.finishPublication(previousCount: count, previousCost: cost)
        XCTAssertEqual(scope.presentation(key: 7, revision: 1), .null)
        XCTAssertTrue(previous.registrations.allSatisfy { scope.registry.entry($0.id) == nil })
        scope.end(token)
        XCTAssertEqual(scope.registry.count, 0)
        XCTAssertTrue(scope.starts.isEmpty)
        XCTAssertTrue(scope.attempts.isEmpty)
        XCTAssertEqual(scope.admissions, 0)
        XCTAssertEqual(scope.retiredIDs, 0)
    }

    func testCountersWithoutGeometryKeepExactAuthoredRegistrationsThroughPublication() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let token = NSObject()
        let mask = try image()
        let original = bubble(text("Original body"), mask: mask)
        let updated = bubble(text("Replacement body"), mask: mask, edited: false, x: 35)

        func check(_ row: ChatLoomTextBubble.Registered, candidate: ChatLoomTextBubble, revision: Int) throws {
            XCTAssertNil(row.verificationSnapshot)
            XCTAssertTrue(row.isValid(in: scope.registry, palette: palette))
            XCTAssertEqual(scope.presentation(key: 7, revision: revision), row.value)
            guard case let .record(record) = row.value else { return XCTFail("Missing authored bubble") }
            let parts = [("text", "t", candidate.body)] + (candidate.time.map { [("time", "d", $0)] } ?? [])
                + (candidate.edit.map { [("edit", "e", $0)] } ?? [])
            XCTAssertEqual(row.registrations.count, parts.count)
            for (registration, (field, suffix, source)) in zip(row.registrations, parts) {
                XCTAssertEqual(registration.id, "\(scope.scope)/7.\(revision).\(suffix)")
                let spans = try XCTUnwrap(record[field]?.asList)
                XCTAssertEqual(spans.count, 1)
                guard case let .record(span) = spans.first else { return XCTFail("Missing authored \(field) span") }
                let expectedText = source.layout.attributedString.string
                XCTAssertEqual(span["host"]?.asString, registration.id)
                XCTAssertEqual(span["gen"]?.asInt, Int(exactly: registration.gen))
                XCTAssertEqual(span["text"]?.asString, expectedText)
                let live = try XCTUnwrap(scope.registry.entry(registration.id))
                XCTAssertEqual(live.generation, registration.gen)
                XCTAssertEqual(live.layout.string as String, expectedText)
                XCTAssertEqual(live.layout.lines.count, try XCTUnwrap(source.legacy).lines.count)
                XCTAssertTrue(zip(live.layout.lines, try XCTUnwrap(source.legacy).lines).allSatisfy { $0.0 === $0.1.line })
            }
            if candidate.edit == nil { XCTAssertEqual(record["edit"], .null) }
            XCTAssertEqual(record["x"], .double(Double(candidate.frame.minX)))
            XCTAssertGreaterThan(row.cost, 0)
        }

        scope.begin(token, key: 7, revision: 1, palette: palette, candidate: .bubble(original))
        let previous = try XCTUnwrap(scope.registration(for: 7))
        try check(previous, candidate: original, revision: 1)
        let previousCount = scope.registry.count
        let previousCost = scope.registry.cost
        XCTAssertEqual(previousCount, 3)
        XCTAssertEqual(previousCost, previous.cost)

        scope.stage([(7, 2)], palette: palette) { _ in .bubble(updated) }
        let next = try XCTUnwrap(scope.registration(for: 7))
        XCTAssertEqual(scope.token(for: 7), ObjectIdentifier(token))
        try check(previous, candidate: original, revision: 1)
        try check(next, candidate: updated, revision: 2)
        XCTAssertTrue(Set(previous.registrations.map(\.gen)).isDisjoint(with: next.registrations.map(\.gen)))
        XCTAssertEqual(scope.registry.count, previousCount + next.registrations.count)
        XCTAssertEqual(scope.registry.cost, previousCost + next.cost)
        XCTAssertEqual(scope.starts, [7: 1])
        XCTAssertEqual(scope.attempts, [7: 2])
        XCTAssertEqual(scope.stagedAttempts, 1)
        XCTAssertEqual(scope.admissions, 2)
        XCTAssertEqual(scope.peakCount, scope.registry.count)
        XCTAssertEqual(scope.peakCost, scope.registry.cost)
        XCTAssertEqual(scope.retiredIDs, 0)

        scope.finishPublication(previousCount: previousCount, previousCost: previousCost)
        XCTAssertEqual(scope.presentation(key: 7, revision: 1), .null)
        XCTAssertTrue(previous.registrations.allSatisfy { scope.registry.entry($0.id) == nil })
        try check(next, candidate: updated, revision: 2)
        XCTAssertEqual(scope.registry.count, 2)
        XCTAssertEqual(scope.registry.cost, next.cost)
        XCTAssertEqual(scope.retiredIDs, 3)

        scope.end(token)
        XCTAssertEqual(scope.presentation(key: 7, revision: 2), .null)
        XCTAssertNil(scope.token(for: 7))
        XCTAssertTrue(next.registrations.allSatisfy { scope.registry.entry($0.id) == nil })
        XCTAssertEqual(scope.registry.count, 0)
        XCTAssertEqual(scope.registry.cost, 0)
        XCTAssertEqual(scope.retiredIDs, 5)
    }

    func testLateEndCannotEraseSameKeyAndRevisionReusedByAnotherPhysicalToken() throws {
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let palette = LoomTheme.light.identity
        let candidate = bubble(text("Same row"), mask: try image())
        let first = NSObject()
        let second = NSObject()
        scope.begin(first, key: 1, revision: 7, palette: palette, candidate: .bubble(candidate))
        let old = try XCTUnwrap(scope.registration(for: 1))
        scope.stage([(1, nil)], palette: palette) { _ in XCTFail("Removed row must not prepare"); return .hosted }
        scope.finishPublication(previousCount: scope.registry.count, previousCost: scope.registry.cost)
        XCTAssertEqual(scope.presentation(key: 1, revision: 7), .null)
        XCTAssertTrue(old.isValid(in: scope.registry, palette: palette))

        scope.begin(second, key: 1, revision: 7, palette: palette, candidate: .bubble(candidate))
        let new = try XCTUnwrap(scope.registration(for: 1))
        XCTAssertEqual(scope.token(for: 1), ObjectIdentifier(second))
        XCTAssertTrue(Set(new.registrations.map(\.id)).isDisjoint(with: old.registrations.map(\.id)))
        scope.end(first)
        scope.end(first)
        XCTAssertEqual(scope.presentation(key: 1, revision: 7), new.value)
        XCTAssertTrue(new.isValid(in: scope.registry, palette: palette))
        XCTAssertTrue(old.registrations.allSatisfy { scope.registry.entry($0.id) == nil })
        scope.end(second)
        XCTAssertEqual(scope.presentation(key: 1, revision: 7), .null)
        XCTAssertEqual(scope.registry.count, 0)
        XCTAssertEqual(scope.registry.cost, 0)
        XCTAssertEqual(scope.retiredIDs, old.registrations.count + new.registrations.count)
    }

    func testIdleEvictionAndDocumentReplacementEndExactPhysicalRegistrations() throws {
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let candidate = bubble(text("A realized row"), mask: try image())
        let document = try drawnDocument()
        var theme = LoomTheme.light
        theme.images = { [weak images = scope.images] in images?.image($0) }
        let key = 35
        var lifetimes: [LoomLazyRowLifetime] = []
        let observeBegin: (LoomLazyRowLifetime) -> Void = { lifetime in
            if lifetime.key == .int(key) { lifetimes.append(lifetime) }
        }
        let view = try boundView(document, scope: scope, theme: theme, frame: CGRect(x: 0, y: 0, width: 240, height: 180), began: observeBegin) { _ in
            .bubble(candidate)
        }
        view.lazyMargin = 0
        view.lazyRefill = 0
        view.lazyKeep = 1
        publish((1 ... 120).map { ($0, 1) }, in: view)
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertNil(scope.token(for: key))
        XCTAssertNotNil(view.runtime.realize(list, row: key - 1))
        let old = try XCTUnwrap(scope.registration(for: key))
        let oldToken = try XCTUnwrap(scope.token(for: key))
        view.updateNow()
        let deadline = Date().addingTimeInterval(2)
        while scope.token(for: key) != nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(scope.token(for: key))
        XCTAssertTrue(old.registrations.allSatisfy { scope.registry.entry($0.id) == nil })

        XCTAssertTrue(view.reveal(id: "m\(key)", animated: false, flash: false))
        let next = try XCTUnwrap(scope.registration(for: key))
        let newToken = try XCTUnwrap(scope.token(for: key))
        XCTAssertNotEqual(newToken, oldToken)
        XCTAssertEqual(scope.starts[key], 2)
        XCTAssertTrue(Set(old.registrations.map(\.id)).isDisjoint(with: next.registrations.map(\.id)))
        let viewRow = try XCTUnwrap(view.element(id: "m\(key)"))
        XCTAssertNotEqual(viewRow.kind, .media)
        let previousIDs = scope.registered.values.flatMap { $0.registrations.map(\.id) }
        let retired = scope.retiredIDs
        var replacement = document
        replacement.title = "Replacement drawn history"
        var context = LoomUIContext(theme: theme, localize: { $0 })
        context.libraries = context.libraries.merged(with: scope.libraries())
        var rebound = false
        view.update(context: context, document: replacement, bindLazyRowResources: { newView in
            XCTAssertTrue(newView === view)
            XCTAssertEqual(scope.registry.count, 0)
            XCTAssertEqual(scope.retiredIDs, retired + previousIDs.count)
            XCTAssertTrue(previousIDs.allSatisfy { scope.registry.entry($0) == nil })
            XCTAssertNil(viewRow.renderObject)
            do {
                try self.bind(newView, scope: scope, palette: theme.identity, began: observeBegin) { _ in .bubble(candidate) }
                rebound = true
            } catch {
                XCTFail("Replacement binding failed: \(error)")
            }
        })
        XCTAssertTrue(rebound)
        XCTAssertTrue(view.reveal(id: "m\(key)", animated: false, flash: false))
        XCTAssertNotEqual(scope.token(for: key), newToken)
        XCTAssertNotEqual(view.element(id: "m\(key)")?.kind, .media)
        XCTAssertTrue(previousIDs.allSatisfy { scope.registry.entry($0) == nil })
        XCTAssertEqual(Set(lifetimes).count, lifetimes.count)
        XCTAssertGreaterThanOrEqual(lifetimes.count, 3)
    }

    func testLookupOnSpeculativeWorkerReturnsEmptyWithoutAffectingThePreparedSpans() throws {
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let candidate = bubble(text("Prepared body"), mask: try image())
        let token = NSObject()
        let palette = LoomTheme.light.identity
        scope.begin(token, key: 1, revision: 4, palette: palette, candidate: .bubble(candidate))
        let libraries = scope.libraries()
        let call = "chatHistoryDrawn.presentation"
        let entry = try XCTUnwrap(scope.registration(for: 1))
        let arguments: [Value] = [.int(1), .int(4)]
        XCTAssertEqual(libraries.callPure(call, arguments), entry.value)
        XCTAssertEqual(libraries.callPure(call, [.int(1), .int(3)]), .null)
        let returned = expectation(description: "speculative lookup")
        DispatchQueue.global().async {
            XCTAssertEqual(libraries.callPure(call, arguments), .null)
            returned.fulfill()
        }
        wait(for: [returned], timeout: 2)
        XCTAssertEqual(scope.attempts, [1: 1])
        XCTAssertTrue(entry.isValid(in: scope.registry, palette: palette))
    }

    func testAnInPlaceBaselineChangeAtTheSameSizeRefreshesTheSameRowKey() throws {
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(capturesVerificationGeometry: true))
        let palette = LoomTheme.light.identity
        let token = NSObject()
        let layout = text("body")
        let candidate = bubble(layout, mask: try image())
        scope.begin(token, key: 1, revision: 1, palette: palette, candidate: .bubble(candidate))
        let original = try XCTUnwrap(scope.registration(for: 1))
        let snapshot = try XCTUnwrap(original.verificationSnapshot)
        XCTAssertEqual(snapshot, ChatLoomTextBubble.VerificationSnapshot(candidate))
        let old = try XCTUnwrap(original.registrations.first)
        let oldOrigins = try XCTUnwrap(scope.registry.entry(old.id)?.layout.origins)
        let firstLine = try XCTUnwrap(layout.lines.first)
        let flush = firstLine.penFlush
        firstLine.penFlush = flush == 0.5 ? 0 : 0.5
        XCTAssertNotEqual(snapshot, ChatLoomTextBubble.VerificationSnapshot(candidate))
        firstLine.penFlush = flush
        firstLine.frame.origin.x += 1
        let remeasured = ChatLoomTextBubble(frame: candidate.frame, fill: candidate.fill, mask: candidate.mask,
                                           slice: candidate.slice, assetScale: candidate.assetScale,
                                           body: .init(layout, drawingSize: candidate.body.drawingSize, origin: candidate.body.origin),
                                           time: candidate.time, edit: candidate.edit, state: candidate.state, read: candidate.read)
        let expected = ChatLoomTextBubble.VerificationSnapshot(remeasured)
        XCTAssertNotEqual(snapshot, expected)
        let count = scope.registry.count
        let cost = scope.registry.cost
        scope.stage([(1, 2)], palette: palette) { _ in .bubble(remeasured) }
        let updated = try XCTUnwrap(scope.registration(for: 1))
        XCTAssertEqual(try XCTUnwrap(updated.verificationSnapshot), expected)
        let next = try XCTUnwrap(updated.registrations.first)
        let newOrigins = try XCTUnwrap(scope.registry.entry(next.id)?.layout.origins)
        XCTAssertNotEqual(next.id, old.id)
        XCTAssertEqual(newOrigins, oldOrigins.map { CGPoint(x: $0.x + 1, y: $0.y) })
        XCTAssertNotNil(scope.registry.entry(old.id))
        scope.finishPublication(previousCount: count, previousCost: cost)
        XCTAssertNil(scope.registry.entry(old.id))
    }

    private func assertRegisteredPaint(_ row: ChatLoomTextBubble.Registered, key: Int, expectedText: String, in view: LoomView) throws {
        let element = try XCTUnwrap(view.element(id: "m\(key)"))
        let registration = try XCTUnwrap(row.registrations.first)
        var body: Element?
        element.forEachDescendant { part in
            guard part.kind == .text, case let .list(spans) = part.style.spans,
                  case let .record(span) = spans.first, span["host"]?.asString == registration.id,
                  span["gen"]?.asInt == Int(exactly: registration.gen),
                  span["text"]?.asString == expectedText else { return }
            body = part
        }
        let text = try XCTUnwrap(body)
        let layer = try XCTUnwrap(text.renderObject as? CALayer)
        let ink = try XCTUnwrap(ChatBubbleLayerProbe.inkBounds(layer))
        let root = try XCTUnwrap(view.layer)
        XCTAssertNotNil(ChatBubbleLayerProbe.visibleRect(layer, local: ink, in: root, viewport: view.bounds))
        let window = try XCTUnwrap(view.window)
        let frame = window.convertToScreen(view.convert(view.rect(of: text).intersection(view.bounds), to: nil))
        let labels = (view.accessibilityChildren() ?? []).compactMap { child -> String? in
            guard let child = child as? NSAccessibilityElement, child.accessibilityRole() == .staticText,
                  child.accessibilityFrame() == frame else { return nil }
            return child.accessibilityLabel()
        }
        XCTAssertTrue(labels.contains(expectedText))
    }

    private func observedCost(_ candidate: ChatLoomTextBubble, palette: Int) throws -> Int {
        let scope = ChatLoomDrawnRows(textOffset: 0)
        let token = NSObject()
        scope.begin(token, key: 1, revision: 1, palette: palette, candidate: .bubble(candidate))
        let row = try XCTUnwrap(scope.registration(for: 1))
        XCTAssertGreaterThan(row.cost, 0)
        XCTAssertEqual(row.cost, scope.registry.cost)
        return row.cost
    }

    func testCommittedLimitsNormalizeAndClampBeforeHalving() {
        for limit in [-3, 0, 1, Int.max] {
            let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: limit, costLimit: limit))
            XCTAssertEqual(scope.committedEntryLimit, limit == Int.max ? ChatLoomDrawnRows.entryLimit / 2 : 0)
            XCTAssertEqual(scope.committedCostLimit, limit == Int.max ? ChatLoomDrawnRows.costLimit / 2 : 0)
        }
    }

    private final class HostedProbe: LoomNativeControl {
        let view = NSView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    func testCountBudgetPreservesInstalledInkAndFitsAReplacementAfterARejectedSibling() throws {
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: 9, measures: true))
        let mask = try image()
        let stable = bubble(text("Stable"), mask: mask, edited: false)
        let initial = bubble(text("Original"), mask: mask, edited: false)
        let replacement = bubble(text("Replacement"), mask: mask, edited: false)
        let rejected = bubble(text("Rejected"), mask: try image(color: 0.5))
        var theme = LoomTheme.light
        theme.images = { [weak images = scope.images] in images?.image($0) }
        let palette = theme.identity
        let view = try boundView(drawnDocument(), scope: scope, theme: theme, frame: CGRect(x: 0, y: 0, width: 240, height: 240)) { key in
            switch key {
            case 1: return .bubble(stable)
            case 2: return .bubble(initial)
            default: return .hosted
            }
        }
        let control = HostedProbe()
        view.media = { element, _ in element.style.image == "chathistory:3" ? control : nil }
        let window = ScaleWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.structuralAnimation = 0
        publish([(1, 1), (2, 1), (3, 1)], in: view)
        let unaffected = try XCTUnwrap(scope.registration(for: 1))
        var previous = try XCTUnwrap(scope.registration(for: 2))
        var previousCandidate = initial
        let token = scope.token(for: 2)
        XCTAssertEqual(scope.registry.count, 4)

        for revision in 2 ... 5 {
            let cost = scope.registry.cost
            let nextCandidate = revision.isMultiple(of: 2) ? replacement : initial
            scope.stage([(3, revision), (2, revision)], palette: palette) { key in
                .bubble(key == 3 ? rejected : nextCandidate)
            }
            let next = try XCTUnwrap(scope.registration(for: 2))
            XCTAssertEqual(scope.registration(for: 1)?.registrations.map(\.id), unaffected.registrations.map(\.id))
            XCTAssertEqual(scope.token(for: 2), token)
            XCTAssertTrue(previous.isValid(in: scope.registry, palette: palette))
            XCTAssertTrue(next.isValid(in: scope.registry, palette: palette))
            XCTAssertEqual(scope.registry.count, 6)
            XCTAssertEqual(scope.peakCount, 6)
            XCTAssertEqual(scope.registry.cost, cost + next.cost)
            XCTAssertEqual(scope.images.count, 1)
            try assertRegisteredPaint(previous, key: 2, expectedText: previousCandidate.body.layout.attributedString.string, in: view)

            publish([(1, 1), (2, revision), (3, revision)], in: view)
            CATransaction.flush()
            try assertRegisteredPaint(unaffected, key: 1, expectedText: stable.body.layout.attributedString.string, in: view)
            try assertRegisteredPaint(next, key: 2, expectedText: nextCandidate.body.layout.attributedString.string, in: view)
            XCTAssertTrue(previous.isValid(in: scope.registry, palette: palette))
            XCTAssertEqual(view.element(id: "m3")?.kind, .media)
            XCTAssertTrue(control.view.window === window)
            XCTAssertFalse(control.view.isHiddenOrHasHiddenAncestor)

            scope.finishPublication(previousCount: 4, previousCost: cost)
            XCTAssertTrue(previous.registrations.allSatisfy { scope.registry.entry($0.id) == nil })
            XCTAssertEqual(scope.registry.count, scope.committedEntryLimit)
            XCTAssertEqual(scope.registry.cost, unaffected.cost + next.cost)
            previous = next
            previousCandidate = nextCandidate
        }
        XCTAssertEqual(scope.textRejects, 4)
        XCTAssertEqual(scope.generationRejects, 0)
        XCTAssertEqual(scope.imageRejects, 0)
        XCTAssertEqual(scope.starts, [1: 1, 2: 1, 3: 1])

        publish([(1, 1), (3, 5)], in: view)
        XCTAssertTrue(previous.registrations.allSatisfy { scope.registry.entry($0.id) == nil })
        publish([(1, 1), (2, 5), (3, 5)], in: view)
        let returned = try XCTUnwrap(scope.registration(for: 2))
        XCTAssertEqual(scope.starts[2], 2)
        XCTAssertNotEqual(returned.registrations.first?.id, previous.registrations.first?.id)
    }

    func testByteBudgetRollsBackAnAdmittedBatchBeforeSpendingItsNewImageName() throws {
        let palette = LoomTheme.light.identity
        let mask = try image()
        let newFill = try image(color: 0.5)
        let stable = bubble(text("Stable"), mask: mask, edited: false)
        let first = bubble(text("AAAAAA"), mask: mask, edited: false)
        let second = bubble(text("BBBBBB"), mask: mask, edited: false)
        let rejected = bubble(text("CCCCCCCCCC"), mask: mask, fill: newFill)
        let stableCost = try observedCost(stable, palette: palette)
        let replacementCost = try observedCost(second, palette: palette)
        let rejectedCost = try observedCost(rejected, palette: palette)
        XCTAssertEqual(try observedCost(first, palette: palette), replacementCost)
        let committed = stableCost + replacementCost
        let hardCost = 2 * committed + 1
        XCTAssertGreaterThan(rejectedCost, replacementCost)
        XCTAssertLessThanOrEqual(rejectedCost, committed)
        XCTAssertLessThanOrEqual(committed + rejectedCost, hardCost)

        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(costLimit: hardCost, imageLimit: 2, measures: true))
        let one = NSObject(), two = NSObject(), three = NSObject()
        scope.begin(one, key: 1, revision: 1, palette: palette, candidate: .bubble(stable))
        scope.begin(two, key: 2, revision: 1, palette: palette, candidate: .bubble(first))
        scope.begin(three, key: 3, revision: 1, palette: palette, candidate: .hosted)
        let unaffected = try XCTUnwrap(scope.registration(for: 1))
        let previous = try XCTUnwrap(scope.registration(for: 2))
        XCTAssertEqual(scope.registry.cost, committed)
        scope.stage([(3, 2), (2, 2)], palette: palette) { key in .bubble(key == 3 ? rejected : second) }
        XCTAssertNil(scope.registration(for: 3))
        XCTAssertEqual(scope.registration(for: 1)?.registrations.map(\.id), unaffected.registrations.map(\.id))
        XCTAssertEqual(scope.textRejects, 1)
        XCTAssertEqual(scope.imageRejects, 0)
        XCTAssertEqual(scope.images.count, 1)
        XCTAssertEqual(scope.registry.count, 6)
        XCTAssertEqual(scope.registry.cost, committed + replacementCost)
        XCTAssertEqual(scope.peakCount, 7)
        XCTAssertEqual(scope.peakCost, committed + rejectedCost)
        for suffix in ["t", "d", "e"] {
            XCTAssertNil(scope.registry.entry("\(scope.scope)/3.3.\(suffix)"))
        }
        XCTAssertTrue(previous.isValid(in: scope.registry, palette: palette))
        scope.finishPublication(previousCount: 4, previousCost: committed)
        XCTAssertTrue(previous.registrations.allSatisfy { scope.registry.entry($0.id) == nil })
        XCTAssertEqual(scope.registry.count, 4)
        XCTAssertEqual(scope.registry.cost, committed)

        scope.end(two)
        scope.end(one)
        XCTAssertGreaterThan(scope.availability, 0)
        scope.stage([(3, 3)], palette: palette) { _ in .bubble(rejected) }
        scope.finishPublication(previousCount: 0, previousCost: 0)
        XCTAssertEqual(scope.images.count, 2)
        XCTAssertEqual(scope.textRejects, 1)
        XCTAssertEqual(scope.registry.count, 3)
        XCTAssertEqual(scope.registry.cost, rejectedCost)
    }

    func testDuplicateBeginDoesNotAttemptTheSamePhysicalRowAgainEvenWhenRejected() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: 9, measures: true))
        let mask = try image()
        let first = bubble(text("First"), mask: mask, edited: false)
        let tooManyEntries = bubble(text("Edited"), mask: mask)
        let one = NSObject(), two = NSObject(), three = NSObject()
        scope.begin(one, key: 1, revision: 1, palette: palette, candidate: .bubble(first))
        scope.begin(two, key: 2, revision: 1, palette: palette, candidate: .bubble(tooManyEntries))
        scope.begin(two, key: 2, revision: 1, palette: palette, candidate: .bubble(first))
        scope.begin(three, key: 3, revision: 1, palette: palette, candidate: .bubble(first))
        XCTAssertEqual(Set(scope.registered.keys), [1, 3])
        XCTAssertEqual(scope.attempts, [1: 1, 2: 1, 3: 1])
        XCTAssertEqual(scope.textRejects, 1)
        XCTAssertEqual(scope.registry.count, 4)
        XCTAssertEqual(scope.peakCount, 4)
        scope.end(one)
        scope.end(two)
        scope.end(three)
        XCTAssertEqual(scope.registry.count, 0)
    }

    func testImageRejectionLeavesTheOldRowAndRecordsThePhysicalPeakBeforeRollback() throws {
        let palette = LoomTheme.light.identity
        let mask = try image()
        let candidate = bubble(text("body"), mask: mask)
        let other = bubble(text("replacement"), mask: try image(color: 0.5), fill: try image(color: 0.25))
        let otherCost = try observedCost(other, palette: palette)
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(imageLimit: 2, measures: true))
        let one = NSObject(), two = NSObject()
        scope.begin(one, key: 1, revision: 1, palette: palette, candidate: .bubble(candidate))
        let live = try XCTUnwrap(scope.registration(for: 1))
        let liveCost = scope.registry.cost
        let liveCount = scope.registry.count
        XCTAssertEqual(scope.images.count, 1)
        scope.begin(two, key: 2, revision: 1, palette: palette, candidate: .bubble(other))
        XCTAssertEqual(scope.imageRejects, 1)
        XCTAssertEqual(scope.textRejects, 0)
        XCTAssertEqual(scope.images.count, 1)
        XCTAssertEqual(scope.registry.count, liveCount)
        XCTAssertEqual(scope.registry.cost, liveCost)
        XCTAssertEqual(scope.peakCount, liveCount + 3)
        XCTAssertEqual(scope.peakCost, liveCost + otherCost)
        XCTAssertNil(scope.registration(for: 2))
        XCTAssertTrue(live.isValid(in: scope.registry, palette: palette))
        for suffix in ["t", "d", "e"] {
            XCTAssertNil(scope.registry.entry("\(scope.scope)/2.2.\(suffix)"))
        }
    }

    func testEachHeightHintReadsOnlyItsOwnRowShape() {
        let hosted = Value.record(LoomRecord(shape: ChatLoomHistoryList.rowShape, values: [.double(35.5), .int(1)]))
        let mixed = Value.record(LoomRecord(shape: ChatLoomHistoryList.drawnRowShape, values: [.double(44), .int(0), .int(1), .int(2), .null]))
        XCTAssertEqual(ChatLoomHistoryList.hintHeight(hosted), 35.5)
        XCTAssertNil(ChatLoomHistoryList.hintHeight(mixed))
        XCTAssertEqual(ChatLoomHistoryList.drawnHintHeight(mixed), 44)
        XCTAssertNil(ChatLoomHistoryList.drawnHintHeight(hosted))
        XCTAssertNil(ChatLoomHistoryList.hintHeight(.record(["h": .double(44)])))
        XCTAssertNil(ChatLoomHistoryList.drawnHintHeight(.record(["h": .int(44), "k": .int(1), "r": .int(2)])))
    }

    func testDrawnRowRecordsCarryATransientInsertSignal() {
        let inserted = Value.record(LoomRecord(shape: ChatLoomHistoryList.drawnRowShape, values: [.double(44), .int(9), .int(3), .int(9), .null]))
        let settled = Value.record(LoomRecord(shape: ChatLoomHistoryList.drawnRowShape, values: [.double(44), .int(0), .int(3), .int(9), .null]))
        XCTAssertEqual(ChatLoomHistoryList.drawnRow(inserted)?.key, 3)
        XCTAssertEqual(ChatLoomHistoryList.drawnRow(inserted)?.revision, 9)
        XCTAssertEqual(ChatLoomHistoryList.drawnInsert(inserted), 9)
        XCTAssertEqual(ChatLoomHistoryList.drawnInsert(settled), 0)
        XCTAssertFalse(ChatLoomHistoryList.drawnMorphs(settled))
        XCTAssertEqual(ChatLoomHistoryList.drawnRowShape.keys, ["h", "ins", "k", "r", "upd"])
    }

    func testDrawnRowRecordsCarryATransientEditMorphLikeTheLegacyUpdateTransition() {
        let morphing = Value.record(LoomRecord(shape: ChatLoomHistoryList.drawnRowShape, values: [.double(44), .int(0), .int(3), .int(9), ChatLoomHistoryList.drawnMorph]))
        XCTAssertTrue(ChatLoomHistoryList.drawnMorphs(morphing))
        XCTAssertEqual(ChatLoomHistoryList.drawnInsert(morphing), 0)
        XCTAssertEqual(ChatLoomHistoryList.drawnRow(morphing)?.revision, 9)
        XCTAssertEqual(ChatLoomHistoryList.drawnHintHeight(morphing), 44)
        let (duration, curve) = LoomCurve.parse(ChatLoomHistoryList.drawnMorph)
        XCTAssertEqual(duration, ChatLoomHistoryModel.duration)
        XCTAssertEqual(curve?.kind, .timing("easeOut"))
    }

    func testTranslationFadesUnmatchedQuoteAtItsOwnFrame() throws {
        let mask = try image()
        let quoteText = "Fields of Silence\nIsle of Prayer"
        func original(opening: String?, width: CGFloat) throws -> ChatLoomTextBubble {
            let quote = TextViewBlockQuoteData(id: 1, colors: PeerNameColors.Colors(main: .red, secondary: nil, tertiary: nil))
            let layouts = (opening.map { [text($0)] } ?? []) + [text(quoteText, width: width, extra: [TextInputAttributes.quote: quote]), text("Closing remarks")]
            let blocks = try XCTUnwrap(ChatLoomDrawnHostText.placeBodyBlocks(count: layouts.count, features: .all, identifiesBlocks: true) { index in
                let layout = layouts[index]
                return (layout, ChatLoomDrawnTextFold(index: index, size: layout.layoutSize, isRevealed: true, canReveal: false,
                                                    wrapped: layout.hasBlockQuotes, mask: nil, arrow: nil))
            })
            let parts = blocks.map { block in
                ChatLoomTextBubble.Text(block.text, drawingSize: block.text.layoutSize, origin: CGPoint(x: 28, y: 8 + block.y), fold: block.fold)
            }
            let base = bubble(layouts[0], mask: mask, edited: false)
            var result = ChatLoomTextBubble(backdrop: base.backdrop, body: parts[0], time: nil, edit: nil, state: nil, read: nil)
            result.extras.parts = parts.dropFirst().enumerated().map { index, part in .init(suffix: "t\(index + 1)", text: part) }
            result.families = .richText
            return result
        }

        let source = try original(opening: "Opening remarks", width: 200)
        let translatedText = "Introduction\n\(quoteText)\nConclusion"
        var translation = bubble(text(translatedText), mask: mask, edited: false)
        let footer = text("Link preview")
        translation.extras.parts = [.init(suffix: "preview", text: .init(footer, drawingSize: footer.layoutSize, origin: CGPoint(x: 28, y: 104)))]

        let scope = ChatLoomDrawnRows(textOffset: 0)
        var theme = LoomTheme.light
        theme.images = { [weak images = scope.images] in images?.image($0) }
        let view = try boundView(drawnDocument(), scope: scope, theme: theme, frame: CGRect(x: 0, y: 0, width: 260, height: 160)) { _ in .bubble(source) }
        view.structuralAnimation = 0

        func publish(_ revision: Int, bubble: ChatLoomTextBubble, morph: Bool) {
            let count = scope.registry.count, cost = scope.registry.cost
            if revision > 1 { scope.stage([(1, revision)], palette: theme.identity) { _ in .bubble(bubble) } }
            let row = LoomRecord(shape: ChatLoomHistoryList.drawnRowShape, values: [
                .double(160), .int(0), .int(1), .int(revision), morph ? ChatLoomHistoryList.drawnMorph : .null
            ])
            view.runtime.set("rows", .list([.record(row)]))
            view.updateNow()
            scope.finishPublication(previousCount: count, previousCost: cost)
        }

        func element(withText expected: String) -> Element? {
            var found: Element?
            view.element(id: "m1")?.forEachDescendant { part in
                if part.kind == .text, case let .record(span) = part.style.spans.asList?.first, span["text"]?.asString == expected {
                    found = part
                }
            }
            return found
        }

        func positionAnimations(_ layer: CALayer) -> [String] {
            (layer.animationKeys() ?? []).filter { (layer.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath?.hasPrefix("position") == true }
        }

        publish(1, bubble: source, morph: false)
        let initial = try XCTUnwrap(element(withText: quoteText))
        let initialLayer = try XCTUnwrap(initial.renderObject as? CALayer)
        let finalFrame = initialLayer.frame
        let quoteID = initial.style.id
        XCTAssertFalse(quoteID.isEmpty)

        publish(2, bubble: translation, morph: true)
        XCTAssertNil(element(withText: quoteText))
        XCTAssertEqual(initialLayer.frame, finalFrame)
        XCTAssertTrue(positionAnimations(initialLayer).isEmpty)
        XCTAssertEqual((initialLayer.animation(forKey: "retire") as? CAPropertyAnimation)?.keyPath, "opacity")
        let plain = try XCTUnwrap(element(withText: translatedText)?.renderObject as? CALayer)
        XCTAssertEqual((plain.animation(forKey: "appear") as? CAPropertyAnimation)?.keyPath, "opacity")
        let preview = try XCTUnwrap(element(withText: "Link preview")?.renderObject as? CALayer)

        publish(3, bubble: source, morph: true)
        XCTAssertEqual((plain.animation(forKey: "retire") as? CAPropertyAnimation)?.keyPath, "opacity")
        let restored = try XCTUnwrap(element(withText: quoteText))
        let restoredLayer = try XCTUnwrap(restored.renderObject as? CALayer)
        XCTAssertEqual(restored.style.id, quoteID)
        XCTAssertFalse(restoredLayer === preview)
        XCTAssertEqual(restoredLayer.frame, finalFrame)
        XCTAssertTrue(positionAnimations(restoredLayer).isEmpty)
        XCTAssertEqual((restoredLayer.animation(forKey: "appear") as? CAPropertyAnimation)?.keyPath, "opacity")

        let moved = try original(opening: nil, width: 110)
        publish(4, bubble: moved, morph: true)
        let surviving = try XCTUnwrap(element(withText: quoteText))
        XCTAssertEqual(surviving.style.id, quoteID)
        XCTAssertTrue(surviving.renderObject === restoredLayer)
        XCTAssertLessThan(restoredLayer.frame.minY, finalFrame.minY)
        XCTAssertFalse(positionAnimations(restoredLayer).isEmpty)
    }

    private final class LinkValue: NSObject {}

    private func families(_ string: NSAttributedString, width: CGFloat = 200) -> ChatLoomBubbleFamilies? {
        let layout = TextViewLayout(string)
        layout.measure(width: width)
        return ChatLoomTextBubble.textFamilies(layout)
    }

    func testFamilyListsRoundTripAndUnknownNamesAreIgnored() {
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "gradient,links"), [.gradient, .links])
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "all"), .all)
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "nope, status"), .status)
        XCTAssertEqual(ChatLoomBubbleFamilies(list: ChatLoomBubbleFamilies.all.list), .all)
        XCTAssertEqual(ChatLoomBubbleFamilies(list: ""), [])
    }

    func testTextFamiliesClassifyLinksAndEntitiesAndRejectEverythingElse() {
        let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black]
        func string(_ extra: [NSAttributedString.Key: Any]) -> NSAttributedString {
            let mutable = NSMutableAttributedString(string: "Family text", attributes: base)
            mutable.addAttributes(extra, range: NSRange(location: 0, length: 6))
            return mutable
        }
        XCTAssertEqual(families(string([:])), [])
        XCTAssertEqual(families(string([.link: LinkValue()])), .links)
        XCTAssertEqual(families(string([TextInputAttributes.bold: true as NSNumber])), .entities)
        XCTAssertEqual(families(string([.strikethroughStyle: true, TextInputAttributes.strikethrough: true as NSNumber])), .entities)
        XCTAssertEqual(families(string([.link: LinkValue(), .underlineStyle: true])), [.links, .entities])
        XCTAssertEqual(families(string([TextInputAttributes.spoiler: true as NSNumber])), .richText)
        XCTAssertEqual(families(string([NSAttributedString.Key("LoomTestUnknownAttribute"): 1])), [])
        let quote = TextViewBlockQuoteData(id: 1, colors: PeerNameColors.Colors(main: .black, secondary: nil, tertiary: nil))
        XCTAssertEqual(families(string([TextInputAttributes.quote: quote])), .richText)
    }

    func testLinkAndEntityHostLayoutsCarryTargetsVouchedValuesAndLegacyDecorations() throws {
        let link = LinkValue()
        let mutable = NSMutableAttributedString(string: "Struck and underlined link", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
        mutable.addAttribute(.strikethroughStyle, value: true, range: NSRange(location: 0, length: 6))
        mutable.addAttribute(.underlineStyle, value: true, range: NSRange(location: 11, length: 10))
        mutable.addAttribute(.link, value: link, range: NSRange(location: 22, length: 4))
        let layout = TextViewLayout(mutable)
        layout.measure(width: 300)
        XCTAssertNil(ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 7))
        XCTAssertNil(ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 7, families: .links))
        let table = ChatLoomTextBubble.links(layout, prefix: "scope/1.1.t")
        XCTAssertEqual(table.ranges.map(\.target), ["scope/1.1.t#0"])
        XCTAssertEqual(table.ranges.first?.range, NSRange(location: 22, length: 4))
        XCTAssertTrue((table.values["scope/1.1.t#0"]?.value as? LinkValue) === link)
        let host = try XCTUnwrap(ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 7,
                                                               families: [.links, .entities], links: table.ranges))
        XCTAssertEqual(host.links.map(\.target), ["scope/1.1.t#0"])
        let line = try XCTUnwrap(layout.lines.first)
        let origin = try XCTUnwrap(host.origins.first)
        var expected: [CGRect] = []
        for strike in line.strikethroughFills {
            expected.append(CGRect(x: origin.x + strike.frame.minX, y: line.frame.minY - strike.frame.height / 2, width: strike.frame.width, height: .borderSize))
        }
        for underline in line.underlineFills {
            expected.append(CGRect(x: origin.x + underline.frame.minX, y: line.frame.minY + 1, width: underline.frame.width, height: .borderSize))
        }
        XCTAssertFalse(expected.isEmpty)
        XCTAssertEqual(host.fills.map(\.rect), expected)
        XCTAssertEqual(host.backgroundFills.map(\.rect), layout.linkStrokeFills.map(\.frame))
    }

    func testExtrasPublishPartsMarksBoxesAndAViewportFill() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let token = NSObject()
        let mask = try image()
        let bar = try image(color: 0.3)
        let icon = try image(color: 0.6)
        let name = text("Alice Bubble")
        let header = text("Reply header")
        var candidate = bubble(text("Body with a sender"), mask: mask, edited: false)
        candidate.fillMode = ChatLoomTextBubble.viewportFill(width: 600, height: 800)
        candidate.extras.parts = [.init(suffix: "n", text: .init(name, drawingSize: name.layoutSize, origin: CGPoint(x: 28, y: 6))),
                                  .init(suffix: "rh", text: .init(header, drawingSize: header.layoutSize, origin: CGPoint(x: 36, y: 22)))]
        candidate.extras.marks = [.init(image: icon, frame: CGRect(x: 90, y: 30, width: 12, height: 10))]
        candidate.extras.boxes = [.init(frame: CGRect(x: 28, y: 20, width: 100, height: 38), color: .systemBlue.withAlphaComponent(0.1), radius: 5,
                                        bar: .init(image: bar, frame: CGRect(x: 0, y: 0, width: 3, height: 38)))]
        candidate.families = [.gradient, .groups, .headers]
        scope.begin(token, key: 4, revision: 1, palette: palette, candidate: .bubble(candidate))
        let row = try XCTUnwrap(scope.registration(for: 4))
        XCTAssertEqual(row.registrations.map { $0.id.components(separatedBy: ".").last }, ["t", "d", "n", "rh"])
        XCTAssertEqual(row.families, [.gradient, .groups, .headers])
        guard case let .record(record) = row.value else { return XCTFail("Missing bubble record") }
        XCTAssertEqual(record["fm"]?.asString, "viewport 0 -30.0 600.0 860.0")
        let parts = try XCTUnwrap(record["parts"]?.asList)
        XCTAssertEqual(parts.count, 2)
        guard case let .record(first) = parts[0], case let .list(spans) = first["s"], case let .record(span) = spans.first else {
            return XCTFail("Missing sender name span")
        }
        XCTAssertEqual(span["host"]?.asString, row.registrations[2].id)
        XCTAssertEqual(first["x"], .double(28))
        let marks = try XCTUnwrap(record["marks"]?.asList)
        guard case let .record(mark) = marks.first, let markName = mark["n"]?.asString else { return XCTFail("Missing mark") }
        XCTAssertTrue(scope.images.image(markName) === icon)
        let boxes = try XCTUnwrap(record["boxes"]?.asList)
        guard case let .record(box) = boxes.first, let barName = box["bi"]?.asString else { return XCTFail("Missing reply box") }
        XCTAssertTrue(scope.images.image(barName) === bar)
        XCTAssertEqual(box["bh"], .double(38))
        XCTAssertEqual(box["r"], .double(5))
        XCTAssertEqual(box["c"]?.asString, ChatLoomTextBubble.color(.systemBlue.withAlphaComponent(0.1)))
        XCTAssertEqual(record["media"]?.asList?.count, 0)
        scope.end(token)
        XCTAssertEqual(scope.registry.count, 0)
    }

    func testShimmerMaskBelongsToTheRealizedRowLease() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0)
        let token = NSObject()
        let mask = try image(color: 0.6)
        var candidate = bubble(text("Pending translation"), mask: try image())
        candidate.extras.shimmer = .init(image: mask, frame: CGRect(x: 20, y: 10, width: 80, height: 12))
        scope.begin(token, key: 11, revision: 1, palette: palette, candidate: .bubble(candidate))
        let row = try XCTUnwrap(scope.registration(for: 11))
        guard case let .record(value) = row.value, case let .record(shimmer) = value["shimmer"] else {
            return XCTFail("Missing drawn shimmer")
        }
        let source = try XCTUnwrap(shimmer["n"]?.asString)
        XCTAssertTrue(scope.images.image(source) === mask)
        XCTAssertTrue(scope.images.isReferenced(source))
        XCTAssertEqual(value["media"]?.asList?.count, 0)
        scope.end(token)
        XCTAssertFalse(scope.images.isReferenced(source))
    }

    func testDisabledFamiliesAndMissingReactionLayoutsDoNotCreateReactionMedia() throws {
        let palette = LoomTheme.light.identity
        var options = ChatLoomDrawnRows.Options(measures: true)
        options.families = [.links]
        let scope = ChatLoomDrawnRows(textOffset: 0, options: options)
        let mask = try image()
        var gradient = bubble(text("Night outgoing"), mask: mask)
        gradient.families = .gradient
        let first = NSObject()
        scope.begin(first, key: 1, revision: 1, palette: palette, candidate: .bubble(gradient))
        XCTAssertNil(scope.registration(for: 1))
        XCTAssertEqual(scope.presentation(key: 1, revision: 1), .null)
        XCTAssertEqual(scope.familyRejects, 1)

        let all = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
        var reactions = bubble(text("With reactions"), mask: mask)
        reactions.families = .reactions
        reactions.extras.reactions = CGRect(x: 28, y: 30, width: 80, height: 24)
        let second = NSObject()
        all.begin(second, key: 2, revision: 1, palette: palette, candidate: .bubble(reactions))
        XCTAssertNil(all.registration(for: 2))
        XCTAssertFalse(all.accepts(reactions))
        all.rowItem = { _ in nil }
        XCTAssertTrue(all.accepts(reactions))
        let third = NSObject()
        all.begin(third, key: 3, revision: 1, palette: palette, candidate: .bubble(reactions))
        let row = try XCTUnwrap(all.registration(for: 3))
        guard case let .record(record) = row.value else { return XCTFail("Missing bubble record") }
        XCTAssertEqual(record["media"]?.asList?.count, 0)
        XCTAssertNil(record["reactions"]?.asList)
        XCTAssertEqual(all.regions(for: 3).count, 0)
        XCTAssertNil(all.mediaControl(source: "chatreactions:3", size: NSSize(width: 80, height: 24)))
        withExtendedLifetime((first, second, third)) {}
    }

    func testLinksResolveThroughTheRealizedRegistration() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(families: .all))
        let token = NSObject()
        let link = LinkValue()
        let mutable = NSMutableAttributedString(string: "Open the docs", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
        mutable.addAttribute(.link, value: link, range: NSRange(location: 9, length: 4))
        let layout = TextViewLayout(mutable)
        layout.measure(width: 200)
        var candidate = bubble(layout, mask: try image(), edited: false)
        candidate.families = .links
        scope.begin(token, key: 5, revision: 1, palette: palette, candidate: .bubble(candidate))
        let row = try XCTUnwrap(scope.registration(for: 5))
        let target = "\(row.registrations[0].id)#0"
        XCTAssertTrue((scope.link(target)?.value as? LinkValue) === link)
        XCTAssertEqual(scope.link(target)?.range, NSRange(location: 9, length: 4))
        XCTAssertEqual(scope.registry.entry(row.registrations[0].id)?.layout.links.map(\.target), [target])
        scope.end(token)
        XCTAssertNil(scope.link(target))
    }

    func testReplyBarImagesAreCachedPerColorsSizeAndScale() throws {
        let blue = NSColor(srgbRed: 0, green: 0.48, blue: 1, alpha: 1)
        let colors = PeerNameColors.Colors(main: blue, secondary: nil, tertiary: nil)
        let first = try XCTUnwrap(ChatLoomReplyBar.image(colors: colors, size: CGSize(width: 3, height: 38), scale: 2))
        XCTAssertTrue(ChatLoomReplyBar.image(colors: colors, size: CGSize(width: 3, height: 38), scale: 2) === first)
        XCTAssertEqual(first.width, 6)
        XCTAssertEqual(first.height, 76)
        let dashed = PeerNameColors.Colors(main: blue, secondary: NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1), tertiary: nil)
        XCTAssertFalse(ChatLoomReplyBar.image(colors: dashed, size: CGSize(width: 3, height: 38), scale: 2) === first)
        XCTAssertFalse(ChatLoomReplyBar.image(colors: colors, size: CGSize(width: 3, height: 38), scale: 1) === first)
        XCTAssertNil(ChatLoomReplyBar.image(colors: colors, size: .zero, scale: 2))
    }

    func testBundledDrawnDocumentDeclaresEveryFamilyField() throws {
        let directory: URL = {
            var packages = URL(fileURLWithPath: #filePath)
            for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
            return packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        }()
        let root = try String(contentsOf: directory.appendingPathComponent("chat.history.list.drawn.loom"), encoding: .utf8)
        let imports = root.components(separatedBy: "\n").compactMap { line -> String? in
            guard line.hasPrefix("import \"./"), line.hasSuffix("\"") else { return nil }
            return String(line.dropFirst("import \"./".count).dropLast())
        }
        XCTAssertTrue(imports.contains("chat.history.drawn.bubble.loom"))
        let source = try ([root] + imports.map { try String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8) }).joined(separator: "\n")
        for field in ["b.fm", "b.boxes", "b.parts", "b.marks", "b.media", "x.bi", "Media(m.s)", "b.reactions", "b.shimmer", "b.typingDots", "c.badges"] {
            XCTAssertTrue(source.contains(field), field)
        }
        _ = try drawnDocument()
    }

    func testPublishedRowUpdateStagesAgainstTheIncomingRowItem() throws {
        let document = try drawnDocument()
        let owner = ChatLoomDrawnRows(textOffset: 0, shape: .direct, options: .init(measures: true))
        let palette = LoomTheme.light
        var context = LoomUIContext(theme: palette, localize: { $0 })
        context.libraries = context.libraries.merged(with: owner.libraries())
        let view = LoomView(document: document, context: context, initialState: ["rows": .list([])],
                            frame: CGRect(x: 0, y: 0, width: 320, height: 120), trust: .app,
                            startsSources: false, rendersInitially: false, hostTextRegistry: owner.registry)
        let list = ChatLoomHistoryList(attaching: view, presentation: TelegramTheme.theme, owner: owner, context: nil)
        XCTAssertTrue(list.bindAttached())
        view.startSources()

        let base = owner.rowItem
        var leasedItems: [(key: Int, item: HostedRowItem?)] = []
        owner.rowItem = { key in
            let item = base?(key)
            leasedItems.append((key, item))
            return item
        }

        let peerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: ._internalFromInt64Value(1))
        let messageId = MessageId(peerId: peerId, namespace: 0, id: 10)
        let entry = ChatHistoryEntry.UnreadEntry(MessageIndex(id: messageId, timestamp: 100), .bubble, TelegramTheme.theme, .init(nil, .init()))
        let text1 = try XCTUnwrap(TextSystem.prepareSingleLine(.initialize(string: "Unread 1", color: .black, font: .normal(.text)), maxWidth: 300))
        let text2 = try XCTUnwrap(TextSystem.prepareSingleLine(.initialize(string: "Unread 2", color: .black, font: .normal(.text)), maxWidth: 300))
        let text3 = try XCTUnwrap(TextSystem.prepareSingleLine(.initialize(string: "Unread 3", color: .black, font: .normal(.text)), maxWidth: 300))
        let item1 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: TelegramTheme.theme, text: text1))
        let item2 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: TelegramTheme.theme, text: text2))
        let item3 = try XCTUnwrap(ChatLoomUnreadRowItem(NSMakeSize(320, 32), entry: entry, presentation: TelegramTheme.theme, text: text3))
        let inserted = HostedRowItem(NSMakeSize(320, 32), stableId: AnyHashable("inserted"))
        let width = ChatLoomHistoryList.DrawnWidth(points: 320, epoch: 1, isSettled: true)

        list.set(newestFirst: [item1], animated: false, drawnWidth: width)
        let key = list.key(for: item1)
        XCTAssertNotNil(owner.token(for: key))
        XCTAssertTrue(leasedItems.last?.item === item1)

        leasedItems.removeAll()
        list.set(newestFirst: [item2], animated: false, drawnWidth: width)
        XCTAssertEqual(owner.stagedAttempts, 1)
        XCTAssertFalse(leasedItems.isEmpty)
        XCTAssertTrue(leasedItems.allSatisfy { $0.key == key && $0.item === item2 })

        leasedItems.removeAll()
        list.set(newestFirst: [inserted, item3], animated: false, drawnWidth: width)
        XCTAssertEqual(owner.stagedAttempts, 2)
        let updatedReads = leasedItems.filter { $0.key == key }
        XCTAssertFalse(updatedReads.isEmpty)
        XCTAssertTrue(updatedReads.allSatisfy { $0.item === item3 })

        list.set(newestFirst: [inserted], animated: false, drawnWidth: width)
        XCTAssertNil(owner.token(for: key))
    }
}

private extension ChatLoomTextBubble {
    init(frame: CGRect, fill: CGImage, mask: CGImage, slice: String, assetScale: CGFloat,
         body: Text, time: Text?, edit: Text?, state: Check?, read: Check?) {
        self.init(backdrop: ChatLoomBubbleBackdrop(frame: frame, fill: fill, mask: mask, slice: slice, assetScale: assetScale),
                  body: body, time: time, edit: edit, state: state, read: read)
    }
}
