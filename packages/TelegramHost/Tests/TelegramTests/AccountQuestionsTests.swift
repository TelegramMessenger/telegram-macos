@testable import AppWiring
import Foundation
import InputDataUI
import LoomCompiler
import LoomCore
import LoomSignalBridge
import LoomTelegramAPI
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
@testable import TelegramStart
import XCTest

private final class EmptyPictures: LoomInkBackend {
    private let picture = LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 0, 0])

    func image(of picture: LoomVectorPicture) -> LoomPixelImage? { self.picture }
    func image(of scene: LoomInkScene, width: Int, height: Int, space: LoomColorSpace?, over previous: LoomPixelImage?) -> LoomPixelImage? { picture }
    func draw(_ scene: LoomInkScene, in context: LoomDrawingContext, dirtyRect: CGRect) -> Bool { false }
}

final class AccountQuestionsTests: XCTestCase {
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString), window = PortableWindow(size: TelegramStart.size)
    private static var context: StartContext?, libraries: StartLibraries?, account: Disposable?, logger: Logger?, problem = "the account is not open"

    override class func setUp() {
        StartTheme.install()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let opened = try StartFolder(folder.appendingPathComponent("root"), warn: { _ in })
            let shared = StartAccounts.open(opened, encryption: try XCTUnwrap(opened.encryption), usesTestServers: true), accounts = shared.openAccounts!
            logger = .shared
            let libraries = StartLibraries(shared, window: window), subscriptions = DisposableSet()
            subscriptions.add(accounts.signIns.start(next: { request in
                if let account = request?.account { OfflineAccountSeed.run(folder.path, account: account, accounts: accounts, accountManager: shared.accountManager, folder: folder.path) }
            }))
            subscriptions.add((accounts.states |> deliverOnMainQueue).start(next: { state in
                context = context ?? state.primary.map { StartContext($0, shared: shared, window: window, environment: LoomUIEnvironment { libraries.context() }) }
            }))
            (self.libraries, account) = (libraries, subscriptions)
            accounts.start()
            _ = wait { context != nil }
            let navigation = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
            context?.bindings = AccountContextBindings(rootNavigation: { navigation })
        } catch {
            problem = "\(error)"
        }
    }

    override class func tearDown() {
        LoomModals.closeAll(in: window)
        context?.cleanup()
        account?.dispose()
        (context, libraries, account) = (nil, nil, nil)
        try? FileManager.default.removeItem(at: folder)
    }

    private var pages: [LoomScreenController] { LoomModals.controllers(in: Self.window).compactMap { ($0 as? LoomScreenModal)?.screen } }

    private func entry(_ context: StartContext) -> SuggestedLocalizationEntry? {
        var entry: SuggestedLocalizationEntry??
        let reads = (context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.SuggestedLocalization()) |> deliverOnMainQueue).start(next: { entry = .some($0) })
        defer { reads.dispose() }
        XCTAssertTrue(Self.wait { entry != nil })
        return entry ?? nil
    }

    func testPlaybackAndMediaHistoryFollowThePageThatOwnsThem() throws {
        let context = try XCTUnwrap(Self.context, Self.problem), sources = context.loomUI.context.libraries
        func page(_ library: String, _ source: String, key: String, object: AnyObject) throws -> LoomView {
            let document = try LoomCompiler.compile("import \(library)\nstate data = nil from \(library).\(source)\nRect()", libraries: sources)
            let screen = try LoomScreenController(.binary(document.encoded()), environment: context.loomUI)
            screen.account = context
            _ = screen.hostObject(key) { object }
            addTeardownBlock { _ = screen }
            _ = screen.view
            let view = try XCTUnwrap(screen.loomView)
            view.trust = .app
            return view
        }
        func call(_ page: LoomView) -> LoomCall { LoomCall(origin: page, trust: .app, send: { _, _ in }) }
        func player(_ elapsed: Double) throws -> LoomView {
            let player = LoomResourcePlayback(allowed: { true }, start: { _, update in
                update(.playing(elapsed, 20))
                return {}
            }, dissolve: { _, _, _ in })
            let view = try page("app", "playbackState(\"media\")", key: "playback.media", object: player)
            sources.callAction("app.playMedia", [], call(view))
            return view
        }
        let first = try player(3), second = try player(9)
        XCTAssertEqual(first.runtime.value(of: "data"), ["phase": "playing", "current": .double(3), "duration": .double(20), "time": .null])
        sources.callAction("app.stopMedia", [], call(first))
        XCTAssertEqual(first.runtime.value(of: "data"), ["phase": "finished"])
        XCTAssertEqual(second.runtime.value(of: "data"), ["phase": "playing", "current": .double(9), "duration": .double(20), "time": .null])
        sources.callAction("app.stopMedia", [], call(second))
        XCTAssertEqual(second.runtime.value(of: "data"), ["phase": "finished"])

        final class MediaHistoryPage: LoomPageBackend {
            let name: String
            let saved: Bool
            let onPage: (String) -> Void
            init(_ name: String, saved: Bool, onPage: @escaping (String) -> Void) { (self.name, self.saved, self.onPage) = (name, saved, onPage) }
            func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
                guard read.operation == (saved ? .mediaSavedMessages : .mediaPolls) else { return nil }
                emit(LoomAppDataUpdate(["ready": true, "name": .string(name)]))
                return {}
            }
            func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
                switch (saved, action.fields) {
                case (true, .savedPage(let direction)), (false, .pollsPage(let direction)):
                    onPage(name + "." + direction)
                    return true
                default: return false
                }
            }
            func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { false }
        }
        var requests: [String] = []
        func history(_ name: String, saved: Bool = false) throws -> LoomView {
            try page(saved ? "peerMediaSavedMessages" : "peerMediaPolls", "state()", key: "page", object: MediaHistoryPage(name, saved: saved) { requests.append($0) })
        }
        let saved = try history("saved", saved: true), polls = try history("polls"), other = try history("other")
        XCTAssertEqual(saved.runtime.value(of: "data"), ["ready": true, "name": "saved"])
        XCTAssertEqual(polls.runtime.value(of: "data"), ["ready": true, "name": "polls"])
        XCTAssertEqual(other.runtime.value(of: "data"), ["ready": true, "name": "other"])
        sources.callAction("peerMediaSavedMessages.page", ["older"], call(saved))
        sources.callAction("peerMediaPolls.page", ["newer"], call(polls))
        sources.callAction("peerMediaPolls.page", ["older"], call(other))
        sources.callAction("peerMediaPolls.page", ["older"], call(saved))
        XCTAssertEqual(requests, ["saved.older", "polls.newer", "other.older"])
    }

    func testTheQuestionAboutTheLanguageOpensAndIsNotRepeatedAfterItsAnswer() throws {
        let context = try XCTUnwrap(Self.context, Self.problem), requests = Atomic<[String]>(value: [])
        let ask = {
            askForLanguage(context, system: "ru") { code in
                _ = requests.modify { $0 + [code] }
                return .single(LanguageSuggestion(code: code, languages: [("en", "English"), ("ru", "Русский")].map {
                    LocalizationInfo(languageCode: $0, baseLanguageCode: nil, customPluralizationCode: nil, title: $1, localizedTitle: $1, isOfficial: true, totalStringCount: 1, translatedStringCount: 1, platformUrl: "")
                }, header: "Выберите язык", other: "Другой"))
            }
        }
        let first = ask()
        defer { first.dispose() }
        XCTAssertTrue(Self.wait { !pages.isEmpty })
        let page = try XCTUnwrap(pages.first)
        XCTAssertEqual(page.screenId, "settings.language.suggestion")
        guard case let .record(data) = page.loomView?.runtime.value(of: "data") else { return XCTFail("no data") }
        XCTAssertEqual(data["header"], "Выберите язык")
        XCTAssertEqual(page.loomView?.handle("other"), true)
        XCTAssertTrue(Self.wait { entry(context)?.isSeen == true })

        let second = ask()
        defer { second.dispose() }
        XCTAssertEqual(entry(context)?.languageCode, "ru")
        XCTAssertEqual(requests.with { $0 }, ["ru"])
    }

    func testTheLocationPickerSendsThePlaceUnderItsPin() throws {
        let context = try XCTUnwrap(Self.context, Self.problem), location = try XCTUnwrap(Platform.current.location as? HeadlessLocation), before = location.result
        let place = try XCTUnwrap(PlatformCoordinate(latitude: 25.2, longitude: 55.27)), offset = CGPoint(x: 48, y: -36)
        location.result = .success(try XCTUnwrap(PlatformLocationFix(latitude: place.latitude, longitude: place.longitude, accuracy: 40, date: Date())))
        defer { location.result = before }
        var sent: [TelegramMediaMap] = []
        let select: (TelegramMediaMap) -> Void = { sent.append($0) }
        LoomScreens.present("location.picker", context: context, state: ["destination": "select"], native: ["select": select], window: Self.window)
        XCTAssertTrue(Self.wait { pages.last?.screenId == "location.picker" })
        let view = try XCTUnwrap(pages.last?.loomView)
        func picked() -> Value? { if case let .record(pick)? = view.runtime.value(of: "pick") { return pick["location"] == .null ? nil : pick["kind"] } else { return nil } }
        XCTAssertTrue(Self.wait { picked() == "user" })
        let map = view.convert(view.rect(of: try XCTUnwrap(view.element(id: "map"))), to: nil)
        for (kind, share) in [(PlatformEventKind.mouseDown, 0.0), (.mouseDragged, 0.5), (.mouseDragged, 1), (.mouseUp, 1)] {
            let point = CGPoint(x: map.midX + 60 + offset.x * share, y: map.midY - 60 + offset.y * share)
            Self.window.sendEvent(DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: Self.window, clickCount: 1, location: point))
        }
        XCTAssertTrue(Self.wait { picked() == "custom" })
        XCTAssertTrue(view.handle("sendCurrent"))
        XCTAssertTrue(Self.wait { !sent.isEmpty })
        let wanted = try XCTUnwrap(DesktopMapCamera(place, span: 0.005, in: map.size).moved(by: offset, in: map.size).center)
        XCTAssertEqual(try XCTUnwrap(sent.first).latitude, wanted.latitude, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(sent.first).longitude, wanted.longitude, accuracy: 1e-6)
    }

    func testAPageGetsTheCountryAndTheNumberThatAPersonPicks() throws {
        let context = try XCTUnwrap(Self.context, Self.problem)
        defer { LoomModals.closeAll(in: Self.window) }
        for (id, tap, argument, slot, list, answer) in [
            ("payments.shippinginfo", "select", "country", "country", "input.values", ("pick", [.int(1)], Value.string("DE"))),
            ("invite.edit", "open", "count", "uses", "input.number", ("primary", [], .int(7)))
        ] as [(String, String, Value, String, String, (String, [Value], Value))] {
            let page = try XCTUnwrap(LoomScreens.present(id, context: context, state: ["peerId": "0"], window: Self.window)?.screen.loomView, id)
            page.runtime.set("address1", "")
            page.runtime.set("countries", [["id": "AT", "title": "Austria"], ["id": "DE", "title": "Germany"]])
            XCTAssertTrue(page.handle(tap, [argument]), id)

            let picker = try XCTUnwrap(pages.last, id)
            XCTAssertEqual(picker.screenId, list)
            picker.loomView?.runtime.set("base", 7)
            XCTAssertEqual(picker.loomView?.handle(answer.0, answer.1), true, id)
            XCTAssertTrue(Self.wait { page.runtime.value(of: slot) == answer.2 }, id)
        }
    }

    func testTheNoticeOfAConfirmedLoginOpensActiveSessionsInTheMainPartOfTheWindow() throws {
        let context = try XCTUnwrap(Self.context, Self.problem), navigation = context.bindings.rootNavigation()
        let list = try XCTUnwrap(LoomScreens.controller("chatlist.list", context: context) as? LoomScreenController)
        let pictures = LoomPictureBackends.current
        LoomPictureBackends.current = EmptyPictures()
        var opened: [String?] = []
        navigation.pushInterceptor = {
            opened.append(($0 as? LoomScreenController)?.screenId)
            return true
        }
        defer {
            navigation.pushInterceptor = nil
            LoomPictureBackends.current = pictures
        }
        _ = list.view
        XCTAssertNil(list.navigationController)
        XCTAssertTrue(list.handle("openSessions"))
        XCTAssertEqual(opened, ["settings.sessions"])
    }

    func testTheNoticeAboutALimitedAccountComesAtMostEveryFiveMinutesAndOnlyInTheActiveWindow() {
        let window = PortableWindow(size: TelegramStart.size), events = ValuePipe<Void>(), present = LoomToast.presentProvider
        var toasts = 0, isAllowed = true, now: TimeInterval = 1_000
        LoomToast.presentProvider = { _, shown in
            toasts += shown === window ? 1 : 0
            return {}
        }
        let notices = showLimitedAccountNotices(events.signal(), in: window, isAllowed: { isAllowed }, now: { now })
        defer {
            notices.dispose()
            LoomToast.presentProvider = present
        }
        for (time, isActive, isUnlocked, shown) in [(1_000, false, true, 0), (1_001, true, false, 0), (1_002, true, true, 1), (1_301, true, true, 1), (1_302, true, true, 2)] as [(TimeInterval, Bool, Bool, Int)] {
            (now, window.isKeyWindow, isAllowed) = (time, isActive, isUnlocked)
            events.putNext(())
            XCTAssertEqual(toasts, shown, "at \(time)")
        }
    }
}
