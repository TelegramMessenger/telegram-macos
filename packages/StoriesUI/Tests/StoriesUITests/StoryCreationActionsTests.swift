import AccountTestSupport
import ChatModeTypes
import ColorPalette
import InputTextView
import InputView
import InstantPageRendering
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import PlatformServices
import PlatformTestSupport
import StoryContent
import StoryRules
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import UITestSupport
import LoomSignalBridge
import XCTest
@testable import StoriesUI

final class StoryCreationActionsTests: XCTestCase {
    private final class EmptyStories: StoryContentContext {
        var stateValue: StoryContentContextState? { nil }
        var state: Signal<StoryContentContextState, NoError> { .never() }
        func navigate(navigation _: StoryContentContextNavigation) {}
        func markAsSeen(id _: EngineStoryId) {}
    }

    func testCreationActionsPublishCameraAndCollageState() throws {
        Hosts.prepare(); TestTheme.once
        let context = Context(), backend = context.backend, call = LoomCall(trust: .app) { _, _ in }
        let bundle = StoryCreationSurface.make(context: nil)
        XCTAssertEqual(bundle.libraries.unimplemented, [])
        XCTAssertNil(bundle.page.observe(try XCTUnwrap(LoomReadRequest(.storyComposer, ["other"])), call, backend) { _ in })
        XCTAssertNil(bundle.page.observe(try XCTUnwrap(LoomReadRequest(.storyMentions, ["other", .null])), call, backend) { _ in })
        var mention: Value?
        bundle.page.observe(try XCTUnwrap(LoomReadRequest(.storyMentions, [.string(bundle.key), .null])), call, backend) { mention = $0.value }?()
        XCTAssertEqual(mention, .null)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("stories.composer") { args, call, update in
            LoomReadRequest(.storyComposer, args).flatMap { bundle.page.observe($0, call, backend) { update($0.value) } } ?? {}
        }
        libraries.implementAction("ui.publish") { values, _ in
            if let command = values.first { bundle.publish(command, nil) }
        }
        let source = """
        import stories
        import ui
        state snapshot = nil from stories.composer("\(bundle.key)")
        state colors = nil
        on readColors() { colors = snapshot.draftContext.active.colors }
        on video(enabled) { ui.publish(["setVideoMode", enabled]) }
        on selectGrid(rows) { ui.publish(["selectCollage", rows]) }
        on cancelGrid() { ui.publish(["cancelCollage"]) }
        on mute() { ui.publish(["toggleMute"]) }
        on tint(band, rgb, intensity) { ui.publish(["setTint", band, rgb, intensity]) }
        on adjustment(tool, value) { ui.publish(["setAdjustment", tool, value]) }
        Text("")
        """
        let code = try LoomCompiler.compile(source, libraries: libraries, trust: .app)
        let runtime = LoomRustSession(document: try Document(data: code.encoded()), environment: DefaultEnvironment(), libraries: libraries, trust: .app)
        runtime.activateSources()

        func field(_ key: String, in state: String = "snapshot") -> Value? {
            _ = runtime.flush()
            if state == "colors" { _ = runtime.handle("readColors") }
            guard case let .record(fields)? = runtime.value(of: state) else { return nil }
            return fields[key]
        }

        XCTAssertEqual(["hasCollage", "canChooseMedia"].map { field($0) }, [.bool(false), .bool(true)])
        XCTAssertEqual(field("videoMode"), .bool(false))
        XCTAssertTrue(runtime.handle("video", [.bool(true)]))
        XCTAssertEqual(field("videoMode"), .bool(true))
        XCTAssertTrue(runtime.handle("selectGrid", [.string("invalid")]))
        XCTAssertEqual(field("hasCollage"), .bool(false))
        XCTAssertTrue(runtime.handle("selectGrid", [.string("1-2")]))
        XCTAssertEqual(field("hasCollage"), .bool(true))
        XCTAssertEqual(field("collageRows"), .list([.int(1), .int(2)]))
        XCTAssertEqual(field("collageTotalCount"), .int(3))
        XCTAssertEqual(field("videoMode"), .bool(false))
        XCTAssertTrue(runtime.handle("cancelGrid"))
        XCTAssertEqual(field("hasCollage"), .bool(false))
        XCTAssertEqual(field("isMuted"), .bool(false))
        XCTAssertTrue(runtime.handle("mute"))
        XCTAssertEqual(field("isMuted"), .bool(true))
        XCTAssertTrue(runtime.handle("mute"))
        XCTAssertEqual(field("isMuted"), .bool(false))
        let untinted: Value = .null
        XCTAssertEqual(field("tints", in: "colors"), .list([untinted, untinted]))
        XCTAssertTrue(runtime.handle("tint", [.int(1), .int(0xff4d4d), .double(1.4)]))
        XCTAssertEqual(field("tints", in: "colors"), .list([untinted, .record(["color": .int(0xff4d4d), "intensity": .double(1)])]))
        XCTAssertTrue(runtime.handle("tint", [.int(2), .int(0x00ff00), .double(0.3)]))
        XCTAssertEqual(field("tints", in: "colors"), .list([untinted, .record(["color": .int(0xff4d4d), "intensity": .double(1)])]))
        XCTAssertEqual(field("curves", in: "colors"), .record([:]))
        let values = try XCTUnwrap(field("values", in: "colors"))
        XCTAssertTrue(runtime.handle("adjustment", [.string("invalid"), .double(0.5)]))
        XCTAssertEqual(field("values", in: "colors"), values)
    }

    func testACollageBeingFilledShowsItsFirstRowOnTop() throws {
        Hosts.prepare(); TestTheme.once
        let size = CGSize(width: 270, height: 480), bounds = CGRect(origin: .zero, size: size)
        for rows in ["1-1", "1-2", "2-1", "2-2", "1-1-1"] {
            let bundle = StoryCreationSurface.make(context: nil)
            var hosted: [String: LoomHostedLayer] = [:]
            let source = "ZStack { Media(\"storyCreation:stage\").frame(width: 270, height: 480); Media(\"storyCreation:overlay\").frame(width: 270, height: 480) }"
            let view = LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), frame: bounds, layers: { element in
                hosted[element.style.image] = bundle.layers(element)
                return hosted[element.style.image]
            })
            view.updateNow()
            bundle.publish(.list([.string("selectCollage"), .string(rows)]), nil)

            let screen = try XCTUnwrap(view.layer), parts = try XCTUnwrap(hosted["storyCreation:overlay"]?.layer.sublayers)
            let cells = try XCTUnwrap(parts.first?.sublayers).map { $0.convert($0.bounds, to: screen) }
            XCTAssertEqual(cells, StoryPhotoCollage(rowsKey: rows).frames(in: bounds), rows)
            let note = try XCTUnwrap(parts.last)
            XCTAssertEqual(note.convert(note.bounds, to: screen), StoryNotePlacement().frame(in: size), rows)
            XCTAssertEqual(hosted["storyCreation:stage"]?.layer.convert(CGPoint.zero, to: screen), .zero, rows)
            XCTAssertEqual(hosted["storyCreation:stage"]?.playsMedia, true, rows)
        }
    }

    private final class Context: TestAccountContext, ReactionsContextProviding {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        private lazy var offline = try! OfflineAccount.open(at: folder.path).account
        private lazy var liveEngine = TelegramEngine(account: offline)
        private lazy var stars = liveEngine.payments.peerStarsContext()
        lazy var reactions = Reactions(liveEngine)
        var reactionSettings: ReactionSettings { .default }
        lazy var backend = LoomAppDataAccountBackend(engine: liveEngine, hooks: LoomAppDataAccountHooks(visibility: .single(.init(hiddenPeerIds: [], isPrivate: false) { _ in true })))
        override var account: Account { offline }
        override var engine: TelegramEngine { liveEngine }
        override var starsContext: StarsContext { stars }
        deinit { try? FileManager.default.removeItem(at: folder) }
    }

    func testCaptionsCanBeReadOnTheDarkGroundOfAStoryInEveryTheme() throws {
        func fields(in view: LoomPlatformView) -> [ChatInputTextView] { view.subviews.flatMap { [$0].compactMap(ChatInputTextView.owner(of:)) + fields(in: $0) } }
        let helpers = HeadlessIsolatedHelpers(), platform = Platform.current, context = Context()
        Hosts.prepare()
        helpers.handle("CodeHighlightService") { _, answer in answer(.reply(Data([0, 0, 0, 0, 3, 0, 0, 0, 25, 0, 0, 0]))) }
        Platform.install(Platform.headless(isolatedHelpers: helpers))
        defer {
            Platform.install(platform)
            TestTheme.install()
        }
        let entities = [MessageTextEntity(range: 0 ..< 4, type: .BlockQuote(isCollapsed: false)), MessageTextEntity(range: 5 ..< 10, type: .Pre(language: "swift"))], colored = expectation(description: "code")
        CodeSyntax.syntax(code: "let a", language: "swift", theme: SyntaxterTheme(colors: [:])) { _ in colored.fulfill() }
        wait(for: [colored], timeout: 10)
        let document = try Document(data: LoomCompiler.compile("Media(\"storyCreation:caption\").frame(width: 300, height: 60)").encoded())
        for palette in [dayClassicPalette, whitePalette, nightAccentPalette, systemPalette, darkPalette, monochromePalette, monochromeDarkPalette] {
            TestTheme.install(palette)
            let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 300, height: 60), media: StoryCreationSurface.make(context: nil).media)
            view.updateNow()
            let field = try XCTUnwrap(fields(in: view).first)
            XCTAssertLessThan(field.inputView.selectionColor.lightness, 0.7, palette.name)
            XCTAssertTrue(field.theme.fontSize == 14 && field.theme.grayTextColor == PlatformColor.white.withAlphaComponent(0.72), palette.name)
            let comment = GroupCallMessagesContext.Message(id: .init(space: .remote, id: 1), stableId: 1, isIncoming: true, author: nil, isFromAdmin: false, text: "told\nlet a", entities: entities, date: 0, lifetime: 10, paidStars: nil)
            for spans in [StoryChromeView.captionValue(text: comment.text, entities: entities, context: context, anchor: nil, arguments: nil), StoryStreamRowFactory(context: context, registry: LoomHostText(limit: 8), images: StoryStreamImages(context: context)).makeRow(comment, id: "1", position: nil).copyText] {
                let caption = LoomCaptionContent(spans.captionSpans()), inks = (caption.runs.compactMap(\.ink) + caption.blockData.map(\.colors.main)).map { PlatformColor($0) }
                XCTAssertTrue(inks.count > 4 && inks.allSatisfy { $0.lightness > 0.35 }, "\(palette.name) \(inks.map(\.hexString))")
            }
        }
    }

    func testThePageHearsHowManyPhotosWereChosenAndHowManyFit() throws {
        let panels = StandInPanels(), photos = (1...11).map { URL(fileURLWithPath: "/\($0).jpg") }
        (panels.answer, panels.others) = (photos[0], Array(photos[1...]))
        Hosts.prepare(); TestTheme.once
        let usual = Platform.current
        Platform.install(Platform.headless(filePanels: panels))
        defer { Platform.install(usual) }
        let page = "state heard = []\non photosChosen(limit, count) { heard = [limit, count] }\nText(\"\")"
        let view = LoomView(document: try Document(data: LoomCompiler.compile(page).encoded()), frame: CGRect(x: 0, y: 0, width: 420, height: 700))
        let window = Hosts.current.dialogWindow(view, title: "", background: .black, isDark: true)
        let bundle = StoryCreationSurface.make(context: nil), end = Date(timeIntervalSinceNow: 10)
        withExtendedLifetime((bundle, window)) {
            bundle.publish(.list([.string("choosePhotos")]), view)
            while view.runtime.value(of: "heard") == .list([]), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        }
        XCTAssertEqual(view.runtime.value(of: "heard"), .list([.int(10), .int(11)]))
    }

    func testAMirroredReactionPlateTurnsTheSameWay() throws {
        let url = URL(fileURLWithPath: #filePath + "/../../../Sources/StoriesUI/Loom/stories.viewer.chrome.loomb").standardizedFileURL
        let area: Value = ["id": "area", "kind": "reaction", "x": 100, "y": 200, "w": 100, "h": 40, "rotation": 45, "flipped": true, "dark": false, "count": 0, "sticker": ""]
        let host = LoomLayerHost(document: try Document(data: LoomScreenBuild.binary(at: url, profile: .telegram)), initialState: ["areas": ["items": [area]]], size: CGSize(width: 360, height: 640), trust: .app)
        XCTAssertEqual([246, 190].map { host.element(at: CGPoint(x: 176, y: $0), where: { $0.style.id == "area.cover" }) != nil }, [true, false])
    }

    func testAFilmInANewStoryTakesTheCompositionPlayerNotTheOneForFiles() {
        Hosts.prepare(); TestTheme.once
        let usual = Platform.current, films = StandInFilms()
        Platform.install(Platform.headless(films: films))
        defer { Platform.install(usual) }
        _ = StoryCreationSurface.make(context: nil)
        XCTAssertEqual(films.players.map { $0 === films.composed }, [true], "the film went to the player that knows only files")
    }

    func testViewerSessionAnswersItsOwnReadsAndActions() throws {
        Hosts.prepare(); TestTheme.once
        let context = Context(window: TestWindow.make(CGSize(width: 900, height: 700))), backend = context.backend, call = LoomCall(trust: .app) { _, _ in }
        let session = StoryViewerLoomLibrary.Session(context: context, stories: EmptyStories(), initialId: nil, analyticsContext: nil)
        XCTAssertNil(session.observe(try XCTUnwrap(LoomReadRequest(.storyViewer, ["other"])), call, backend) { _ in })
        var emitted: Value?
        let stop = try XCTUnwrap(session.observe(try XCTUnwrap(LoomReadRequest(.storyViewer, [.string(session.sessionKey)])), call, backend) { emitted = $0.value })
        if case let .record(fields)? = emitted { XCTAssertEqual(fields["ready"], .bool(false)) } else { XCTFail("Expected viewer state record") }
        stop()
        XCTAssertFalse(session.perform(try XCTUnwrap(LoomActionRequest(.viewerStealth, ["other", "ticket"])), call, backend))
        XCTAssertTrue(session.perform(try XCTUnwrap(LoomActionRequest(.viewerStealth, [.string(session.sessionKey), "ticket"])), call, backend))
        session.close()
        XCTAssertFalse(session.perform(try XCTUnwrap(LoomActionRequest(.viewerStealth, [.string(session.sessionKey), "ticket"])), call, backend))
    }
}
