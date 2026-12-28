import AppKit
import XCTest
import LoomTelegram
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI
@testable import LoomTools

func uiFixture(_ name: String) throws -> String {
    try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/\(name).loom"), encoding: .utf8)
}

final class FakeImageSource: LoomImageSource {
    struct Load {
        let name: String
        let size: CGSize
        let scale: CGFloat
        let update: (CGImage?, Bool) -> Void
    }

    var synchronous = true
    var keepsShown = false
    var shown: [CGImage?] = []
    var loads: [Load] = []
    var cancelled: [String] = []
    var live = 0

    func handles(_ name: String) -> Bool { name.hasPrefix("peer:") }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loads.append(Load(name: name, size: size, scale: scale, update: update))
        live += 1
        shown.append(LoomImageLoad.shownImage)
        if synchronous {
            update(FakeImageSource.image(name), false)
        } else if keepsShown, let image = LoomImageLoad.shownImage {
            update(image, false)
        }
        return LoomImageRequest { [weak self] in
            self?.cancelled.append(name)
            self?.live -= 1
        }
    }

    private static var images: [String: CGImage] = [:]

    static func image(_ name: String) -> CGImage {
        if let image = images[name] { return image }
        let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: CGFloat(name.count % 7) / 7, green: 0.5, blue: 0.5, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let image = ctx.makeImage()!
        images[name] = image
        return image
    }
}

final class ImageSourceTests: XCTestCase {
    let single = """
    state name = "peer:1"
    state show = true
    VStack { if show { Image(name).frame(width: 32, height: 32).id("photo") } }
    """

    func imageLayers(_ view: LoomView) -> [CALayer] {
        let images = view.elements(where: { $0.kind == .image })
        let layers: [CALayer]
        if images.contains(where: { $0.style.id == "photo" }) {
            layers = paintLayers(view, "photo")
        } else {
            layers = ["deleteSelected", "forwardSelected"].flatMap { paintLayers(view, $0) }.filter { $0.contents != nil }
        }
        XCTAssertEqual(layers.count, images.count)
        return layers.filter { $0.superlayer != nil }
    }

    func make(_ source: String, _ images: LoomImageSource?, height: CGFloat = 300) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: height), images: images)
        view.updateNow()
        return view
    }

    func testCachedImageShowsInTheFirstFrame() throws {
        LoomCaches.purge()
        let source = FakeImageSource()
        let view = try make(single, source)
        let layers = imageLayers(view)
        XCTAssertEqual(layers.count, 1)
        XCTAssertTrue(try XCTUnwrap(layers.first?.contents) as AnyObject === FakeImageSource.image("peer:1"))
        XCTAssertEqual(source.loads.count, 1)
        XCTAssertEqual(try XCTUnwrap(source.loads.first).size, CGSize(width: 32, height: 32))
        XCTAssertFalse(ImageLayer.cache.keys.contains { $0.name.hasPrefix("peer:") }, "source images stay out of the shared registry cache")
    }

    func testPeerMediaSelectionKeepsItsImageLayersWhenTheProfilePaletteClears() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let bundle = packages.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.media.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: bundle, profile: .telegram))
        let images = FakeImageSource()
        var theme = LoomTheme.light
        let registered = ["theme:Icon_MessageActionPanelDelete:text", "theme:Icon_MessageActionPanelForward:text"]
        let tinted = ["theme:Icon_MessageActionPanelDelete:white", "theme:Icon_MessageActionPanelForward:white"]
        theme.images = { (registered + tinted).contains($0) ? FakeImageSource.image($0) : nil }
        var context = LoomUIContext(theme: theme, localize: { $0 })
        var publish: ((Value) -> Void)?
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("media.profile") { _, _, update in
            publish = update
            return { publish = nil }
        }
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 420, height: 600), images: images, trust: .app, startsSources: false, rendersInitially: false)
        view.startSources()
        view.structuralAnimation = 0.2

        let profileSurface = Value.record([
            "background": .list([.double(0.18), .double(0.32), .double(0.52)]),
            "foreground": .string("#ffffffff"), "secondary": .string("#c1bfd9ff"),
        ])
        func show(surface: Value) {
            publish?(.record([
                "tabCandidates": .list([.record(["id": .int(-1), "exists": .bool(true), "loaded": .bool(true)])]),
                "profile": .bool(true), "mode": .int(-1),
                "hasMessageSelection": .bool(true), "selected": .int(1), "canDelete": .bool(true), "canForward": .bool(true),
                "surface": surface,
            ]))
            view.updateNow()
        }

        show(surface: profileSurface)
        let originalLayers = imageLayers(view)
        XCTAssertEqual(originalLayers.count, 2)
        XCTAssertTrue(images.loads.isEmpty)
        for (layer, name) in zip(originalLayers, tinted) {
            let image = FakeImageSource.image(name)
            XCTAssertTrue(try XCTUnwrap(layer.contents) as AnyObject === image)
            XCTAssertEqual(layer.bounds.size, CGSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2))
        }

        show(surface: .null)
        let currentLayers = imageLayers(view)
        XCTAssertEqual(currentLayers.count, 2)
        for (index, pair) in zip(originalLayers, currentLayers).enumerated() {
            let (original, current) = pair
            XCTAssertTrue(current === original)
            XCTAssertNil(original.animation(forKey: "retire"))
            XCTAssertNotNil(current.superlayer)
            let image = try XCTUnwrap(current.contents)
            let expected = FakeImageSource.image(registered[index])
            XCTAssertTrue(image as AnyObject === expected)
            XCTAssertEqual(current.bounds.size, CGSize(width: CGFloat(expected.width) / 2, height: CGFloat(expected.height) / 2))
        }
    }

    func testLateImageArrivesAndFades() throws {
        let source = FakeImageSource()
        source.synchronous = false
        let view = try make(single, source)
        let layer = try XCTUnwrap(imageLayers(view).first)
        XCTAssertNil(layer.contents)
        try XCTUnwrap(source.loads.first).update(FakeImageSource.image("peer:1"), true)
        XCTAssertTrue(try XCTUnwrap(layer.contents) as AnyObject === FakeImageSource.image("peer:1"))
        XCTAssertNotNil(layer.animation(forKey: "contents"))
        try XCTUnwrap(source.loads.first).update(FakeImageSource.image("peer:photo"), false)
        XCTAssertTrue(try XCTUnwrap(layer.contents) as AnyObject === FakeImageSource.image("peer:photo"), "a source may deliver again, for example a photo after the letters")
    }

    func testSourceSeesTheShownImageAndCanKeepItUntilTheNextArrives() throws {
        let source = FakeImageSource()
        let view = try make(single, source)
        let layer = try XCTUnwrap(imageLayers(view).first)
        source.synchronous = false
        source.keepsShown = true
        view.setAndUpdate("name", .string("peer:22"))
        XCTAssertNil(try XCTUnwrap(source.shown.first))
        XCTAssertTrue(try XCTUnwrap(source.shown.dropFirst().first) === FakeImageSource.image("peer:1"))
        XCTAssertNil(LoomImageLoad.shownImage)
        XCTAssertTrue(try XCTUnwrap(layer.contents) as AnyObject === FakeImageSource.image("peer:1"), "no blank frame while the next image renders")
        try XCTUnwrap(source.loads.dropFirst().first).update(FakeImageSource.image("peer:22"), false)
        XCTAssertTrue(try XCTUnwrap(layer.contents) as AnyObject === FakeImageSource.image("peer:22"))
        source.keepsShown = false
        view.setAndUpdate("name", .string("peer:333"))
        XCTAssertNil(layer.contents, "a source that does not deliver the shown image still clears it")
    }

    func testNameChangeCancelsAndIgnoresTheOldRequest() throws {
        let source = FakeImageSource()
        source.synchronous = false
        let view = try make(single, source)
        view.setAndUpdate("name", .string("peer:22"))
        XCTAssertEqual(source.cancelled, ["peer:1"])
        XCTAssertEqual(source.loads.map(\.name), ["peer:1", "peer:22"])
        let layer = try XCTUnwrap(imageLayers(view).first)
        try XCTUnwrap(source.loads.first).update(FakeImageSource.image("peer:1"), false)
        XCTAssertNil(layer.contents, "a cancelled request cannot paint")
        try XCTUnwrap(source.loads.dropFirst().first).update(FakeImageSource.image("peer:22"), false)
        XCTAssertTrue(try XCTUnwrap(layer.contents) as AnyObject === FakeImageSource.image("peer:22"))
    }

    func testRemovedImageCancelsItsRequest() throws {
        let source = FakeImageSource()
        let view = try make(single, source)
        XCTAssertEqual(source.live, 1)
        view.setAndUpdate("show", .bool(false))
        XCTAssertEqual(source.live, 0)
        XCTAssertEqual(source.cancelled, ["peer:1"])
    }

    func testRetiredImageEndsItsRequestWhenItsFadeEnds() throws {
        let source = FakeImageSource()
        let view = try make(single, source)
        let layer = try XCTUnwrap(imageLayers(view).first)
        view.runtime.set("show", .bool(false))
        view.updateForReorder(animation: 0.1, curve: nil)
        XCTAssertNotNil(layer.animation(forKey: "retire"))
        XCTAssertEqual(source.live, 1, "the image stays while it fades out")
        let deadline = Date().addingTimeInterval(2)
        while layer.superlayer != nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertNil(layer.superlayer)
        XCTAssertEqual(source.live, 0, "the request ends with the fade, not when Core Animation frees the layer")
        XCTAssertEqual(source.cancelled, ["peer:1"])
    }

    func testThemeSwitchKeepsTheImageUntilTheNewOneArrives() throws {
        let source = FakeImageSource()
        let view = try make(single, source)
        source.synchronous = false
        view.theme = .dark
        let layer = try XCTUnwrap(imageLayers(view).first)
        XCTAssertTrue(try XCTUnwrap(layer.contents) as AnyObject === FakeImageSource.image("peer:1"), "no blank frame while the source reloads")
        XCTAssertTrue(view.renderer.imageHandoff.isEmpty)
        source.loads.last!.update(FakeImageSource.image("peer:dark"), false)
        XCTAssertTrue(try XCTUnwrap(layer.contents) as AnyObject === FakeImageSource.image("peer:dark"))
    }

    func testNamesTheSourceDoesNotOwnUseTheRegistry() throws {
        let source = FakeImageSource()
        var theme = LoomTheme.light
        let icon = FakeImageSource.image("icon")
        theme.images = { $0 == "icon.x" ? icon : nil }
        let view = LoomView(document: try LoomCompiler.compile("VStack { Image(\"icon.x\").id(\"photo\") }"), theme: theme, frame: NSRect(x: 0, y: 0, width: 200, height: 200), images: source)
        view.updateNow()
        XCTAssertTrue(source.loads.isEmpty)
        XCTAssertTrue(try XCTUnwrap(imageLayers(view).first?.contents) as AnyObject === icon)
    }

    func testSourceSetLaterRepaints() throws {
        let view = try make(single, nil)
        let source = FakeImageSource()
        view.images = source
        XCTAssertTrue(try XCTUnwrap(imageLayers(view).first?.contents) as AnyObject === FakeImageSource.image("peer:1"))
    }

    func pumpIdle(_ view: LoomView) {
        for _ in 0..<20 { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
    }

    func testFlattenedRowsKeepOneImageLayerOverTheBitmap() throws {
        let source = FakeImageSource()
        let view = try make(uiFixture("image-list"), source, height: 600)
        pumpIdle(view)
        var rows = 0
        func visit(_ e: Element) {
            if e.kind == .hstack, e.layoutParent?.kind == .list, let flat = e.renderObject as? FlatLayer, flat.superlayer != nil {
                rows += 1
                let images = (flat.sublayers ?? []).compactMap { $0 as? ImageLayer }
                XCTAssertEqual(images.count, 1)
                XCTAssertEqual(images.first?.frame, CGRect(x: 14, y: 7, width: 36, height: 36))
                XCTAssertNotNil(images.first?.contents)
                return
            }
            e.children.forEach(visit)
        }
        visit(view.runtime.root)
        XCTAssertGreaterThan(rows, 10)
        XCTAssertEqual(source.live, rows, "one request per live row")
    }

    func testFlattenedSiblingAfterASourceImageDrawsAboveIt() throws {
        let source = FakeImageSource()
        let view = try make(uiFixture("image-online"), source, height: 300)
        pumpIdle(view)
        var rows: [FlatLayer] = []
        func visit(_ e: Element) {
            if e.layoutParent?.kind == .list, let flat = e.renderObject as? FlatLayer { rows.append(flat); return }
            e.children.forEach(visit)
        }
        visit(view.runtime.root)
        XCTAssertEqual(rows.count, 3)
        let dotImages = rows.compactMap { $0.sublayers?.first { $0 is FlatLayer }?.contents as CFTypeRef? }
        XCTAssertEqual(dotImages.count, 2)
        XCTAssertTrue(dotImages.first === dotImages.last, "rows with the same dot share one bitmap")
        for (i, flat) in rows.enumerated() {
            let subs = flat.sublayers ?? []
            let image = try XCTUnwrap(subs.firstIndex { $0 is ImageLayer })
            let dots = subs.indices.filter { subs[$0] is FlatLayer }
            if i == 1 {
                XCTAssertTrue(dots.isEmpty, "a row without an overlapping sibling keeps one bitmap")
                continue
            }
            let scale = 2
            let w = Int(flat.bounds.width) * scale, h = Int(flat.bounds.height) * scale
            var px = [UInt32](repeating: 0, count: w * h)
            px.withUnsafeMutableBytes { b in
                let ctx = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
                if !flat.isGeometryFlipped && !(flat.superlayer?.contentsAreFlipped() ?? false) {
                    ctx.translateBy(x: 0, y: flat.bounds.height)
                    ctx.scaleBy(x: 1, y: -1)
                }
                flat.render(in: ctx)
            }
            func pixel(_ x: Int, _ y: Int) -> UInt32 { px[(h - 1 - y * scale) * w + x * scale] }
            let red = pixel(44, 41)
            XCTAssertEqual((red >> 16) & 0xff, 0xff, String(format: "dot centre %08x", red))
            XCTAssertLessThan((red >> 8) & 0xff, 0x20, String(format: "dot centre %08x", red))
            XCTAssertEqual(dots.count, 1)
            guard let dot = dots.first else { continue }
            XCTAssertGreaterThan(dot, image, "the dot is above the avatar")
            XCTAssertEqual(subs[dot].frame, CGRect(x: 38, y: 35, width: 12, height: 12))
            XCTAssertNotNil(subs[dot].contents)
        }
    }

    func testFlatPlanKeepsDocumentOrderAroundLiftedLayers() {
        let ink = CGColor(gray: 0, alpha: 1)
        func fill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> DrawOp { .fill(CGRect(x: x, y: y, width: w, height: h), ink, 0, ellipse: false) }
        var plan = FlatPlan()
        plan.append(fill(0, 0, 300, 60))
        plan.lift(CGRect(x: 10, y: 10, width: 40, height: 40))
        plan.append(fill(60, 10, 100, 20))
        plan.append(fill(40, 40, 12, 12))
        plan.append(fill(51, 45, 20, 4))
        plan.append(fill(50, 0, 10, 10))
        plan.lift(CGRect(x: 200, y: 10, width: 40, height: 40))
        plan.append(fill(230, 40, 12, 12))
        plan.append(fill(66, 46, 2, 2))
        XCTAssertEqual(plan.ops.map(\.rect), [CGRect(x: 0, y: 0, width: 300, height: 60), CGRect(x: 60, y: 10, width: 100, height: 20), CGRect(x: 50, y: 0, width: 10, height: 10)])
        XCTAssertEqual(plan.overlays.map { $0.map(\.rect) }, [
            [CGRect(x: 40, y: 40, width: 12, height: 12), CGRect(x: 51, y: 45, width: 20, height: 4), CGRect(x: 66, y: 46, width: 2, height: 2)],
            [CGRect(x: 230, y: 40, width: 12, height: 12)],
        ])
    }

    func census(_ view: LoomView) -> (rows: Int, flats: Int, images: Int, attachedImages: Int) {
        var rows = 0, flats = 0, images = 0, attached = 0
        func visit(_ e: Element) {
            if e.kind == .hstack, e.layoutParent?.kind == .list {
                if e.rendered { rows += 1 }
                if e.renderObject is FlatLayer { flats += 1 }
            }
            if let l = e.renderObject as? ImageLayer {
                images += 1
                if l.superlayer is FlatLayer, l.superlayer?.superlayer != nil { attached += 1 }
            }
            e.children.forEach(visit)
        }
        visit(view.runtime.root)
        return (rows, flats, images, attached)
    }

    func testScrollingAwayReleasesRequestsAndLayers() throws {
        let source = FakeImageSource()
        let view = try make(uiFixture("image-list"), source, height: 600)
        pumpIdle(view)
        let scroll = view.firstScroll()!
        for step in [900.0, -900] {
            for _ in 0..<40 {
                view.scroll(scroll, by: CGFloat(step))
                pumpIdle(view)
                let c = census(view)
                XCTAssertEqual(source.live, c.rows, "a request lives exactly as long as its row")
                XCTAssertEqual(c.images, c.rows, "one image layer per row")
                XCTAssertEqual(c.attachedImages, c.rows, "every image layer sits on its row's bitmap")
                XCTAssertEqual(c.flats, c.rows)
            }
        }
        XCTAssertGreaterThan(source.cancelled.count, 100)
        XCTAssertTrue(view.renderer.imageHandoff.isEmpty)
    }
}

final class TrustedFirstRenderTests: XCTestCase {
    func testAppFunctionsResolveAtFirstRender() throws {
        let libraries = LoomLibraries.standard.merged(with: LoomLibraries([LoomLibrary(name: "proxy", summary: "", functions: [LoomFunction("link", ["kind", "host", "port", "secret", "username", "password"], access: .app, summary: "")])]))
        libraries.implement("proxy.link") { args in .string("tg://socks?server=" + (args.dropFirst().first?.text ?? "")) }
        let source = """
        import proxy
        state host = "1.2.3.4"
        VStack { if proxy.link("socks5", host, "1080", "", "", "") != "" { Image("proxyqr:" + proxy.link("socks5", host, "1080", "", "", "")) } }
        """
        let document = try LoomCompiler.compile(source, prelude: nil, libraries: libraries, trust: .app)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let images = FakeImageSource()
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 300, height: 300), images: images, trust: .app)
        var names: [String] = []
        func visit(_ e: Element) { if e.kind == .image { names.append(e.style.image) }; e.children.forEach(visit) }
        visit(view.runtime.root)
        XCTAssertEqual(names, ["proxyqr:tg://socks?server=1.2.3.4"])
    }
}

final class ScrollMarksTests: XCTestCase {
    func testStableChatRows() throws { try check("ChatListUI", "chatlist.list", prefix: "c") }
    func testStableChatHistoryRows() throws { try check("ChatUI", "chat.history.list.drawn", prefix: "m") }

    private func check(_ package: String, _ screen: String, prefix: String) throws {
        let saved = LoomRustPage.isOn
        LoomRustPage.isOn = true
        defer { LoomRustPage.isOn = saved }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../\(package)/Sources/\(package)/Loom/\(screen).loomb").standardizedFileURL
        let document = try Document(data: LoomScreenBuild.binary(at: file, profile: .telegram), limits: .bundled)
        let history = prefix == "m"
        let rows = (0..<24).map { i -> Value in
            if history { return .record(["k": .int(i), "h": .int(70), "r": .int(1)]) }
            let mark = i % 6
            return .record([
                "id": .string("c\(i)"), "kind": .string("chat"), "peerId": .string("\(i)"), "avatar": .string("peer:\(i)"),
                "title": .string("Chat \(i)"), "titleColor": .string("text"), "date": .string("09:30"), "senderName": .string(""),
                "text": .list([.record(["text": .string("See you later")])]), "typing": .string(""), "badge": .string(mark == 5 ? "3" : ""),
                "tags": .list([]), "timer": .string(mark == 0 ? "1M" : ""), "topicIcon": .string(""), "topic": .string(""), "inset": .int(70),
                "community": .bool(mark == 1 || mark == 4), "stack": .bool(mark == 1 || mark == 4), "online": .bool(mark == 2), "mention": .bool(mark == 5),
                "ring": .string(mark == 3 ? "chatlist-ring:3:2:0" : mark == 4 ? "chatlist-ring:3:2:0f" : ""), "pinned": .bool(i == 0), "canMove": .bool(i == 0)
            ])
        }
        let list = Value.record(["width": .int(380), "head": .list([]), "pinned": .list([rows[0]]), "rest": .list(Array(rows.dropFirst()))])
        for scale: CGFloat in [1, 2] {
            for var theme in [LoomTheme.light, .dark] {
                theme.images = { FakeImageSource.image($0) }
                var context = LoomUIContext(theme: theme, localize: { $0 })
                context.libraries = LoomTelegramLibraries.registry()
                if history {
                    context.libraries.implement("app.rowData") { args in
                        .record(["list": .bool(true), "tx": .int(0), "ty": .int(0), "dx": .int(320), "dy": .int(40),
                            "time": .list([.record(["text": .string("14:30"), "size": .int(11), "color": .string("grayText")])]),
                            "boxes": .list([.record(["x": .int(20), "y": .int(8), "w": .int(260), "h": .int(54), "r": .int(5), "c": .string("accent@0.1")])]),
                            "parts": .list([.record(["s": .list([.record(["text": .string("Message \(args.first?.asInt ?? -1)"), "size": .int(13), "color": .string("accent")])]), "x": .int(30), "y": .int(16)])])])
                    }
                }
                let view = LoomView(document: document, context: context, initialState: ["rows": history ? .list(rows) : list],
                                    frame: CGRect(x: 0, y: 0, width: 380, height: 540), images: FakeImageSource(), trust: .app, startsSources: false, rendersInitially: false)
                let window = makeTestWindow(showing: view)
                defer { closeTestWindow(window, detach: true) }
                window.orderFrontRegardless()
                view.setDeveloperRasterScale(scale)
                view.updateNow()
                XCTAssertEqual(view.themeScale, scale)
                try scroll(view, ids: rows.indices.map { prefix + String($0) }, history: history)
            }
        }
    }

    private func scroll(_ view: LoomView, ids: [String], history: Bool) throws {
        let page = try XCTUnwrap(view.rustPage), scroll = try XCTUnwrap(view.firstScroll()), motion = view.layerScrollMotion
        if history { motion.place(scroll, 0) }
        func commit() {
            page.flushPendingSync()
            view.layer?.sublayers?.forEach { $0.layoutIfNeeded() }
            LoomShaders.refresh()
            CATransaction.flush()
        }
        commit()
        if !history {
            for mark in ["folder-drag-mark-timer-c0", "community-c1", "folder-drag-mark-online-c2", "avatar-c3", "avatar-c4", "badges-c5"] {
                XCTAssertFalse(page.layers(id: mark).isEmpty, mark)
            }
        }
        LoomRedrawMarks.show(true)
        defer { LoomRedrawMarks.show(false) }
        typealias Sample = (layer: CALayer, look: LayerLook, shadow: CGPath?)
        var previous = [String: [Sample]]()
        func sample() {
            commit()
            XCTAssertTrue(page.isLive)
            var next = [String: [Sample]]()
            for (i, id) in ids.enumerated() {
                let top = CGFloat(70 * i) - scroll.scrollPosition
                guard top < view.bounds.height, top + 70 > 0 else { continue }
                let samples: [Sample] = paintLayers(view, id, includingMasks: true).map { ($0, LayerLook($0), $0.shadowPath) }
                XCTAssertFalse(samples.isEmpty, id)
                next[id] = samples
                guard let old = previous[id] else { continue }
                XCTAssertEqual(samples.count, old.count, id)
                for (a, b) in zip(old, samples) {
                    func label() -> String { "\(id) \(b.layer) at \(scroll.scrollPosition)" }
                    XCTAssertIdentical(a.layer, b.layer, label())
                    XCTAssertIdentical(a.shadow, b.shadow, label())
                    XCTAssertIdentical(a.look.path, b.look.path, label())
                    XCTAssertEqual(a.look, b.look, label())
                    XCTAssertFalse(LoomRedrawMarks.drawn.contains(ObjectIdentifier(b.layer)), "display \(label())")
                }
            }
            XCTAssertGreaterThanOrEqual(next.count, 7)
            if !previous.isEmpty { XCTAssertFalse(Set(next.keys).isDisjoint(with: previous.keys)) }
            previous = next
            LoomRedrawMarks.look(isFirst: true)
        }
        sample()
        for y: CGFloat in [1, 1.5, 8.8, 48.8, -24.5, 0] {
            if y > 0 { view.scroll(scroll, toOffset: y, animated: false) } else { motion.place(scroll, y) }
            XCTAssertEqual(scroll.scrollPosition, y, accuracy: 0.001)
            sample()
        }
        var now = CACurrentMediaTime()
        motion.glide.now = { now }
        XCTAssertTrue(motion.startPhysicsGlide(scroll, velocity: 2600))
        defer { motion.stopGlide(touching: true) }
        for _ in 1...30 {
            now += 1.0 / 120
            XCTAssertTrue(motion.tickGlide())
            sample()
        }
        XCTAssertGreaterThan(scroll.scrollPosition, 300)
    }
}
