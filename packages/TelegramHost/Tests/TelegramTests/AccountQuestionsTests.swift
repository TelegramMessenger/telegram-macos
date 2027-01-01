@testable import AppWiring
@testable import ChatUI
import Foundation
import InputDataUI
import LoomCompiler
import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
@testable import TelegramHelpers
import ThemeTestSupport
@testable import TelegramStart
import XCTest

final class AccountQuestionsTests: OfflineWindowTests {
    private var pages: [LoomScreenController] { LoomModals.controllers(in: Self.window).compactMap { ($0 as? LoomScreenModal)?.screen } }

    private func entry(_ context: StartContext) -> SuggestedLocalizationEntry? {
        value(context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.SuggestedLocalization())) ?? nil
    }

    func testPlaybackFollowsThePageThatOwnsIt() throws {
        let context = try XCTUnwrap(Self.context, Self.problem), sources = context.loomUI.context.libraries, compile = LoomCompilation.compile
        LoomCompilation.compile = { (try LoomCompiler.compile($0, prelude: $1, libraries: $2, trust: $3), [:]) }
        defer { LoomCompilation.compile = compile }
        func call(_ page: LoomView) -> LoomCall { LoomCall(origin: page, trust: .app, send: { _, _ in }) }
        let id = EngineMessage.Id(peerId: OfflineAccountSeed.groupId, namespace: Namespaces.Message.Cloud, id: 6)
        let message = try XCTUnwrap(value(context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id))) ?? nil)._asMessage()
        let file = try XCTUnwrap(message.media.first as? TelegramMediaFile)
        func player(_ elapsed: Double) throws -> LoomView {
            let player = LoomResourcePlayback(allowed: { true }, start: { update in
                update(.playing(elapsed, 20))
                return {}
            })
            let media = SingleTimeMedia(message, file, player) { _, _ in }
            let screen = try LoomScreenController(.screen(id: "app", bundled: "import app\nstate data = nil from app.playbackState(\"media\")\nRect()"), environment: context.loomUI)
            screen.account = context
            _ = screen.hostObject("page") { media }
            _ = screen.hostObject("playback.media") { player }
            addTeardownBlock { _ = screen }
            _ = screen.view
            let view = try XCTUnwrap(screen.loomView)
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
        XCTAssertTrue(Self.wait(60) { !pages.isEmpty })
        let page = try XCTUnwrap(pages.first)
        XCTAssertEqual(page.screenId, "settings.language.suggestion")
        guard case let .record(data) = page.loomView?.runtime.value(of: "data") else { return XCTFail("no data") }
        XCTAssertEqual(data["header"], "Выберите язык")
        XCTAssertEqual(page.loomView?.handle("other"), true)
        XCTAssertTrue(Self.wait(60) { entry(context)?.isSeen == true })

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
        XCTAssertTrue(Self.wait(60) { pages.last?.screenId == "location.picker" })
        let view = try XCTUnwrap(pages.last?.loomView)
        func picked() -> Value? { if case let .record(pick)? = view.runtime.value(of: "pick") { return pick["location"] == .null ? nil : pick["kind"] } else { return nil } }
        XCTAssertTrue(Self.wait(60) { picked() == "user" })
        let map = view.convert(view.rect(of: try XCTUnwrap(view.element(id: "map"))), to: nil)
        for (kind, share) in [(PlatformEventKind.mouseDown, 0.0), (.mouseDragged, 0.5), (.mouseDragged, 1), (.mouseUp, 1)] {
            let point = CGPoint(x: map.midX + 60 + offset.x * share, y: map.midY - 60 + offset.y * share)
            Self.window.sendEvent(DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: Self.window, clickCount: 1, location: point))
        }
        XCTAssertTrue(Self.wait(60) { picked() == "custom" })
        XCTAssertTrue(view.handle("sendCurrent"))
        XCTAssertTrue(Self.wait(60) { !sent.isEmpty })
        func down(_ latitude: Double) -> Double { (1 - asinh(tan(latitude * .pi / 180)) / .pi) / 2 }
        let (top, middle, bottom) = (down(place.latitude + 0.0025), down(place.latitude), down(place.latitude - 0.0025))
        let side = min(Double(map.width) / (0.005 / 360), Double(map.height) / (2 * max(middle - top, bottom - middle)))
        XCTAssertEqual(try XCTUnwrap(sent.first).latitude, atan(sinh(.pi * (1 - 2 * (middle - Double(offset.y) / side)))) * 180 / .pi, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(sent.first).longitude, place.longitude - Double(offset.x) / side * 360, accuracy: 1e-6)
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
            XCTAssertTrue(Self.wait(60) { page.runtime.value(of: slot) == answer.2 }, id)
        }
    }

    func testTheNoticeOfAConfirmedLoginOpensActiveSessionsInTheMainPartOfTheWindow() throws {
        let context = try XCTUnwrap(Self.context, Self.problem), navigation = context.bindings.rootNavigation()
        let list = try XCTUnwrap(LoomScreens.controller("chatlist.list", context: context) as? LoomScreenController)
        LoomPictureBackends.current = BlankInkBackend()
        var opened: [String?] = []
        navigation.pushInterceptor = {
            opened.append(($0 as? LoomScreenController)?.screenId)
            return true
        }
        defer { navigation.pushInterceptor = nil }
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
