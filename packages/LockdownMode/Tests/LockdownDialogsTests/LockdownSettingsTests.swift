import Foundation
import ImageDecodeXPC
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramTheme
import XCTest
#if os(macOS)
import LoomAppKit
#else
import LoomSignalBridge
#endif
@testable import LockdownDialogs
@testable import LockdownMode

final class LockdownSettingsTests: XCTestCase {
    private let suite = "LockdownSettingsTests-\(UUID().uuidString)", previous = LockdownMode.defaults
    private let call = LoomCall(trust: .app) { _, _ in }
    #if os(macOS)
    private lazy var window: HandlerWindow = {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }()
    #else
    private lazy var window: HandlerWindow = PortableWindow(size: CGSize(width: 800, height: 600))
    #endif
    private lazy var settings = LockdownDialogsLoomScreens.settings { [unowned self] _ in window }

    override func setUpWithError() throws {
        AlertsTestTheme.installIfNeeded()
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [unowned self] in window }, loomEnvironment: { _ in LoomUIEnvironment { LoomUIContext(theme: .telegram(theme.colors, nextIcon: nil), localize: { $0 }) } }))
        LockdownMode.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        LockdownMode.setRule(.allow, for: .rareImageFormats)
    }

    override func tearDown() {
        LockdownMode.defaults.removePersistentDomain(forName: suite)
        LockdownMode.defaults = previous
    }

    private func question() throws -> LoomScreenController { try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomScreenModal).screen }

    func testTheStateListsEveryRuleAndFollowsTheCommands() throws {
        var states: [LockdownDialogsLoomScreens.State] = []
        let subscription = settings.state.start(next: { states.append($0) })
        defer { subscription.dispose() }
        XCTAssertEqual(states.map(\.enabled), [false])
        XCTAssertEqual(states.last?.categories.map(\.id), LockdownMode.Category.allCases.map(\.rawValue))
        let links = try XCTUnwrap(states.last?.categories.first { $0.id == "links" })
        XCTAssertEqual([links.supported, [links.rule, links.defaultRule]], [["allow", "ask", "never"], ["ask", "ask"]])
        settings.enable()
        settings.setRule("links", "never")
        XCTAssertEqual(states.map(\.enabled), [false, true, true])
        XCTAssertEqual(states.map { $0.categories.first { $0.id == "links" }?.rule }, ["ask", "ask", "never"])
        LockdownMode.isEnabled = false
        XCTAssertEqual(states.map(\.enabled), [false, true, true, false])
        subscription.dispose()
        settings.setRule("links", "allow")
        XCTAssertEqual(states.count, 4)
    }

    func testUnknownAndUnsupportedRulesChangeNothing() {
        settings.enable()
        let rules = LockdownMode.Category.allCases.map(LockdownMode.rule)
        for (category, rule) in [("unknown", "allow"), ("links", "unknown"), ("webPayments", "ask"), ("", "")] { settings.setRule(category, rule) }
        XCTAssertEqual(LockdownMode.Category.allCases.map(LockdownMode.rule), rules)
    }

    func testTheModeStaysOnUntilTheQuestionIsConfirmed() throws {
        settings.enable()
        for answer in [Value.bool(false), .null] {
            settings.disable(call, "Title", "Text", "Off")
            let screen = try question()
            XCTAssertEqual(["title", "information", "action"].map { screen.loomView?.runtime.value(of: $0) }, ["Title", "Text", "Off"])
            XCTAssertTrue(LockdownMode.isEnabled)
            screen.finish(answer)
            XCTAssertTrue(LockdownMode.isEnabled)
        }
        settings.disable(call, "Title", "Text", "Off")
        try question().finish(.bool(true))
        XCTAssertFalse(LockdownMode.isEnabled)
    }

    func testTheSliderOfTheQuestionShowsItsTrackAndThumb() throws {
        settings.enable()
        settings.disable(call, "Title", "Text", "Off")
        let view = try XCTUnwrap(question().loomView), track = try XCTUnwrap(view.element(id: "slider")?.children.first), thumb = try XCTUnwrap(view.element(id: "thumb"))
        XCTAssertEqual(try [track, thumb].map { try XCTUnwrap(view.theme.colorOrNil($0.style.background)) }, [theme.colors.grayBackground.cgColor, theme.colors.accent.cgColor])
        _ = view.handle("sliderShown", [.double(1)])
        view.updateNow()
        XCTAssertEqual(try view.theme.colorOrNil(XCTUnwrap(view.element(id: "thumb")).style.background), theme.colors.redUI.cgColor)
    }

    func testWithoutAWindowTheModeStaysOn() {
        let settings = LockdownDialogsLoomScreens.settings { _ in nil }
        settings.enable()
        settings.disable(call, "Title", "Text", "Off")
        XCTAssertTrue(LockdownMode.isEnabled)
    }

    private func alone(_ test: String = #function, _ body: () -> Void) throws {
        guard #available(macOS 14.2, *) else { throw XCTSkip("needs macOS 14.2") }
        let key = "LOCKDOWN_SETTINGS_TEST", name = "LockdownDialogsTests.LockdownSettingsTests/" + test.replacingOccurrences(of: "()", with: "")
        XCTAssertFalse(ImageDecodeImageIOPolicy.formatsRestricted)
        guard ProcessInfo.processInfo.environment[key] == nil else { return body() }
        let process = Process()
        #if os(macOS)
        process.arguments = ["-XCTest", name, Bundle(for: Self.self).bundlePath]
        #else
        process.arguments = [name]
        #endif
        process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0])
        process.environment = ProcessInfo.processInfo.environment.merging([key: "1"]) { $1 }
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testThePictureServiceFollowsTheRuleFromTheStart() throws {
        try alone {
            LockdownMode.isEnabled = true
            LockdownMode.setRule(.never, for: .rareImageFormats)
            _ = settings
            XCTAssertTrue(ImageDecodeImageIOPolicy.formatsRestricted)
        }
    }

    func testThePictureServiceFollowsTheRuleWhenTheModeIsTurnedOn() throws {
        try alone {
            settings.setRule("rareImageFormats", "never")
            XCTAssertFalse(ImageDecodeImageIOPolicy.formatsRestricted)
            settings.enable()
            XCTAssertTrue(ImageDecodeImageIOPolicy.formatsRestricted)
        }
    }

    func testThePictureServiceFollowsAChangedRule() throws {
        try alone {
            settings.enable()
            XCTAssertFalse(ImageDecodeImageIOPolicy.formatsRestricted)
            settings.setRule("rareImageFormats", "never")
            XCTAssertTrue(ImageDecodeImageIOPolicy.formatsRestricted)
        }
    }
}
