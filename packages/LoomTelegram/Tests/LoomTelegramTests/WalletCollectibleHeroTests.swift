import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class WalletCollectibleHeroTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [String] = []
        var replays = 0
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append(name) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func screen(gift: Bool, styled: Bool = true) throws -> (LoomRuntime, Sink, [String]) {
        let source = """
        import app
        state hero = nil
        state art = ["rev": 0, "styled": false, "art": "", "model": false, "tint": "#000000", "actionTint": "#000000", "pill": "#000000", "photo": "", "lottie": false] from app.playbackState("collectible")
        FillScreen(bottom: 0) { WalletCollectibleHero(hero: hero, art: art, width: 400) }
        """
        let libraries = LoomTelegramLibraries.registry()
        let sink = Sink()
        libraries.implementSource("app.playbackState") { _, _, update in
            update(.record(["rev": .int(3), "styled": .bool(styled), "art": .string(gift ? "walletHero:art:3" : ""), "model": .bool(gift), "tint": .string("#2f5e9e"), "actionTint": .string("#5b8fd6"), "pill": .string("#264b7e"), "photo": .string(""), "lottie": .bool(false)]))
            return {}
        }
        libraries.implementAction("app.replayMedia") { _, _ in sink.replays += 1 }
        let document = try Document(data: LoomCompiler.compile(source + "\non replay() { app.replayMedia(\"collectible\") }\n", prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        runtime.set("hero", .record([
            "gift": .bool(gift), "pill": .bool(false), "glass": .bool(false), "multiline": .bool(false),
            "side": .int(gift ? 136 : 164), "mediaY": .int(gift ? 20 : 56), "centerY": .int(88),
            "title": .list([.record(["text": .string("Plush Pepe "), "color": .string(gift ? "white" : "text")]), .record(["text": .string("#123"), "color": .string(gift ? "white@0.6" : "secondary")])]),
            "titleY": .int(gift ? 178 : 238), "textWidth": .int(312),
            "subtitle": .string("Collection"), "subtitleY": .int(gift ? 210 : 268), "subtitleHeight": .int(16), "subtitleSize": .int(13), "subtitleWeight": .string("regular"),
            "subtitleColor": .string(gift ? "white@0.6" : "secondary"), "subtitleTap": .bool(!gift),
            "description": .string(gift ? "" : "About"), "descriptionY": .int(296), "height": .int(gift ? 248 : 312),
        ]))
        runtime.delegate = sink
        runtime.activateSources()
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 400, height: 600))
        var images: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .image || $0.kind == .media { images.append($0.style.image) } }
        return (runtime, sink, images)
    }

    private func absolute(_ e: Element) -> CGRect {
        var frame = e.frame
        var parent = e.parent
        while let p = parent {
            frame.origin.x += p.frame.origin.x
            frame.origin.y += p.frame.origin.y
            parent = p.parent
        }
        return frame
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    func testGiftDrawsBackdropArtAndModelAtTheMeasuredPlaces() throws {
        let (runtime, sink, images) = try screen(gift: true)
        XCTAssertEqual(images, ["walletHero:backdrop:3:88", "walletHero:art:3", "walletHero.model"])
        let media = try XCTUnwrap(element(runtime, "walletHero.media"))
        XCTAssertEqual(absolute(media), CGRect(x: 132, y: 20, width: 136, height: 136))
        var taps: [Element] = []
        runtime.root.forEachDescendant { if $0.style.onTap != nil { taps.append($0) } }
        for t in taps { runtime.perform(action: try XCTUnwrap(t.style.onTap), on: t) }
        _ = runtime.flush()
        XCTAssertTrue(sink.events.isEmpty, "replay runs the screen's on replay(), the gift subtitle doesn't emit")
        XCTAssertEqual(sink.replays, 1)
    }

    func testReplacementArtRefreshesMediaIdentifiers() throws {
        let (runtime, sink, _) = try screen(gift: false)
        for revision in [4, 5] {
            runtime.set("art", .record([
                "photo": .string("walletHero:photo:\(revision)"),
                "lottie": .bool(true),
                "lottieId": .string("walletHero.lottie:\(revision)"),
            ]))
            _ = runtime.flush()
            var media: [String] = []
            runtime.root.forEachDescendant { if $0.kind == .image || $0.kind == .media { media.append($0.style.image) } }
            XCTAssertEqual(media, ["walletHero:photo:\(revision)", "walletHero.lottie:\(revision)", "next"])
            let animation = try XCTUnwrap(element(runtime, "walletHero.animation"))
            runtime.perform(action: try XCTUnwrap(animation.style.onTap), on: animation)
        }
        XCTAssertEqual(sink.replays, 2)
    }

    func testUnstyledGiftFallsBackToTheAccentAndNftShowsPlaceholderAndCollectionLink() throws {
        let (_, _, unstyled) = try screen(gift: true, styled: false)
        XCTAssertFalse(unstyled.contains { $0.hasPrefix("walletHero:backdrop") })
        let (runtime, sink, images) = try screen(gift: false)
        XCTAssertEqual(images, ["next"])
        let media = try XCTUnwrap(element(runtime, "walletHero.media"))
        XCTAssertEqual(absolute(media).minY, 56)
        var taps: [Element] = []
        runtime.root.forEachDescendant { if $0.style.onTap != nil { taps.append($0) } }
        for t in taps { runtime.perform(action: try XCTUnwrap(t.style.onTap), on: t) }
        _ = runtime.flush()
        XCTAssertEqual(sink.events, ["collection"])
    }
}
