import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class BackgroundsTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, theme: LoomTheme = .light) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: theme, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView, _ id: String) throws -> LoomLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? LoomLayer)
    }

    private func gradient(_ l: LoomLayer) throws -> LoomGradientLayer {
        try XCTUnwrap(l.sublayers?.first(where: { $0 is LoomGradientLayer }) as? LoomGradientLayer)
    }

    func testEdgeShadowFadesFromClearToSolidAtItsEdge() throws {
        let edges: [(String, CGPoint, CGPoint)] = [("bottom", CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)), ("top", CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)), ("trailing", CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)), ("leading", CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 0.5))]
        for (edge, start, end) in edges {
            let view = try makeView("EdgeShadow(color: \"accent\", edge: \"\(edge)\").frame(width: 100, height: 40).id(\"s\")")
            let g = try gradient(try layer(view, "s"))
            let colors = try XCTUnwrap(g.colors as? [CGColor])
            XCTAssertEqual(colors.count, 3)
            XCTAssertEqual(colors[0].alpha, 0)
            XCTAssertEqual(colors[0].components?.prefix(3), colors[1].components?.prefix(3))
            XCTAssertEqual(colors[1], colors[2])
            XCTAssertEqual(g.locations?.map { $0.doubleValue }, [0, 0.7, 1])
            XCTAssertEqual(g.startPoint.x, start.x, accuracy: 1e-9, edge)
            XCTAssertEqual(g.startPoint.y, start.y, accuracy: 1e-9, edge)
            XCTAssertEqual(g.endPoint.x, end.x, accuracy: 1e-9, edge)
            XCTAssertEqual(g.endPoint.y, end.y, accuracy: 1e-9, edge)
        }
    }

    func testGradientColoursFollowStateAndTheme() throws {
        let view = try makeView("state c = \"accent\"\nEdgeShadow(color: c).frame(width: 100, height: 40).id(\"s\")")
        let first = try XCTUnwrap(try gradient(try layer(view, "s")).colors?.last as! CGColor?)
        XCTAssertEqual(first, LoomTheme.light.color(ColorRef(.string("accent")), default: "clear"))
        view.updateNow()
        XCTAssertEqual(try gradient(try layer(view, "s")).colors?.last as! CGColor?, first)
        view.runtime.set("c", .string("red"))
        view.updateNow()
        XCTAssertEqual(try gradient(try layer(view, "s")).colors?.last as! CGColor?, LoomTheme.light.color(ColorRef(.string("red")), default: "clear"))
        view.theme = .dark
        view.updateNow()
        XCTAssertEqual(try gradient(try layer(view, "s")).colors?.last as! CGColor?, LoomTheme.dark.color(ColorRef(.string("red")), default: "clear"))
    }

    func testRemovingTheGradientRemovesItsLayer() throws {
        let view = try makeView("state on = true\nZStack {}.frame(width: 100, height: 40).gradient(colors: on ? [\"red\", \"blue\"] : nil).border(\"red\", 1).cornerRadius(6).id(\"s\")")
        let l = try layer(view, "s")
        XCTAssertNotNil(l.sublayers?.first(where: { $0 is LoomGradientLayer }))
        view.runtime.set("on", .bool(false))
        view.updateNow()
        XCTAssertNil(l.sublayers?.first(where: { $0 is LoomGradientLayer }))
    }

    func testWindowMaterialIsTheVisualEffectBackdropUnderItsTint() throws {
        let view = try makeView("state w = 120\nVStack { ZStack { Text(\"Hi\") }.frame(width: w, height: 40).backdrop(material: \"window\", tint: \"#00000040\").cornerRadius(10).id(\"m\") }")
        let l = try layer(view, "m")
        let m = try XCTUnwrap(l.surface?.material)
        XCTAssertTrue(l.sublayers?.first === m.root)
        XCTAssertNil(l.backgroundFilters)
        XCTAssertEqual(m.root.bounds.size, CGSize(width: 120, height: 40))
        XCTAssertEqual(m.root.cornerRadius, 10)
        XCTAssertTrue(m.root.masksToBounds)
        XCTAssertTrue(m.root.sublayers?.last === m.tint)
        XCTAssertEqual(m.tint.backgroundColor?.alpha ?? 0, 64.0 / 255, accuracy: 0.001)
        let backdrop = try XCTUnwrap(m.backdrop)
        XCTAssertEqual(NSStringFromClass(type(of: backdrop)), "CABackdropLayer")
        XCTAssertEqual(((backdrop.filters as? [NSObject]) ?? []).map { String(describing: $0) }.sorted(), ["colorSaturate", "gaussianBlur"])
        view.runtime.set("w", .int(200))
        view.updateNow()
        XCTAssertEqual(m.root.bounds.size, CGSize(width: 200, height: 40))
        XCTAssertEqual(backdrop.bounds.size, CGSize(width: 200, height: 40))
        XCTAssertEqual(m.tint.bounds.size, CGSize(width: 200, height: 40))
    }

    func testLightMaterialKeepsTheEffectViewsToneLayers() throws {
        let view = try makeView("state w = 120\nVStack { ZStack {}.frame(width: w, height: 40).backdrop(material: \"light\").cornerRadius(10).id(\"m\"); ZStack {}.frame(width: 50, height: 40).backdrop(material: \"window\").id(\"n\") }")
        let m = try XCTUnwrap(try layer(view, "m").surface?.material)
        XCTAssertEqual(m.tint.backgroundColor?.alpha, 0)
        XCTAssertEqual(try XCTUnwrap(try layer(view, "n").surface?.material).tint.backgroundColor?.alpha ?? 0, 0.2, accuracy: 0.001)
        let group = try XCTUnwrap(m.backdrop)
        let subs = group.sublayers ?? []
        XCTAssertEqual(subs.count, 3)
        XCTAssertEqual(NSStringFromClass(type(of: subs[0])), "CABackdropLayer")
        XCTAssertEqual(subs[2].compositingFilter as? String, "darkenBlendMode")
        view.runtime.set("w", .int(200))
        view.updateNow()
        XCTAssertEqual(group.bounds.size, CGSize(width: 200, height: 40))
        XCTAssertTrue(subs.allSatisfy { $0.bounds.size == CGSize(width: 200, height: 40) })
    }

    func testImageMaskOnAMaterialMasksTheMaterialAndTheTintSeparately() throws {
        let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: 8, height: 8))
        let image = ctx.makeImage()!
        var theme = LoomTheme.light
        theme.images = { $0 == "cut" ? image : nil }
        let view = try makeView("state cut = true\nstate w = 120\nVStack { ZStack {}.frame(width: w, height: 40).backdrop(material: \"window\").mask(image: cut ? \"cut\" : \"\").id(\"m\") }", theme: theme)
        let l = try layer(view, "m")
        let m = try XCTUnwrap(l.surface?.material)
        let backdrop = try XCTUnwrap(m.backdrop)
        XCTAssertNil(l.mask)
        XCTAssertTrue((m.tint.mask?.contents as AnyObject?) === image)
        let host = try XCTUnwrap(backdrop.superlayer)
        XCTAssertFalse(host === m.root)
        XCTAssertTrue(host.superlayer === m.root)
        XCTAssertTrue((host.mask?.contents as AnyObject?) === image)
        XCTAssertNil(backdrop.mask)
        view.runtime.set("w", .int(200))
        view.updateNow()
        XCTAssertEqual(host.bounds.size, CGSize(width: 200, height: 40))
        XCTAssertEqual(m.tint.mask?.bounds.size, CGSize(width: 200, height: 40))
        XCTAssertEqual(host.mask?.bounds.size, CGSize(width: 200, height: 40))
        view.runtime.set("cut", .bool(false))
        view.updateNow()
        XCTAssertNil(m.tint.mask)
        XCTAssertTrue(backdrop.superlayer === m.root)
        XCTAssertNil(host.superlayer)
        XCTAssertNil(l.mask)
    }

    func testWindowMaterialDefaultsToVisualEffectsTintAndFollowsTheTheme() throws {
        let view = try makeView("ZStack {}.frame(width: 80, height: 40).backdrop(material: \"window\").id(\"m\")")
        let m = try XCTUnwrap(try layer(view, "m").surface?.material)
        XCTAssertEqual(m.tint.backgroundColor?.alpha ?? 0, 0.2, accuracy: 0.001)
        XCTAssertEqual(m.key?.dark, false)
        let light = m.backdrop
        view.theme = .dark
        view.updateNow()
        let after = try XCTUnwrap(try layer(view, "m").surface?.material)
        XCTAssertEqual(after.key?.dark, true)
        XCTAssertFalse(after.backdrop === light)
        XCTAssertNotNil(after.backdrop?.superlayer)
    }

    func testReducedTransparencyDrawsTheMaterialsOpaqueFillAndFollowsTheSetting() throws {
        let saved = LoomMaterialTemplates.reduceTransparency
        defer { LoomMaterialTemplates.reduceTransparency = saved }
        LoomMaterialTemplates.reduceTransparency = { true }
        let view = try makeView("state w = 120\nVStack { ZStack {}.frame(width: w, height: 40).backdrop(material: \"window\").id(\"m\") }")
        let m = try XCTUnwrap(try layer(view, "m").surface?.material)
        XCTAssertEqual(m.key?.reduced, true)
        let fill = try XCTUnwrap(m.backdrop)
        XCTAssertNotEqual(NSStringFromClass(type(of: fill)), "CABackdropLayer")
        XCTAssertEqual(fill.backgroundColor?.alpha, 1)
        XCTAssertTrue(fill.isOpaque)
        XCTAssertNotNil(LoomMaterialTemplates.fills[LoomMaterialKey(material: LoomMaterialTemplates.appearanceBasedRaw, dark: false, reduced: true)])
        view.runtime.set("w", .int(200))
        view.updateNow()
        XCTAssertEqual(fill.bounds.size, CGSize(width: 200, height: 40))
        LoomMaterialTemplates.reduceTransparency = { false }
        view.theme = .dark
        view.updateNow()
        let after = try XCTUnwrap(try layer(view, "m").surface?.material)
        XCTAssertEqual(after.key?.reduced, false)
        XCTAssertEqual(NSStringFromClass(type(of: try XCTUnwrap(after.backdrop))), "CABackdropLayer")
    }

    func testWindowMaterialAnimatesItsSizeWithTheElement() throws {
        let view = try makeView("state w = 120\nVStack { ZStack {}.frame(width: w, height: 40).backdrop(material: \"window\").animation(duration: 0.2, curve: \"easeOut\").id(\"m\") }")
        let m = try XCTUnwrap(try layer(view, "m").surface?.material)
        view.runtime.set("w", .int(60))
        view.updateNow()
        for l in [m.root, m.tint, m.backdrop].compactMap({ $0 }) {
            let a = try XCTUnwrap(l.animation(forKey: "bounds") as? CABasicAnimation)
            XCTAssertEqual(a.duration, 0.2, accuracy: 1e-9)
            XCTAssertEqual((a.fromValue as? NSValue)?.rectValue.width, 120, "\(l === m.root ? "root" : l === m.tint ? "tint" : "backdrop") \(String(describing: l.presentation()?.bounds))")
            XCTAssertEqual(l.bounds.width, 60)
        }
    }

    func testBlurBackdropWithoutMaterialKeepsCoreImageFilters() throws {
        let view = try makeView("ZStack {}.frame(width: 80, height: 40).backdrop(blur: 10, saturation: 1.5).id(\"b\")")
        let l = try layer(view, "b")
        XCTAssertNil(l.surface?.material)
        XCTAssertEqual(l.backgroundFilters?.count, 2)
    }

    private func wallpaper(_ view: LoomView, _ id: String) throws -> LoomWallpaperLayer {
        try XCTUnwrap(try layer(view, id).sublayers?.first(where: { $0 is LoomWallpaperLayer }) as? LoomWallpaperLayer)
    }

    private func patternTheme(_ base: LoomTheme) -> LoomTheme {
        var t = base
        let image: CGImage? = {
            let ctx = CGContext(data: nil, width: 100, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
            ctx?.fill(CGRect(x: 10, y: 10, width: 40, height: 40))
            return ctx?.makeImage()
        }()
        t.images = { $0 == "pattern" ? image : nil }
        return t
    }

    func testWallpaperModesFollowBackgroundView() throws {
        let view = try makeView("state colors = [\"#7FA381\"]\nstate r = 0\nVStack { Wallpaper(colors: colors, rotation: r).frame(width: 200, height: 100).id(\"w\") }")
        var w = try wallpaper(view, "w")
        XCTAssertEqual(w.backgroundColor?.alpha, 1)
        XCTAssertNil(w.linear)
        view.runtime.set("colors", .list([.string("#FF0000"), .string("#0000FF")]))
        view.runtime.set("r", .int(90))
        view.updateNow()
        w = try wallpaper(view, "w")
        let linear = try XCTUnwrap(w.linear)
        XCTAssertNil(w.backgroundColor)
        XCTAssertEqual(linear.colors?.count, 9)
        XCTAssertEqual(linear.locations?.first?.doubleValue, 0)
        XCTAssertEqual(linear.locations?.last?.doubleValue, 1)
        let (a, b) = LoomWallpaperBackground.points(size: CGSize(width: 200, height: 100), rotation: 90)
        XCTAssertEqual(linear.startPoint, a)
        XCTAssertEqual(linear.endPoint, b)
        XCTAssertEqual(a.x, 0.5 - 0.25, accuracy: 1e-9)
        view.runtime.set("colors", .list(["#7FA381", "#FFF5C5", "#336F55", "#FBE37D"].map { .string($0) }))
        view.updateNow()
        w = try wallpaper(view, "w")
        XCTAssertNil(w.linear)
        XCTAssertNotNil(w.contents)
    }

    func testWallpaperPatternTilesBlendAndInvert() throws {
        let source = "state colors = [\"#7FA381\", \"#FFF5C5\", \"#336F55\"]\nVStack { Wallpaper(colors: colors, pattern: \"pattern\", intensity: -40).frame(width: 300, height: 600).id(\"w\") }"
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: patternTheme(.light), localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 600))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        var tiles = try wallpaper(view, "w").tiles
        let scale = max(1, try layer(view, "w").contentsScale)
        let tile = CGSize(width: floor(100 / scale * min(300 / (100 / scale), 600 / (200 / scale))), height: 0)
        XCTAssertEqual(tiles.count, Int(ceil(300 / tile.width)))
        XCTAssertEqual(tiles.first?.compositingFilter as? String, "softLightBlendMode")
        XCTAssertEqual(tiles.first?.opacity ?? 0, 0.4, accuracy: 1e-6)
        XCTAssertEqual(tiles.first?.frame.minX, 0)
        view.theme = patternTheme(.dark)
        view.updateNow()
        tiles = try wallpaper(view, "w").tiles
        XCTAssertNil(tiles.first?.compositingFilter)
        XCTAssertEqual(tiles.first?.opacity, 1)
        view.runtime.set("colors", .list([.string("#7FA381")]))
        view.theme = patternTheme(.light)
        view.updateNow()
        tiles = try wallpaper(view, "w").tiles
        XCTAssertEqual(tiles.count, 1)
        XCTAssertNil(tiles.first?.compositingFilter)
        XCTAssertGreaterThanOrEqual(tiles.first?.frame.width ?? 0, 300)
    }

    func testWallpaperTilesFollowAnAnimatedResizeAndClipToTheFrame() throws {
        let source = "state w = 300\nstate h = 520\nVStack { Wallpaper(colors: [\"#7FA381\", \"#FFF5C5\", \"#336F55\"], pattern: \"pattern\", intensity: 50).frame(width: w, height: h).animation(duration: 0.2, curve: \"easeOut\").id(\"w\") }"
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: patternTheme(.light), localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        let wp = try wallpaper(view, "w")
        XCTAssertTrue(wp.masksToBounds)
        XCTAssertTrue(wp.tiles.allSatisfy { $0.animation(forKey: "bounds") == nil })
        view.runtime.set("w", .int(360))
        view.runtime.set("h", .int(600))
        view.updateNow()
        let tiles = wp.tiles
        XCTAssertFalse(tiles.isEmpty)
        for tile in tiles {
            let bounds = try XCTUnwrap(tile.animation(forKey: "bounds") as? CABasicAnimation)
            XCTAssertEqual(bounds.duration, 0.2, accuracy: 1e-9)
            XCTAssertEqual(bounds.timingFunction, CAMediaTimingFunction(name: .easeOut))
        }
        XCTAssertNotNil(wp.animation(forKey: "bounds"))
    }

    func testWallpaperTilesSnapWithoutAnAnimation() throws {
        let source = "state w = 300\nVStack { Wallpaper(colors: [\"#7FA381\", \"#FFF5C5\", \"#336F55\"], pattern: \"pattern\", intensity: 50).frame(width: w, height: 520).id(\"w\") }"
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: patternTheme(.light), localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        view.runtime.set("w", .int(360))
        view.updateNow()
        let wp = try wallpaper(view, "w")
        XCTAssertNil(wp.animation(forKey: "bounds"))
        XCTAssertTrue(wp.tiles.allSatisfy { $0.animation(forKey: "bounds") == nil && $0.animation(forKey: "position") == nil })
    }

    private func themed(_ base: LoomTheme, _ mode: LoomWallpaperMode?, phase: Int = 0) -> LoomTheme {
        var t = base
        t.wallpaper = mode
        t.wallpaperPhase = phase
        return t
    }

    private func hex(_ list: [String]) -> [CGColor] { list.map { LoomTheme.rgb(UInt32($0.dropFirst(), radix: 16)!) } }

    func testThemeWallpaperFollowsTheThemesBackgroundMode() throws {
        let four = hex(["#7FA381", "#FFF5C5", "#336F55", "#FBE37D"])
        let view = try makeView("VStack { Wallpaper().frame(width: 200, height: 100).id(\"w\") }", theme: themed(.light, nil))
        var w = try wallpaper(view, "w")
        XCTAssertEqual(w.backgroundColor, LoomTheme.light.colors["card"])
        view.theme = themed(.light, .color(LoomTheme.rgb(0x336F55, 0.5)))
        view.updateNow()
        w = try wallpaper(view, "w")
        XCTAssertEqual(w.backgroundColor?.alpha, 1)
        view.theme = themed(.light, .gradient(Array(four.prefix(2)), rotation: 90))
        view.updateNow()
        w = try wallpaper(view, "w")
        XCTAssertNil(w.backgroundColor)
        XCTAssertEqual(w.linear?.startPoint, LoomWallpaperBackground.points(size: CGSize(width: 200, height: 100), rotation: 90).0)
        view.theme = themed(.light, .gradient(four, rotation: 0), phase: 3)
        view.updateNow()
        w = try wallpaper(view, "w")
        XCTAssertNil(w.linear)
        XCTAssertEqual(w.phase, 3)
        XCTAssertTrue((w.contents as AnyObject?) === LoomWallpaperGradient.still(size: LoomWallpaperGradient.imageSize(CGSize(width: 200, height: 100)), colors: four.map(LoomWallpaperGradient.rgb), phase: 3))
    }

    func testThemeWallpaperPatternAndImageModes() throws {
        let image = try XCTUnwrap(patternTheme(.light).images?("pattern"))
        let colors = hex(["#7FA381", "#FFF5C5", "#336F55"])
        let view = try makeView("VStack { Wallpaper().frame(width: 300, height: 200).id(\"w\") }", theme: themed(.light, .pattern(image, size: CGSize(width: 50, height: 100), colors: colors, intensity: -40, rotation: 0)))
        var tiles = try wallpaper(view, "w").tiles
        XCTAssertEqual(tiles.count, 2)
        XCTAssertEqual(tiles.first?.frame.size, CGSize(width: 250, height: 500))
        XCTAssertEqual(tiles.first?.compositingFilter as? String, "softLightBlendMode")
        XCTAssertEqual(tiles.first?.opacity ?? 0, 0.4, accuracy: 1e-6)
        view.theme = themed(.dark, .pattern(image, size: CGSize(width: 50, height: 100), colors: colors, intensity: -40, rotation: 0))
        view.updateNow()
        tiles = try wallpaper(view, "w").tiles
        XCTAssertNil(tiles.first?.compositingFilter)
        XCTAssertEqual(tiles.first?.opacity, 1)
        view.theme = themed(.light, .pattern(image, size: CGSize(width: 50, height: 100), colors: [], intensity: 50, rotation: 0))
        view.updateNow()
        let w = try wallpaper(view, "w")
        tiles = w.tiles
        XCTAssertEqual(tiles.count, 1)
        XCTAssertNil(tiles.first?.compositingFilter)
        XCTAssertEqual(tiles.first?.frame, CGRect(x: 0, y: -50, width: 300, height: 600))
        XCTAssertNil(w.backgroundColor)
        XCTAssertNil(w.contents)
    }

    func testExplicitWallpaperIgnoresTheThemeAndPatternAloneStaysPatternOnly() throws {
        let view = try makeView("VStack { Wallpaper(colors: [\"#FF0000\"]).frame(width: 100, height: 50).id(\"a\"); Wallpaper(pattern: \"none\").frame(width: 100, height: 50).id(\"b\"); Wallpaper(phase: 5).frame(width: 100, height: 50).id(\"c\") }", theme: themed(.light, .gradient(hex(["#7FA381", "#FFF5C5", "#336F55", "#FBE37D"]), rotation: 0), phase: 2))
        XCTAssertEqual(try wallpaper(view, "a").backgroundColor, LoomTheme.rgb(0xFF0000))
        let b = try wallpaper(view, "b")
        XCTAssertNil(b.backgroundColor)
        XCTAssertNil(b.contents)
        XCTAssertEqual(try wallpaper(view, "c").phase, 5)
    }

    private func sourcedView(_ source: FakeImageSource) throws -> LoomView {
        let doc = try LoomCompiler.compile("state pattern = \"peer:pattern\"\nstate shown = true\nVStack { if shown { Wallpaper(colors: [\"#7FA381\", \"#FFF5C5\", \"#336F55\"], pattern: pattern, intensity: -40).frame(width: 100, height: 140).id(\"w\") } }", prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 200), images: source)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    func testWallpaperPatternFromTheImageSourceDrawsWhenDelivered() throws {
        let sync = FakeImageSource()
        let now = try sourcedView(sync)
        let drawn = try wallpaper(now, "w").tiles
        XCTAssertEqual(drawn.count, 1)
        XCTAssertTrue((drawn.first?.contents as AnyObject?) === FakeImageSource.image("peer:pattern"))
        XCTAssertEqual(drawn.first?.compositingFilter as? String, "softLightBlendMode")
        XCTAssertEqual(drawn.first?.opacity ?? 0, 0.4, accuracy: 1e-6)
        XCTAssertEqual(sync.loads.map(\.name), ["peer:pattern"])

        let later = FakeImageSource()
        later.synchronous = false
        let view = try sourcedView(later)
        XCTAssertTrue(try wallpaper(view, "w").tiles.isEmpty)
        view.updateNow()
        XCTAssertEqual(later.loads.count, 1)
        later.loads[0].update(FakeImageSource.image("peer:pattern"), false)
        let tiles = try wallpaper(view, "w").tiles
        XCTAssertEqual(tiles.count, 1)
        XCTAssertEqual(tiles.first?.frame, drawn.first?.frame)
        XCTAssertEqual(tiles.first?.compositingFilter as? String, "softLightBlendMode")
        XCTAssertEqual(tiles.first?.opacity ?? 0, 0.4, accuracy: 1e-6)
    }

    func testWallpaperPatternRequestEndsOnNameChangeAndRemoval() throws {
        let source = FakeImageSource()
        source.synchronous = false
        let view = try sourcedView(source)
        view.runtime.set("pattern", .string("peer:other"))
        view.updateNow()
        XCTAssertEqual(source.loads.map(\.name), ["peer:pattern", "peer:other"])
        XCTAssertEqual(source.cancelled, ["peer:pattern"])
        source.loads[0].update(FakeImageSource.image("peer:pattern"), false)
        XCTAssertTrue(try wallpaper(view, "w").tiles.isEmpty)
        source.loads[1].update(FakeImageSource.image("peer:other"), false)
        XCTAssertTrue((try wallpaper(view, "w").tiles.first?.contents as AnyObject?) === FakeImageSource.image("peer:other"))
        view.runtime.set("pattern", .string(""))
        view.updateNow()
        XCTAssertEqual(source.cancelled, ["peer:pattern", "peer:other"])
        XCTAssertTrue(try wallpaper(view, "w").tiles.isEmpty)
        view.runtime.set("pattern", .string("peer:pattern"))
        view.updateNow()
        XCTAssertEqual(source.live, 1)
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        drain { source.live == 0 }
        XCTAssertEqual(source.live, 0)
    }

    func testWallpaperProviderIsAskedOnlyByAThemeWallpaperOncePerTheme() throws {
        var calls = 0
        var theme = LoomTheme.light
        theme.wallpaperProvider = {
            calls += 1
            return (.gradient(self.hex(["#7FA381", "#FFF5C5", "#336F55", "#FBE37D"]), rotation: 0), 6)
        }
        let none = try makeView("VStack { Rect().frame(width: 10, height: 10); Wallpaper(colors: [\"#FF0000\"]).frame(width: 10, height: 10) }", theme: theme)
        none.updateNow()
        XCTAssertEqual(calls, 0)
        let view = try makeView("VStack { Wallpaper().frame(width: 100, height: 50).id(\"a\"); Wallpaper().frame(width: 100, height: 50).id(\"b\") }", theme: theme)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(try wallpaper(view, "a").phase, 6)
        XCTAssertEqual(try wallpaper(view, "b").phase, 6)
        view.theme = theme
        view.updateNow()
        XCTAssertEqual(calls, 2)
    }

    func testScreenCanvasIsLaidOutForTheViewAndClippedToTheElement() throws {
        let view = try makeView("VStack { ZStack { Wallpaper(canvas: \"screen\").id(\"w\") }.frame(width: 120, height: 60).cornerRadius(10).id(\"card\") }.padding(20)", theme: themed(.light, .gradient(hex(["#7FA381", "#FFF5C5"]), rotation: 0)))
        let l = try layer(view, "w")
        var w = try wallpaper(view, "w")
        XCTAssertEqual(w.frame, CGRect(x: 0, y: 0, width: 300, height: 200))
        XCTAssertEqual(w.cornerRadius, 0)
        XCTAssertTrue(l.masksToBounds)
        XCTAssertEqual(w.linear?.frame, CGRect(x: 0, y: 0, width: 300, height: 200))
        view.setFrameSize(NSSize(width: 300, height: 400))
        view.updateNow()
        w = try wallpaper(view, "w")
        XCTAssertEqual(w.frame, CGRect(x: 0, y: 0, width: 300, height: 400))
        XCTAssertEqual(w.linear?.frame, CGRect(x: 0, y: 0, width: 300, height: 400))
        let fixed = try makeView("VStack { Wallpaper(canvas: [400, 700]).frame(width: 100, height: 50).id(\"w\") }", theme: themed(.light, nil))
        XCTAssertEqual(try wallpaper(fixed, "w").frame, CGRect(x: 0, y: 0, width: 400, height: 700))
        let plain = try makeView("VStack { Wallpaper().frame(width: 100, height: 50).cornerRadius(8).id(\"w\") }", theme: themed(.light, nil))
        XCTAssertEqual(try wallpaper(plain, "w").frame, CGRect(x: 0, y: 0, width: 100, height: 50))
        XCTAssertEqual(try wallpaper(plain, "w").cornerRadius, 8)
    }

    func testQueuedFlushAfterUpdateNowDoesNothing() throws {
        let view = try makeView("state c = \"red\"\nVStack { Rect().frame(width: 20, height: 20).background(c) }")
        var updates = 0
        view.onUpdate = { _ in updates += 1 }
        view.runtime.set("c", .string("blue"))
        view.updateNow()
        XCTAssertEqual(updates, 1)
        drainMainQueue()
        XCTAssertEqual(updates, 1)
        view.runtime.set("c", .string("green"))
        drainMainQueue()
        drainMainQueue()
        XCTAssertEqual(updates, 2)
    }

    func testMaterialsArePooledAndFreed() throws {
        weak var weakView: LoomView?
        weak var weakMaterial: LoomMaterial?
        try autoreleasepool {
            let view = try makeView("state on = true\nVStack { if on { ZStack {}.frame(width: 80, height: 32).backdrop(material: \"window\").id(\"m\") } }")
            let m = try XCTUnwrap(try layer(view, "m").surface?.material)
            view.runtime.set("on", .bool(false))
            view.updateNow()
            XCTAssertNil(m.root.superlayer)
            weakView = view
            weakMaterial = m
            windows.forEach { $0.contentView = nil; $0.close() }
            windows = []
        }
        drain { weakView == nil && weakMaterial == nil }
        XCTAssertNil(weakView)
        XCTAssertNil(weakMaterial)
    }

    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    private func drain(until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done() && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
    }
}
