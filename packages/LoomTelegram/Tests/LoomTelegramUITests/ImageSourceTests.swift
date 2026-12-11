import AppKit
import XCTest
import LoomTelegram
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools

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
    VStack { if show { Image(name).frame(width: 32, height: 32) } }
    """

    func imageLayers(_ view: LoomView) -> [ImageLayer] {
        var out: [ImageLayer] = []
        func visit(_ e: Element) {
            if e.kind == .image, let l = e.renderObject as? ImageLayer, l.superlayer != nil { out.append(l) }
            e.children.forEach(visit)
        }
        visit(view.runtime.root)
        return out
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
        XCTAssertTrue((layers[0].contents as! CGImage) === FakeImageSource.image("peer:1"))
        XCTAssertEqual(source.loads.count, 1)
        XCTAssertEqual(source.loads[0].size, CGSize(width: 32, height: 32))
        XCTAssertFalse(ImageLayer.cache.keys.contains { $0.hasPrefix("peer:") }, "source images stay out of the shared registry cache")
    }

    func testPeerMediaSelectionKeepsItsImageLayersWhenTheProfilePaletteClears() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let bundle = packages.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.media.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: bundle, profile: .telegram))
        let images = FakeImageSource()
        var theme = LoomTheme.light
        let registered = ["icon.storyMediaDelete", "icon.messageActionForward"]
        theme.images = { registered.contains($0) ? FakeImageSource.image($0) : nil }
        var context = LoomUIContext(theme: theme, localize: { $0 })
        var publish: ((Value) -> Void)?
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("peerMedia.tabs") { _, _, update in
            publish = update
            return { publish = nil }
        }
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 420, height: 600), images: images, trust: .app, startsSources: false, rendersInitially: false)
        view.startSources()
        view.structuralAnimation = 0.2

        let tinted = ["peer:delete:white", "peer:forward:white"]
        let artwork = zip(["delete", "forward"], tinted).map { role, name in
            (role, Value.record(["name": .string(name), "width": .double(30), "height": .double(30)]))
        }
        let profileSurface = Value.record([
            "background": .list([.double(0.18), .double(0.32), .double(0.52)]),
            "foreground": .string("#ffffff"), "secondary": .string("#c1bfd9"),
        ])
        func show(_ artwork: Value, surface: Value) {
            publish?(.record([
                "tabCandidates": .list([.record(["id": .int(-1), "exists": .bool(true), "loaded": .bool(true)])]),
                "profile": .bool(true), "mode": .int(-1),
                "hasMessageSelection": .bool(true), "selected": .int(1), "canDelete": .bool(true), "canForward": .bool(true),
                "selectionIcons": artwork, "surface": surface,
            ]))
            view.updateNow()
        }

        show(.record(Dictionary(uniqueKeysWithValues: artwork)), surface: profileSurface)
        let originalLayers = imageLayers(view)
        XCTAssertEqual(originalLayers.count, 2)
        XCTAssertEqual(images.loads.map(\.name), tinted)
        XCTAssertEqual(originalLayers.map(\.bounds.size), Array(repeating: CGSize(width: 30, height: 30), count: 2))

        show(.null, surface: .null)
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
        XCTAssertEqual(Set(images.cancelled), Set(tinted))
    }

    func testLateImageArrivesAndFades() throws {
        let source = FakeImageSource()
        source.synchronous = false
        let view = try make(single, source)
        let layer = imageLayers(view)[0]
        XCTAssertNil(layer.contents)
        source.loads[0].update(FakeImageSource.image("peer:1"), true)
        XCTAssertTrue((layer.contents as! CGImage) === FakeImageSource.image("peer:1"))
        XCTAssertNotNil(layer.animation(forKey: "contents"))
        source.loads[0].update(FakeImageSource.image("peer:photo"), false)
        XCTAssertTrue((layer.contents as! CGImage) === FakeImageSource.image("peer:photo"), "a source may deliver again, for example a photo after the letters")
    }

    func testSourceSeesTheShownImageAndCanKeepItUntilTheNextArrives() throws {
        let source = FakeImageSource()
        let view = try make(single, source)
        let layer = imageLayers(view)[0]
        source.synchronous = false
        source.keepsShown = true
        view.runtime.set("name", .string("peer:22"))
        view.updateNow()
        XCTAssertNil(source.shown[0])
        XCTAssertTrue(source.shown[1] === FakeImageSource.image("peer:1"))
        XCTAssertNil(LoomImageLoad.shownImage)
        XCTAssertTrue((layer.contents as! CGImage) === FakeImageSource.image("peer:1"), "no blank frame while the next image renders")
        source.loads[1].update(FakeImageSource.image("peer:22"), false)
        XCTAssertTrue((layer.contents as! CGImage) === FakeImageSource.image("peer:22"))
        source.keepsShown = false
        view.runtime.set("name", .string("peer:333"))
        view.updateNow()
        XCTAssertNil(layer.contents, "a source that does not deliver the shown image still clears it")
    }

    func testNameChangeCancelsAndIgnoresTheOldRequest() throws {
        let source = FakeImageSource()
        source.synchronous = false
        let view = try make(single, source)
        view.runtime.set("name", .string("peer:22"))
        view.updateNow()
        XCTAssertEqual(source.cancelled, ["peer:1"])
        XCTAssertEqual(source.loads.map(\.name), ["peer:1", "peer:22"])
        let layer = imageLayers(view)[0]
        source.loads[0].update(FakeImageSource.image("peer:1"), false)
        XCTAssertNil(layer.contents, "a cancelled request cannot paint")
        source.loads[1].update(FakeImageSource.image("peer:22"), false)
        XCTAssertTrue((layer.contents as! CGImage) === FakeImageSource.image("peer:22"))
    }

    func testRemovedImageCancelsItsRequest() throws {
        let source = FakeImageSource()
        let view = try make(single, source)
        XCTAssertEqual(source.live, 1)
        view.runtime.set("show", .bool(false))
        view.updateNow()
        XCTAssertEqual(source.live, 0)
        XCTAssertEqual(source.cancelled, ["peer:1"])
    }

    func testRetiredImageEndsItsRequestWhenItsFadeEnds() throws {
        let source = FakeImageSource()
        let view = try make(single, source)
        let layer = imageLayers(view)[0]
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
        let layer = imageLayers(view)[0]
        XCTAssertTrue((layer.contents as! CGImage) === FakeImageSource.image("peer:1"), "no blank frame while the source reloads")
        XCTAssertTrue(ImageLayer.handoff.isEmpty)
        source.loads.last!.update(FakeImageSource.image("peer:dark"), false)
        XCTAssertTrue((layer.contents as! CGImage) === FakeImageSource.image("peer:dark"))
    }

    func testNamesTheSourceDoesNotOwnUseTheRegistry() throws {
        let source = FakeImageSource()
        var theme = LoomTheme.light
        let icon = FakeImageSource.image("icon")
        theme.images = { $0 == "icon.x" ? icon : nil }
        let view = LoomView(document: try LoomCompiler.compile("VStack { Image(\"icon.x\") }"), theme: theme, frame: NSRect(x: 0, y: 0, width: 200, height: 200), images: source)
        view.updateNow()
        XCTAssertTrue(source.loads.isEmpty)
        XCTAssertTrue((imageLayers(view)[0].contents as! CGImage) === icon)
    }

    func testSourceSetLaterRepaints() throws {
        let view = try make(single, nil)
        let source = FakeImageSource()
        view.images = source
        XCTAssertTrue((imageLayers(view)[0].contents as! CGImage) === FakeImageSource.image("peer:1"))
    }

    let list = """
    state count = 4000
    ScrollView {
        List(spacing: 0) {
            for i in range(count) {
                HStack(spacing: 0) {
                    Image("peer:\\(i)").frame(width: 36, height: 36)
                    VStack(spacing: 1, alignment: .leading) { Text("Peer \\(i)").font(size: 14, weight: "medium"); Text("last seen recently").color(.secondary) }.padding(leading: 10)
                    Spacer()
                }.padding(h: 14).frame(height: 50).onTap { emit("open", i) }
            }
        }
    }
    """

    func pumpIdle(_ view: LoomView) {
        for _ in 0..<20 { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
    }

    func testFlattenedRowsKeepOneImageLayerOverTheBitmap() throws {
        let source = FakeImageSource()
        let view = try make(list, source, height: 600)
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
        let view = try make("""
        ScrollView {
            List(spacing: 0) {
                for i in range(3) {
                    ZStack(alignment: .topLeading) {
                        Image("peer:\\(i)").frame(width: 36, height: 36).margin(leading: 10, top: 7)
                        Text("Peer \\(i)").margin(leading: 56, top: 10)
                        if i != 1 { Circle().frame(width: 12, height: 12).fill("#ff0000").margin(leading: 38, top: 35) }
                    }.frame(height: 50).fillWidth()
                }
            }
        }
        """, source, height: 300)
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
        let view = try make(list, source, height: 600)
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
        XCTAssertTrue(ImageLayer.handoff.isEmpty)
    }

    func testScrollEventStaysWithinBudget() throws {
        let source = FakeImageSource()
        let view = try make(list.replacingOccurrences(of: "count = 4000", with: "count = 10000"), source, height: 720)
        pumpIdle(view)
        let scroll = view.firstScroll()!
        var times: [Double] = []
        for i in 0..<300 {
            let t0 = CACurrentMediaTime()
            view.scroll(scroll, by: i % 50 < 40 ? 60 : -60)
            times.append((CACurrentMediaTime() - t0) * 1000)
            if i % 3 == 0 { pumpIdle(view) }
        }
        times.sort()
        let median = times[times.count / 2]
        print("source-image list scroll: median \(median) ms, worst \(times.last!) ms, layers \(view.metrics.liveLayers)")
        XCTAssertLessThan(median, 1.0)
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
