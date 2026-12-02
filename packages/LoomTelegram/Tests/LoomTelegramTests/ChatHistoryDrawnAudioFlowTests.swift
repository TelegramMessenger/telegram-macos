import AppKit
import CoreText
import XCTest
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChatHistoryDrawnAudioFlowTests: XCTestCase {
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
        .list([.record(["host": .string("scope/3.1.\(part)"), "gen": .int(7), "text": .string(part)])])
    }

    private func chrome(_ audio: [String: Value], bubble: Bool = true) -> Value {
        var record: [String: Value] = [
            "audio": .record(LoomRecord(audio)),
            "texts": .list([.record(["s": span("d"), "x": .int(150), "y": .int(40)])]),
            "marks": .list([.record(["n": .string("sent"), "x": .int(180), "y": .int(42), "w": .int(9), "h": .int(7)])]),
            "boxes": .list([]),
            "media": .list([])
        ]
        if bubble {
            record["bubble"] = .record(["fill": .string("fill"), "mask": .string("mask"), "direct": .bool(false), "fm": .string("stretch"),
                                        "slice": .string("slice 16 21 15 16"), "assetScale": .double(2),
                                        "x": .int(31), "y": .int(3), "w": .int(200), "h": .int(56)])
        }
        return .record(LoomRecord(record))
    }

    private func voice(live: [String: Value]) -> Value {
        chrome([
            "kind": .string("voice"), "k": .int(3),
            "cx": .int(41), "cy": .int(9), "cw": .int(170), "ch": .int(40),
            "bg": .string("#3390ecff"), "fg": .string("#ffffffff"), "cut": .bool(false),
            "wx": .int(50), "wy": .int(-2), "ww": .int(120), "wh": .int(20),
            "wb": .string("wave-b"), "wf": .string("wave-f"),
            "dx": .int(50), "dy": .int(22), "du": span("du"), "gc": .string("#888888ff"),
            "ux": .int(83), "uy": .int(28), "uc": .string("#3390ecff"),
            "l": .record(["st": .string("icon"), "p": .int(0), "ic": .string("play"), "io": .int(1), "cur": .bool(true), "w": .int(120)])
        ].merging(live) { _, new in new })
    }

    private func file(_ action: String) -> Value {
        chrome([
            "kind": .string("file"), "k": .int(3), "id": .string("3"), "g": .string("scope/3.1"),
            "cx": .int(41), "cy": .int(9), "cw": .int(170), "ch": .int(40),
            "bg": .string("#3390ecff"), "fg": .string("#ffffffff"), "cut": .bool(false),
            "thumb": .bool(false), "ts": .string(""), "top": .int(0),
            "nm": .string("name"), "nx": .int(50), "ny": .int(1), "nw": .int(90), "nh": .int(16),
            "ax": .int(50), "ay": .int(20), "fd": span("fd"), "ff": span("ff"), "gc": .string("#888888ff"),
            "l": .record(["st": .string("remote"), "p": .int(0), "a": .string(action), "at": .string("1 KB / 2 KB")])
        ])
    }

    private func round() -> Value {
        chrome([
            "kind": .string("round"), "k": .int(3), "g": .string("scope/3.1"),
            "cx": .int(41), "cy": .int(9), "cw": .int(200), "ch": .int(200),
            "bg": .string("#3390ecff"), "fg": .string("#ffffffff"), "cut": .bool(false),
            "player": .string("chataudio:player:9"), "ring": .string("#ffffffff"), "mute": .string("mute"),
            "mx": .int(85), "my": .int(10), "px": .int(0), "pc": .string("#00000080"), "pt": .string("#ffffffff"),
            "pph": .int(18), "pty": .double(0.5), "tbg": .string("#00000099"), "tfg": .string("#ffffffff"), "rc": .string("#ffffffcc"),
            "l": .record(["d": .string("0:12"), "mute": .bool(true), "unread": .bool(true)])
        ], bubble: false)
    }

    private func runtime(_ payload: Value) throws -> LoomRuntime {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard arguments.count == 2, arguments[0] == .int(3) else { return .null }
            return payload
        }
        return LoomRuntime(document: try document(), libraries: libraries, trust: .app)
    }

    private func row(_ runtime: LoomRuntime, live: Value? = nil) throws -> Element {
        if let live { runtime.set("live", .record(["3": live])) }
        runtime.set("rows", .list([.record(["h": .double(60), "k": .int(3), "r": .int(1)])]))
        _ = runtime.flush()
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        let realized = try XCTUnwrap(runtime.realize(list, row: 0))
        var tagged: Element?
        realized.forEachDescendant { if $0.style.id == "m3" { tagged = $0 } }
        return try XCTUnwrap(tagged)
    }

    private func descendants(_ element: Element, _ kind: NodeKind) -> [Element] {
        var result: [Element] = []
        element.forEachDescendant { if $0.kind == kind { result.append($0) } }
        return result
    }

    func testVoiceRowDrawsTheButtonWaveformDurationAndUnreadDotInLoom() throws {
        let drawn = try row(runtime(voice(live: [:])))
        XCTAssertEqual(descendants(drawn, .radialProgress).count, 1)
        XCTAssertEqual(descendants(drawn, .media).count, 0)
        let images = descendants(drawn, .image).map(\.style.image)
        XCTAssertTrue(images.contains("wave-b"))
        XCTAssertTrue(images.contains("wave-f"))
        XCTAssertTrue(images.contains("sent"))
        let spans = descendants(drawn, .text).map(\.style.spans)
        XCTAssertTrue(spans.contains(span("du")))
        XCTAssertTrue(spans.contains(span("d")))
        XCTAssertEqual(descendants(drawn, .circle).count, 1)
    }

    func testVoiceLiveStateReplacesTheDurationAndClipsTheWaveform() throws {
        let runtime = try runtime(voice(live: [:]))
        let drawn = try row(runtime, live: .record(["st": .string("icon"), "ic": .string("pause"), "io": .int(0), "cur": .bool(true), "w": .int(40), "d": .string("0:07")]))
        let texts = descendants(drawn, .text)
        XCTAssertTrue(texts.contains { $0.style.text == "0:07" })
        XCTAssertFalse(texts.map(\.style.spans).contains(span("du")))
        var clip: Element?
        drawn.forEachDescendant { if $0.style.width == 40, $0.style.height == 20 { clip = $0 } }
        XCTAssertNotNil(clip)
    }

    func testTheWaveformFillFollowsAScrubWithoutItsProgressAnimation() throws {
        func clip(_ live: [String: Value]) throws -> Element {
            let drawn = try row(runtime(voice(live: [:])), live: .record(live))
            var clip: Element?
            drawn.forEachDescendant { if $0.style.width == 40, $0.style.height == 20 { clip = $0 } }
            return try XCTUnwrap(clip)
        }
        let playing: [String: Value] = ["st": .string("icon"), "ic": .string("pause"), "io": .int(0), "cur": .bool(true), "w": .int(40), "d": .string("0:07")]
        XCTAssertEqual(try clip(playing).style.animation, 0.2)
        var scrubbing = playing
        scrubbing["sc"] = .bool(true)
        XCTAssertEqual(try clip(scrubbing).style.animation, 0)
    }

    func testFileActionFollowsTheLiveStatus() throws {
        let download = try row(runtime(file("download")))
        XCTAssertTrue(descendants(download, .text).map(\.style.spans).contains(span("fd")))
        let finder = try row(runtime(file("finder")))
        XCTAssertTrue(descendants(finder, .text).map(\.style.spans).contains(span("ff")))
        let progress = try row(runtime(file("text")))
        XCTAssertTrue(descendants(progress, .text).contains { $0.style.text == "1 KB / 2 KB" })
        XCTAssertTrue(descendants(progress, .image).map(\.style.image).contains("name"))
    }

    func testOutgoingDocumentControlsStayClickableThroughFetchStatusChanges() throws {
        guard case var .record(payload) = file("download"),
              case var .record(audio)? = payload["audio"],
              case var .record(bubble)? = payload["bubble"] else { return XCTFail("Missing document fixture") }
        audio["cx"] = .int(341)
        bubble["x"] = .int(331)
        let registry = LoomHostText()
        let theme = LoomTheme.dark
        func actionSpan(_ suffix: String, label: String) throws -> (span: Value, linkMidX: CGFloat) {
            let size = "48 KB - "
            let text = NSAttributedString(string: size + label, attributes: [.font: NSFont.systemFont(ofSize: 13)])
            let line = CTLineCreateWithAttributedString(text)
            let range = NSRange(location: size.utf16.count, length: label.utf16.count)
            let layout = try XCTUnwrap(LoomHostTextLayout(lines: [line], origins: [CGPoint(x: 0, y: 13)],
                                                        size: CGSize(width: ceil(CTLineGetTypographicBounds(line, nil, nil, nil)), height: 17),
                                                        lineHeight: 17, string: text, paletteIdentity: theme.identity, supported: true,
                                                        links: [(range: range, target: suffix)]))
            let id = "scope/3.1.\(suffix)"
            let generation = registry.register(id, layout)
            let span: Value = .list([.record(["host": .string(id), "gen": .int(Int(generation)), "text": .string(text.string)])])
            let linkMidX = (CTLineGetOffsetForStringIndex(line, range.location, nil)
                + CTLineGetOffsetForStringIndex(line, NSMaxRange(range), nil)) / 2
            return (span, linkMidX)
        }
        let download = try actionSpan("fd", label: "Download")
        let finder = try actionSpan("ff", label: "Show in Finder")
        audio["fd"] = download.span
        audio["ff"] = finder.span
        payload["audio"] = .record(audio)
        payload["bubble"] = .record(bubble)
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { _ in .record(payload) }
        var context = LoomUIContext(theme: theme, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: try document(), context: context, frame: CGRect(x: 0, y: 0, width: 560, height: 60),
                            trust: .app, rendersInitially: false, hostTextRegistry: registry)
        view.runtime.set("rows", .list([.record(["h": .int(60), "k": .int(3), "r": .int(1)])]))
        view.updateNow()
        var events: [[Value]] = []
        view.onEmit = { name, args in
            if name == "chatAudio" { events.append(args) }
        }
        func click(_ element: Element, x: CGFloat? = nil) throws {
            let frame = view.rect(of: element)
            let point = view.convert(CGPoint(x: x.map { frame.minX + $0 } ?? frame.midX, y: frame.midY), to: nil)
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                 windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            view.mouseDown(with: try event(.leftMouseDown))
            view.mouseUp(with: try event(.leftMouseUp))
        }
        func control(_ kind: NodeKind, spans: Value? = nil) throws -> Element {
            let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
            let row = try XCTUnwrap(list.lazyRows?.first ?? nil)
            return try XCTUnwrap(descendants(row, kind).first { spans == nil || $0.style.spans == spans })
        }
        func update(_ state: String, _ action: String, progress: Double = 0) {
            view.runtime.set("live", .record(["3": .record(["g": .string("scope/3.1"), "st": .string(state), "p": .double(progress),
                                                           "a": .string(action), "at": .string("12 KB / 48 KB")])]))
            view.updateNow()
        }

        try click(control(.radialProgress))
        try click(control(.text, spans: download.span), x: 5)
        try click(control(.text, spans: download.span), x: download.linkMidX)
        XCTAssertEqual(events, [["3", "button"], ["3", "download"]].map { $0.map(Value.string) })

        update("fetching", "text", progress: 0.25)
        let ring = try control(.radialProgress)
        XCTAssertEqual(ring.style.progress, 0.25)
        let rows = try XCTUnwrap(view.runtime.lazyForEaches.first?.lazyRows)
        XCTAssertTrue(descendants(try XCTUnwrap(rows[0]), .text).contains { $0.style.text == "12 KB / 48 KB" })
        try click(ring)

        update("icon", "finder")
        try click(control(.radialProgress))
        try click(control(.text, spans: finder.span), x: finder.linkMidX)
        XCTAssertEqual(events, [["3", "button"], ["3", "download"], ["3", "button"], ["3", "button"], ["3", "finder"]].map { $0.map(Value.string) })
    }

    private func openingFile(_ key: Int) -> Value {
        guard case var .record(payload) = file("download"), case var .record(audio)? = payload["audio"] else { return .null }
        audio["k"] = .int(key)
        audio["id"] = .string("\(key)")
        audio["g"] = .string("scope/\(key).1")
        audio["l"] = .record([:])
        payload["audio"] = .record(audio)
        return .record(payload)
    }

    private func fileStatus(_ key: Int, _ state: String, _ action: String) -> Value {
        .record(["g": .string("scope/\(key).1"), "st": .string(state), "p": .double(0.25), "ic": .string("file"),
                 "a": .string(action), "at": .string("12 KB / 48 KB")])
    }

    private func openFileChat(keys: [Int]) throws -> LoomView {
        let payloads = Dictionary(uniqueKeysWithValues: keys.map { ($0, openingFile($0)) })
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard let key = arguments.first?.asInt else { return .null }
            return payloads[key] ?? .null
        }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let document = try document()
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 560, height: CGFloat(keys.count * 60)), trust: .app)
        view.structuralAnimation = document.meta["structuralAnimation"]?.asDouble ?? 0.2
        XCTAssertEqual(view.structuralAnimation, 0.2)
        let structural = view.structuralAnimation
        view.structuralAnimation = 0
        view.runtime.set("rows", .list(keys.map { .record(["h": .int(60), "k": .int($0), "r": .int(1)]) }))
        view.updateNow()
        view.structuralAnimation = structural
        return view
    }

    private func motions(_ view: LoomView) -> [String] {
        var found: [String] = []
        func visit(_ layer: CALayer) {
            for key in layer.animationKeys() ?? [] {
                let path = (layer.animation(forKey: key) as? CAPropertyAnimation)?.keyPath ?? "transition"
                found.append("\(type(of: layer)).\(key).\(path)")
            }
            layer.sublayers?.forEach(visit)
        }
        view.layer.map(visit)
        return found
    }

    private func rowLayers(_ view: LoomView, _ kind: NodeKind? = nil) -> [CALayer] {
        var layers: [CALayer] = []
        for case let row? in view.runtime.lazyForEaches.first?.lazyRows ?? [] {
            row.forEachDescendant { element in
                guard kind == nil || element.kind == kind, element.style.opacity == 1, let layer = element.renderObject as? CALayer else { return }
                layers.append(layer)
            }
        }
        return layers
    }

    private func publishFirstStatus(_ live: [String: Value], on view: LoomView) {
        let structural = view.structuralAnimation
        view.structuralAnimation = 0
        view.runtime.set("live", .record(LoomRecord(live)))
        view.updateNow()
        view.structuralAnimation = structural
    }

    func testFileRowsOpenAtFullOpacityAndTheirFirstStatusAppearsWithoutAFade() throws {
        let keys = [3, 4, 5]
        let view = try openFileChat(keys: keys)
        XCTAssertEqual(view.runtime.lazyForEaches.first?.lazyRows?.compactMap { $0 }.count, keys.count)
        XCTAssertEqual(motions(view), [])
        XCTAssertFalse(rowLayers(view).isEmpty)
        XCTAssertTrue(rowLayers(view).allSatisfy { $0.opacity == 1 })
        XCTAssertTrue(rowLayers(view, .radialProgress).isEmpty)

        var live = Dictionary(uniqueKeysWithValues: keys.map { ("\($0)", fileStatus($0, "remote", "download")) })
        publishFirstStatus(live, on: view)
        XCTAssertEqual(rowLayers(view, .radialProgress).count, keys.count)
        XCTAssertEqual(motions(view), [])
        XCTAssertTrue(rowLayers(view).allSatisfy { $0.opacity == 1 })

        live["4"] = fileStatus(4, "fetching", "text")
        view.runtime.set("live", .record(LoomRecord(live)))
        view.updateNow()
        let fades = motions(view).filter { $0.hasSuffix(".opacity") }
        XCTAssertEqual(fades.count, 2, "\(fades)")
        XCTAssertTrue(fades.contains { $0.hasSuffix(".appear.opacity") }, "\(fades)")
        XCTAssertTrue(fades.contains { $0.hasSuffix(".retire.opacity") }, "\(fades)")
    }

    func testAFileStatusPublishedUnderTheStructuralAnimationFadesItsDownloadCircleIn() throws {
        let view = try openFileChat(keys: [3])
        view.runtime.set("live", .record(["3": fileStatus(3, "remote", "download")]))
        view.updateNow()
        let circle = try XCTUnwrap(rowLayers(view, .radialProgress).first)
        XCTAssertEqual((circle.animation(forKey: "appear") as? CABasicAnimation)?.keyPath, "opacity")
    }

    func testRoundVideoHostsOnlyThePlayerAndDrawsThePillWithoutABubble() throws {
        let drawn = try row(runtime(round()))
        let media = descendants(drawn, .media)
        XCTAssertEqual(media.map(\.style.image), ["chataudio:player:9"])
        XCTAssertFalse(descendants(drawn, .image).map(\.style.image).contains("fill"))
        XCTAssertTrue(descendants(drawn, .image).map(\.style.image).contains("mute"))
        XCTAssertTrue(descendants(drawn, .text).contains { $0.style.text == "0:12" })
    }

    func testRoundVideoPauseForcesThePlaybackRingToItsReportedPosition() throws {
        let runtime = try runtime(round())
        XCTAssertTrue(descendants(try row(runtime), .radialProgress).isEmpty)

        for (progress, paused, elapsed) in [(0.25, false, "0:03"), (0.25, true, "0:03"), (0.5, false, "0:06")] {
            var live: [String: Value] = [
                "g": .string("scope/3.1"), "ring": .double(progress),
                "d": .string(elapsed), "mute": .bool(paused),
            ]
            if paused { live["ringForce"] = .bool(true) }
            let drawn = try row(runtime, live: .record(live))
            let ring = try XCTUnwrap(descendants(drawn, .radialProgress).first)
            XCTAssertEqual(ring.style.text, "impossible")
            XCTAssertEqual(ring.style.progress, progress)
            XCTAssertEqual(ring.style.force, paused)
            XCTAssertFalse(ring.style.animated)
            XCTAssertEqual(descendants(drawn, .image).contains { $0.style.image == "mute" }, paused)
            XCTAssertTrue(descendants(drawn, .text).contains { $0.style.text == elapsed })
        }
    }

    func testRoundVideoCompletesAndFadesTheExistingDownloadRadial() throws {
        let runtime = try runtime(round())
        let scope: [String: Value] = ["g": .string("scope/3.1")]

        func radial(_ status: [String: Value]) throws -> Element? {
            let record = scope.merging(status) { _, value in value }
            return descendants(try row(runtime, live: .record(record)), .radialProgress).first
        }

        XCTAssertNil(try radial([:]))
        let loading = try XCTUnwrap(radial(["st": .string("fetching"), "p": .double(0.35)]))
        XCTAssertEqual(loading.style.progress, 0.35)
        XCTAssertEqual(loading.style.opacity, 1)
        XCTAssertTrue(loading.style.animated)
        XCTAssertNil(loading.style.keyframes?.values["opacity"])

        let completion: [String: Value] = ["st": .string("fetching"), "p": .double(1), "completeAt": .double(10)]
        let fading = try XCTUnwrap(radial(completion))
        XCTAssertTrue(fading === loading)
        XCTAssertEqual(fading.style.progress, 1)
        XCTAssertEqual(fading.style.opacity, 0)
        XCTAssertFalse(fading.style.animated)
        XCTAssertEqual(fading.style.keyframes?.values["opacity"], [1, 0])
        XCTAssertEqual(fading.style.keyframes?.curve, "linear")
        XCTAssertEqual(fading.style.keyframes?.duration, 0.25)
        XCTAssertEqual(fading.style.keyframes?.since, 10)
        XCTAssertTrue(try radial(completion) === fading)
        XCTAssertNil(try radial([:]))

        let cancelled = try XCTUnwrap(radial(["st": .string("remote")]))
        XCTAssertEqual(cancelled.style.opacity, 1)
        XCTAssertNil(cancelled.style.keyframes?.values["opacity"])
        let spoiler = try XCTUnwrap(radial(["st": .string("play"), "badge": .bool(true), "bi": .string("badge")]))
        XCTAssertEqual(spoiler.style.text, "play")
        XCTAssertEqual(spoiler.style.opacity, 1)
        XCTAssertNil(spoiler.style.keyframes?.values["opacity"])
    }

    private func music(_ bars: String?) -> Value {
        var live: [String: Value] = [:]
        if let bars { live["bars"] = .string(bars) }
        return chrome([
            "kind": .string("music"), "k": .int(3),
            "cx": .int(41), "cy": .int(9), "cw": .int(170), "ch": .int(40),
            "bg": .string("#3390ecff"), "fg": .string("#ffffffff"), "cut": .bool(false),
            "ph": .string("placeholder"), "cover": .string("cover"),
            "nx": .int(50), "ny": .int(2), "dx": .int(50), "dy": .int(22), "mn": span("mn"), "du": span("du"),
            "bd": .list([.double(0.3), .double(0.35), .double(0.4), .double(0.45)]), "bc": .string("#00000080"),
            "l": .record(LoomRecord(live))
        ])
    }

    func testMusicBarsAreLoomRectsOnlyWhilePlayingOrPaused() throws {
        let idle = try row(runtime(music(nil)))
        XCTAssertEqual(descendants(idle, .rect).count, 0)
        XCTAssertEqual(descendants(idle, .media).count, 0)
        XCTAssertTrue(descendants(idle, .image).map(\.style.image).contains("cover"))
        let playing = try row(runtime(music("playing")))
        XCTAssertEqual(descendants(playing, .rect).count, 4)
        XCTAssertEqual(descendants(playing, .media).count, 0)
        let paused = try row(runtime(music("paused")))
        XCTAssertEqual(descendants(paused, .rect).count, 4)
    }

    func testLoadingCaptionTextUsesTheShimmerMask() throws {
        let payload: Value = {
            guard case var .record(record) = voice(live: [:]) else { return .null }
            record["texts"] = .list([.record(["s": span("t"), "x": .int(42), "y": .int(60), "sh": .bool(true)])])
            return .record(record)
        }()
        let drawn = try row(runtime(payload))
        let caption = try XCTUnwrap(descendants(drawn, .text).first { $0.style.spans == span("t") })
        XCTAssertNotEqual(caption.style.mask, .null)
    }

    func testGroupedDocumentsDrawEverySlotWithItsOwnLiveState() throws {
        func slot(_ index: Int, action: String) -> Value {
            .record([
                "kind": .string("file"), "id": .string("3/\(index)"), "k": .int(3),
                "cx": .int(41), "cy": .int(9 + index * 48), "cw": .int(170), "ch": .int(40),
                "bg": .string("#3390ecff"), "fg": .string("#ffffffff"), "cut": .bool(false),
                "thumb": .bool(false), "ts": .string(""), "top": .int(0),
                "nm": .string("name\(index)"), "nx": .int(50), "ny": .int(1), "nw": .int(90), "nh": .int(16),
                "ax": .int(50), "ay": .int(20), "fd": span("fd\(index)"), "ff": span("ff\(index)"), "gc": .string("#888888ff"),
                "l": .record(["st": .string("remote"), "a": .string(action)])
            ])
        }
        let payload = chrome(["kind": .string("group"), "k": .int(3), "g": .string("scope/3.1"), "slots": .list([slot(0, action: "download"), slot(1, action: "download")])])
        let runtime = try runtime(payload)
        runtime.set("live", .record(["3/1": .record(["g": .string("scope/3.1"), "st": .string("icon"), "a": .string("finder")])]))
        let drawn = try row(runtime)
        let spans = descendants(drawn, .text).map(\.style.spans)
        XCTAssertTrue(spans.contains(span("fd0")))
        XCTAssertTrue(spans.contains(span("ff1")))
        XCTAssertFalse(spans.contains(span("fd1")))
        let names = descendants(drawn, .image).map(\.style.image)
        XCTAssertTrue(names.contains("name0") && names.contains("name1"))
    }
}
