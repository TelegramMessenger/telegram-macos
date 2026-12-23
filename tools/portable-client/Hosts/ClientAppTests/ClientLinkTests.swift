@testable import ClientApp
import Foundation
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientLinkTests: XCTestCase {
    private func title(_ run: SampleApp) -> String? { run.app.window?.value("chat").fields?["title"]?.asString }

    private func shows(_ run: SampleApp, notice key: String) throws {
        let text = run.app.strings.localized(key)
        try run.settle(key) { run.dialog == text }
        try run.tap("dialog-ok")
    }

    func testALinkOfTheCommandLineOpensItsChat() throws {
        let run = try SampleApp(self, ["tg://resolve?domain=mira"], opensSettings: false)
        try run.settle("chat") { title(run) == "Mira Lindqvist" }
    }

    func testLinksOpenInTheRunningClient() throws {
        let run = try SampleApp(self), app = run.app
        app.visit("https://t.me/cloud_diary_sample")
        try run.settle("channel") { title(run) == "Cloud Diary" }
        app.screens["history"]?.opened?(ClientLink.masked + "tg://resolve?domain=mira")
        try run.settle("chat") { title(run) == "Mira Lindqvist" }
        app.visit("tg://join?invite=sample-kite-club")
        try run.settle("group") { title(run) == "Kite Club" }
        app.visit("https://t.me/+expired")
        try shows(run, notice: "Link.Expired")
        app.visit("tg://privatepost?channel=99&post=1")
        try shows(run, notice: "Alert.PrivateChannel.AccessError")
        app.screens["history"]?.opened?(ClientLink.masked + "file:///etc/passwd")
        try shows(run, notice: "InAppLinks.InvalidWalletLink")
        app.visit("tg://settings")
        try shows(run, notice: "MediaCell.Unsupported")
        XCTAssertEqual(title(run), "Kite Club")
    }

    func testAProxyLinkAsksBeforeItConnects() throws {
        let run = try SampleApp(self), manager = run.app.session.manager
        func server() -> ProxyServerSettings? {
            first(manager.sharedData(keys: [SharedDataKeys.proxySettings]))?.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self)?.effectiveActiveServer
        }
        let old = server()
        run.app.visit("tg://socks?server=other.example.net&port=1080&user=guest&pass=hidden-word")
        try run.settle("proxy") { run.dialog.contains("other.example.net") }
        XCTAssertTrue(run.dialog.contains("1080") && run.dialog.contains("guest"), run.dialog)
        XCTAssertFalse(run.dialog.contains("hidden-word"))
        XCTAssertEqual(server(), old)
        try run.tap("dialog-ok")
        let wanted = ProxyServerSettings(host: "other.example.net", port: 1080, connection: .socks5(username: "guest", password: "hidden-word"))
        try run.settle("connection") { server() == wanted }
    }

    func testAnInviteTellsWhatItOpens() throws {
        let strings = try SampleApp(self).app.strings
        let group = ClientInvite(title: "Kite Club", about: "Open field on Saturdays", members: 6, isChannel: false, needsApproval: true).dialog(strings)
        XCTAssertEqual([group.title, group.ok], ["Kite Club", "Request to Join"])
        XCTAssertEqual(group.text, "6 members\n\nOpen field on Saturdays\n\n" + strings.localized("RequestJoin.Desc.Group"))
        let channel = ClientInvite(title: "Cloud Diary", about: "", members: 0, isChannel: true, needsApproval: false).dialog(strings)
        XCTAssertEqual([channel.title, channel.text, channel.ok], ["Cloud Diary", "", "Join"])
    }

    #if os(Linux) || os(Windows)
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("client-" + String(UUID().uuidString.prefix(8)))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testASecondStartHandsItsLinksOver() throws {
        let folder = try folder()
        var received: [[String]] = []
        ClientInstance.received = { received.append($0) }
        defer { ClientInstance.received = { _ in } }
        let links = ["tg://resolve?domain=mira", "https://t.me/durov"]
        XCTAssertFalse(ClientInstance.hand(links, in: folder.path))
        XCTAssertTrue(ClientInstance.hand(links, in: folder.path))
        XCTAssertTrue(ClientInstance.hand([], in: folder.path))
        let end = Date().addingTimeInterval(10)
        while received.count < 2, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(received, [links, []])
        ClientInstance.release()
        XCTAssertFalse(ClientInstance.hand([], in: folder.path))
        XCTAssertTrue(ClientInstance.hand([], in: folder.path))
    }
    #endif

    #if os(Linux)
    func testOnlyTheUserReachesTheSocket() throws {
        let folder = try folder(), own = folder.appendingPathComponent("instance"), files = FileManager.default
        try files.createDirectory(at: own, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        XCTAssertFalse(ClientInstance.hand([], in: folder.path))
        let modes = try ["", "/socket", "/lock"].map { try files.attributesOfItem(atPath: own.path + $0)[.posixPermissions] as? Int }
        XCTAssertEqual(modes, [0o700, 0o600, 0o600])
    }

    func testALinkToAnotherFolderIsNotUsed() throws {
        let folder = try folder(), other = try self.folder(), files = FileManager.default
        try files.createSymbolicLink(at: folder.appendingPathComponent("instance"), withDestinationURL: other)
        XCTAssertFalse(ClientInstance.hand([], in: folder.path))
        XCTAssertEqual(try files.contentsOfDirectory(atPath: other.path), [])
    }
    #endif
}
