@testable import ClientApp
import ClientSecurity
import ClientTestSupport
import ClientSession
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class SampleApp {
    private static let parts = [("lock", "lock"), ("gallery", "gallery"), ("modal", "modal-page"), ("player", "player"), ("page", "page"), ("settings", "settings"), ("contacts", "contacts"), ("folders", "folders"), ("search", "found"), ("chats", "chats"), ("history", "history")]

    private static let roots: URL = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("client-tests-roots")
        try? FileManager.default.removeItem(at: folder)
        return folder
    }()

    let app: ClientApp
    var account: Account { opened! }
    private var opened: Account?
    private let root: URL
    var size = CGSize(width: 1100, height: 1600)
    private var time = 0.0

    init(_ test: XCTestCase, _ options: [String] = [], passcode: String? = nil, opensSettings: Bool = true) throws {
        _ = clientTestLogs
        root = Self.roots.appendingPathComponent(UUID().uuidString)
        let documents = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/fixtures").standardized
        let settings = try ClientOptions(["--root", root.path, "--documents", documents.path, "--sample"] + options)
        if let passcode { try ClientVault(root: settings.root).enable(passcode) }
        app = try ClientApp(settings)
        app.start()
        if passcode == nil { try enter(test, opensSettings: opensSettings) }
    }

    func enter(_ test: XCTestCase, opensSettings: Bool = true) throws {
        guard case let .ready(account)? = test.first(app.session.state.get(), where: { if case .ready = $0 { true } else { false } }) else { throw Failure("no sample account") }
        opened = account
        guard opensSettings else { return }
        try tap("settings-open")
        try settle("settings") { shows("privacy") }
    }

    var page: Screen? { app.screens["page"] }
    var title: String { shown("page", "title") }
    var sheet: String { shown("modal", "title") }
    var dialog: String { shown("dialog", "text") }
    var place: String { shown("place", "title") }
    var history: ClientHistory? { app.main?.history }
    var selected: String { app.screens["chats"]?.value("selected").asString ?? "" }

    var rows: [PeerAndThreadId] {
        let rows = app.screens["chats"]?.value("rows").fields
        return ["pinned", "rest"].flatMap { rows?[$0]?.asList ?? [] }.compactMap { $0.fields?["id"]?.asString.flatMap(PeerAndThreadId.init(row:)) }
    }

    var chats: [PeerId] { rows.filter { $0.threadId == nil }.map(\.peerId) }

    private func shown(_ part: String, _ name: String) -> String { app.window?.value(part).fields?[name]?.asString ?? "" }

    func draw() {
        app.window?.frame(size, scale: 1, time: time)
        time += 0.1
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
    }

    func settle(_ what: String, _ done: () -> Bool) throws {
        let end = Date().addingTimeInterval(20)
        repeat { draw() } while !done() && Date() < end
        if !done() { throw Failure("no \(what), only \([title, sheet, dialog].filter { !$0.isEmpty })") }
    }

    private static func find(_ name: String, _ screen: Screen?) -> (element: Element, center: CGPoint)? {
        var ids: Element?, shown: Element?
        screen?.root.forEachDescendant { element in
            if element.style.hidden { return }
            if element.style.id == name { ids = ids ?? element } else if element.kind == .text ? element.style.text == name : element.style.image == name { shown = shown ?? element }
        }
        guard let found = ids ?? shown else { return nil }
        var pose = Painter.pose(found), parent = found.parent
        while let outer = parent {
            if outer.kind.isScroll { pose = pose.then(.translation(-Double(outer.scrollOffset.x), -Double(outer.scrollOffset.y))) }
            if !outer.kind.isTransparent { pose = pose.then(Painter.pose(outer)) }
            parent = outer.parent
        }
        return (found, pose.apply(CGPoint(x: found.frame.width / 2, y: found.frame.height / 2)))
    }

    private func find(_ name: String) -> (element: Element, center: CGPoint)? {
        for (part, place) in Self.parts {
            guard let area = Self.find(place, app.window), let found = Self.find(name, part == "lock" ? app.lock.screen : app.screens[part]) else { continue }
            return (found.element, CGPoint(x: area.center.x - area.element.frame.width / 2 + found.center.x, y: area.center.y - area.element.frame.height / 2 + found.center.y))
        }
        return Self.find(name, app.window)
    }

    func shows(_ name: String) -> Bool { find(name) != nil }

    func draw(_ frames: Int) { (0 ..< frames).forEach { _ in draw() } }

    func texts(_ name: String) -> [String] {
        var texts: [String] = []
        find(name)?.element.forEachDescendant { if $0.kind == .text, !$0.style.text.isEmpty { texts.append($0.style.text) } }
        return texts
    }

    func texts() -> [String] {
        var texts: [String] = []
        for screen in [app.window] + Array(app.screens.values) { screen?.root.forEachDescendant { texts.append($0.style.text) } }
        return texts
    }

    var visible: [String] {
        var texts: [String] = []
        func read(_ screen: Screen?) {
            screen?.root.forEachDescendant { element in
                if element.kind == .media { read(app.window?.embedded?(Painter.source(element))) } else if !element.style.text.isEmpty { texts.append(element.style.text) }
            }
        }
        read(app.window)
        return texts
    }

    func tap(_ name: String, button: UInt32 = 0, clicks: Int = 1) throws {
        try settle(name) { shows(name) }
        if let center = find(name)?.center { for count in 1 ... clicks { click(center, button: button, clicks: count) } }
    }

    func drag(_ name: String, by distance: CGFloat) throws {
        try settle(name) { shows(name) }
        guard let center = find(name)?.center else { return }
        app.window?.down(center, button: 0, clicks: 1, modifiers: 0)
        for part in 1 ... 4 { app.window?.move(CGPoint(x: center.x + distance * CGFloat(part) / 4, y: center.y), held: true) }
        app.window?.up(CGPoint(x: center.x + distance, y: center.y), button: 0, clicks: 1, modifiers: 0)
        draw()
    }

    func tap(_ message: Message) throws {
        var spot: CGPoint?
        try settle("message \(message.id.id)") {
            guard let history, let list = history.screen.scroller, let area = Self.find("history", app.window) else { return false }
            var y = history.top(list)
            for row in history.rows {
                let region = row.regions.first { if case let .play(item) = $0.action { item.message == message.id } else { false } }
                if let region { spot = CGPoint(x: area.center.x - area.element.frame.width / 2 + region.frame.midX, y: area.center.y - area.element.frame.height / 2 + y + region.frame.midY) }
                y += row.height.rounded(.up)
            }
            return spot != nil
        }
        if let spot { click(spot) }
    }

    func pick(_ item: String) throws {
        try settle(item) { Self.find(item, app.window) != nil }
        if let center = Self.find(item, app.window)?.center { click(center) }
    }

    func chat(_ title: String) throws {
        try settle(title) { Self.find(title, app.screens["chats"]) != nil }
        guard let area = Self.find("chats", app.window), let row = Self.find(title, app.screens["chats"]) else { return }
        click(CGPoint(x: area.center.x - area.element.frame.width / 2 + row.center.x, y: area.center.y - area.element.frame.height / 2 + row.center.y))
    }

    private func click(_ point: CGPoint, button: UInt32 = 0, clicks: Int = 1) {
        app.window?.down(point, button: button, clicks: clicks, modifiers: 0)
        app.window?.up(point, button: button, clicks: clicks, modifiers: 0)
        draw()
    }

    func open(_ id: String, _ title: String) throws {
        try tap(id)
        try settle(title) { self.title == title }
    }

    func back(_ title: String) throws { try open("page-close", title) }

    func sheet(_ id: String, _ title: String, close: String = "modal-close", _ body: () throws -> Void = {}) throws {
        try tap(id)
        try settle(title) { sheet == title }
        try body()
        try tap(close)
        try settle("page below \(title)") { sheet.isEmpty }
    }

    func written() throws -> [(name: String, data: Data)] {
        Logger.shared.sync()
        return try [root, clientTestLogs].flatMap { folder in
            try FileManager.default.subpathsOfDirectory(atPath: folder.path).map(folder.appendingPathComponent).filter { !$0.hasDirectoryPath }.compactMap { file in
                (try? Data(contentsOf: file)).map { (file.path, $0) }
            }
        }
    }

    func leave() throws {
        try tap("page-close")
        try settle("empty page") { page == nil }
    }

    func act(_ title: String) throws {
        try settle("button \(title)") { app.window?.value("page").fields?["action"]?.fields?["title"]?.asString == title }
        _ = app.window?.emitted?("pageAction", [])
    }

    func type(_ text: String) { app.window?.type(text) }

    func press(_ key: String) { app.window?.key(key, modifiers: 0) }
}

extension XCTestCase {
    func first<T>(_ signal: Signal<T, NoError>, _ line: UInt = #line, where matches: @escaping (T) -> Bool = { _ in true }) -> T? {
        let found = expectation(description: "value at line \(line)")
        var result: T?
        let watching = (signal |> deliverOnMainQueue).start(next: { value in
            guard result == nil, matches(value) else { return }
            result = value
            found.fulfill()
        })
        wait(for: [found], timeout: 20)
        watching.dispose()
        return result
    }
}
