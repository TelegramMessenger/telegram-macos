@testable import ClientApp
import ClientTestSupport
import ClientSession
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class SampleApp {
    private static let parts = [("dialog", "dialog-page"), ("call", "call"), ("callbar", "callbar"), ("reactions", "reactions"), ("sheet", "sheet-page"), ("modal", "modal-page"), ("page", "page"), ("settings", "settings"), ("contacts", "contacts"), ("folders", "folders"), ("search", "found"), ("suggestions", "suggestions"), ("chats", "chats"), ("seek", "seek"), ("selection", "selection"), ("history", "history"), ("topics", "topics")]

    let app: ClientApp
    let account: Account
    private let root: URL
    var size = CGSize(width: 1100, height: 1600)
    private var time = 0.0

    init(_ test: XCTestCase, _ options: [String] = [], opensSettings: Bool = true, presence: ClientPresence = ClientPresence(isUsed: true)) throws {
        _ = clientTestLogs
        root = FileManager.default.temporaryDirectory.appendingPathComponent("client-tests-" + UUID().uuidString)
        let documents = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/fixtures").standardized
        app = try ClientApp(ClientOptions(["--root", root.path, "--documents", documents.path, "--sample"] + options), presence: presence)
        app.start()
        guard case let .ready(account)? = test.first(app.session.state.get(), where: { if case .ready = $0 { true } else { false } }) else { throw Failure("no sample account") }
        self.account = account
        guard opensSettings else { return }
        try tap("settings-open")
        try settle("settings") { shows("privacy") }
    }

    deinit {
        if Screen.colors?.path.hasPrefix(root.path) == true { Screen.colors = nil }
        try? FileManager.default.removeItem(at: root)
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

    func topic(_ id: Int64) -> MessageHistoryThreadData? {
        awaited(account.postbox.transaction { $0.getMessageHistoryThreadInfo(peerId: ClientSample.forum.id, threadId: id)?.data.get(MessageHistoryThreadData.self) }) ?? nil
    }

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
            if element.style.id == name { ids = element } else if element.kind == .text ? element.style.text == name : element.style.image == name { shown = shown ?? element }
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
            guard let area = Self.find(place, app.window), let found = Self.find(name, app.screens[part]) else { continue }
            return (found.element, CGPoint(x: area.center.x - area.element.frame.width / 2 + found.center.x, y: area.center.y - area.element.frame.height / 2 + found.center.y))
        }
        return Self.find(name, app.window)
    }

    func shows(_ name: String) -> Bool { find(name) != nil }

    func element(_ name: String) -> Element? { find(name)?.element }

    func area(_ name: String) -> CGRect? {
        find(name).map { CGRect(x: $0.center.x - $0.element.frame.width / 2, y: $0.center.y - $0.element.frame.height / 2, width: $0.element.frame.width, height: $0.element.frame.height) }
    }

    func draw(_ frames: Int) { (0 ..< frames).forEach { _ in draw() } }

    func texts(_ name: String) -> [String] {
        var texts: [String] = []
        find(name)?.element.forEachDescendant { if $0.kind == .text, !$0.style.text.isEmpty { texts.append($0.style.text) } }
        return texts
    }

    func texts() -> [String] { ([app.window] + Array(app.screens.values)).flatMap { $0.map(texts) ?? [] } }

    func texts(in screen: Screen) -> [String] {
        var texts: [String] = []
        screen.root.forEachDescendant { texts.append($0.style.text) }
        return texts
    }

    func images(in screen: Screen) -> [String] {
        var images: [String] = []
        screen.root.forEachDescendant { if !$0.style.image.isEmpty { images.append($0.style.image) } }
        return images
    }

    func tap(_ name: String, button: UInt32 = 0) throws {
        try settle(name) { shows(name) }
        if let center = find(name)?.center { press(center, button) }
    }

    func scroll(_ name: String, by distance: Double) throws {
        let center = try XCTUnwrap(find(name)?.center)
        app.window?.scroll(center, dx: 0, dy: distance, precise: true)
        draw()
    }

    func pick(_ item: String) throws {
        try settle(item) { Self.find(item, app.window) != nil }
        if let center = Self.find(item, app.window)?.center { press(center) }
    }

    func chat(_ title: String) throws {
        try settle(title) { Self.find(title, app.screens["chats"]) != nil }
        guard let area = Self.find("chats", app.window), let row = Self.find(title, app.screens["chats"]) else { return }
        press(CGPoint(x: area.center.x - area.element.frame.width / 2 + row.center.x, y: area.center.y - area.element.frame.height / 2 + row.center.y))
    }

    func corner(_ name: String) throws {
        try settle(name) { shows(name) }
        if let (element, center) = find(name) { press(CGPoint(x: center.x - element.frame.width / 2 + 4, y: center.y - element.frame.height / 2 + 4)) }
    }

    private func press(_ point: CGPoint, _ button: UInt32 = 0) {
        app.window?.down(point, button: button, clicks: 1, modifiers: 0)
        app.window?.up(point, button: button, clicks: 1, modifiers: 0)
        draw()
    }

    func open(_ id: String, _ title: String) throws {
        try tap(id)
        try settle(title) { self.title == title }
    }

    func back(_ title: String) throws { try open("page-close", title) }

    func sheet(_ id: String, _ title: String, close: String = "modal.left", _ body: () throws -> Void = {}) throws {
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

class SampleAppTests: XCTestCase {
    private static var opened: SampleApp?

    override class func tearDown() { opened = nil }

    func sample() throws -> SampleApp {
        if Self.opened == nil { Self.opened = try SampleApp(self) }
        return try XCTUnwrap(Self.opened)
    }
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
