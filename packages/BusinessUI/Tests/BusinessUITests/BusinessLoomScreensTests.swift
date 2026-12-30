import XCTest
import ChatModeTypes
import InputDataUI
import InputView
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import BusinessUI

final class BusinessLoomScreensTests: XCTestCase {
    func testBusinessLocationRequiresAnAccount() throws {
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("business.location"))
        XCTAssertTrue(entry.header.requiresAccount)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        XCTAssertNil(LoomScreens.controller("business.location", environment: environment, account: nil))
    }

    func testQuickReplyShortcutLimitCountsCharactersNotBytes() {
        XCTAssertTrue(BusinessCustomChats.acceptsQuickReplyShortcut(String(repeating: "\u{3042}", count: 40)))
        XCTAssertFalse(BusinessCustomChats.acceptsQuickReplyShortcut(String(repeating: "a", count: 41)))
        XCTAssertFalse(BusinessCustomChats.acceptsQuickReplyShortcut(""))
    }

    func testSelectedMessagesExpandEachAlbumOnlyOnce() {
        struct Item { let id: Int; let group: Int? }
        let items = [Item(id: 1, group: 10), Item(id: 2, group: 10), Item(id: 3, group: 10), Item(id: 4, group: 20), Item(id: 5, group: 20), Item(id: 6, group: nil)]
        func select(_ ids: [Int], album: Bool = true) -> [Int] {
            customChatMessages(items, ids: ids, album: album, id: \.id, grouping: \.group).map(\.id)
        }
        XCTAssertEqual(select([2, 1, 4]), [1, 2, 4, 3, 5])
        XCTAssertEqual(select([2, 1, 4], album: false), [1, 2, 4])
        XCTAssertEqual(select([6, 99]), [6])
        XCTAssertEqual(select([]), [])
    }

    func testSendIntoAnExistingShortcutCompletes() {
        let id = EngineMessage.Id(peerId: EnginePeer.Id(1), namespace: 0, id: 7)
        for starts in [false, true] {
            var results: [[EngineMessage.Id?]] = [], tracked: [EngineMessage.Id] = [], completed = false
            _ = AutomaticBusinessMessageEditor.followed(.single([nil, id]), startsShortcut: { starts }, track: { tracked.append($0) }).start(next: { results.append($0) }, completed: { completed = true })
            XCTAssertEqual(results, [[nil, id]])
            XCTAssertEqual(tracked, starts ? [id] : [])
            XCTAssertTrue(completed)
        }
    }

    private final class LinkServer {
        var asked: [(text: String?, name: String?)] = [], answers: [Subscriber<TelegramBusinessChatLinks.Link, AddBusinessChatLinkError>] = []
        var nameResult = Value.null, saved = 0, refused = 0, closed = 0, cancelled = 0
        let link = TelegramBusinessChatLinks.Link(url: "https://t.me/m/a", message: "Hello", entities: [], title: "Shop", viewCount: 0)

        func open() -> ChatCustomLinkContent {
            BusinessLinkChats.contents(link, edit: { text, name in
                Signal { subscriber in
                    self.asked.append((text?.inputText, name))
                    self.answers.append(subscriber)
                    return ActionDisposable { self.cancelled += 1 }
                }
            }, askName: { _, answer in answer(self.nameResult) }, saved: { self.saved += 1 }, refused: { self.refused += 1 })
        }

        func save(_ text: String, _ attributes: [ChatTextInputAttribute] = [], in contents: ChatCustomLinkContent) {
            contents.saveText?(ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: attributes)) { self.closed += 1 }
        }
    }

    func testAChatLinkClosesOnlyWhenItsTextIsSaved() {
        let server = LinkServer(), contents = server.open()
        server.save("Prices", in: contents)
        server.save("Prices", in: contents)
        XCTAssertEqual(server.asked.map(\.text), ["Prices"])
        XCTAssertEqual([server.saved, server.closed], [0, 0])
        XCTAssertEqual(contents.text.inputText, "Hello")
        server.answers[0].putError(.generic)
        XCTAssertEqual([server.refused, server.saved, server.closed], [1, 0, 0])
        XCTAssertEqual(contents.text.inputText, "Hello")
        server.save("Prices", in: contents)
        server.answers[1].putNext(server.link)
        server.answers[1].putCompletion()
        XCTAssertEqual([server.refused, server.saved, server.closed], [1, 1, 1])
        XCTAssertEqual(contents.text.inputText, "Prices")
    }

    func testMovingOnlyTheCursorInAChatLinkSendsNothing() {
        let server = LinkServer(), contents = server.open()
        XCTAssertEqual(contents.text.selectionRange, 5 ..< 5)
        server.save("Hello", in: contents)
        XCTAssertEqual([server.asked.count, server.saved, server.closed], [0, 0, 1])
        server.save("Hello", [.bold(0 ..< 5)], in: contents)
        XCTAssertEqual([server.asked.count, server.saved, server.closed], [1, 0, 1])
    }

    func testAChatLinkKeepsTheHalfThatAnotherDeviceChanged() {
        let old = LinkServer().link
        var kept = [old]
        func change(_ url: String, text: String? = nil, name: String? = nil) {
            _ = BusinessLinkChats.change(url, text: text.map { .init(inputText: $0, selectionRange: 0 ..< 0, attributes: []) }, name: name, in: .single(kept)) {
                kept = [$0]
                return .single($0)
            }.start(error: { _ in kept = [] })
        }
        func phone(_ text: String, _ name: String?) { kept = [.init(url: old.url, message: text, entities: [.init(range: 0 ..< 2, type: .Bold)], title: name, viewCount: 3)] }
        phone("Hello", "Orders")
        change(old.url, text: "Prices")
        XCTAssertEqual(kept, [.init(url: old.url, message: "Prices", entities: [], title: "Orders", viewCount: 3)])
        phone("Prices", nil)
        change(old.url, name: "Orders")
        XCTAssertEqual(kept, [.init(url: old.url, message: "Prices", entities: [.init(range: 0 ..< 2, type: .Bold)], title: "Orders", viewCount: 3)])
        change(old.url, name: "")
        XCTAssertEqual(kept.map(\.title), [nil])
        change("https://t.me/m/b", text: "Prices")
        XCTAssertEqual(kept, [])
    }

    func testEditsOfOneChatLinkTakeTurns() {
        let old = LinkServer().link, prices = ChatTextInputState(inputText: "Prices", selectionRange: 0 ..< 0, attributes: [])
        for namesFirst in [false, true] {
            var kept = old, sent: [BusinessLinkChats.Link] = [], answers: [Subscriber<BusinessLinkChats.Link, AddBusinessChatLinkError>] = []
            func edit(_ url: String, named: Bool) -> Disposable {
                BusinessLinkChats.change(url, text: named ? nil : prices, name: named ? "Orders" : nil, in: deferred { .single([kept, .init(url: "b", message: "", entities: [], title: nil, viewCount: 0)]) }) { link in
                    Signal { subscriber in
                        sent.append(link)
                        answers.append(subscriber)
                        return EmptyDisposable
                    }
                }.start()
            }
            _ = edit(old.url, named: namesFirst)
            let left = edit(old.url, named: true)
            for named in [!namesFirst, true] { _ = edit(old.url, named: named) }
            _ = edit("b", named: true)
            left.dispose()
            XCTAssertEqual(sent.map(\.url), [old.url, "b"])
            XCTAssertEqual(BusinessLinkChats.turns.count, 2)
            kept = sent[0]
            answers[0].putCompletion()
            XCTAssertEqual(sent.last, .init(url: old.url, message: "Prices", entities: [], title: "Orders", viewCount: 0))
            answers[2].putError(.generic)
            XCTAssertEqual(sent.count, 4)
            answers.forEach { $0.putCompletion() }
            XCTAssertTrue(BusinessLinkChats.turns.isEmpty)
        }
    }

    func testLeavingAChatLinkDropsItsRequest() {
        let server = LinkServer()
        var contents: ChatCustomLinkContent? = server.open()
        server.save("Prices", in: contents!)
        contents = nil
        XCTAssertEqual(server.cancelled, 1)
        XCTAssertEqual([server.saved, server.refused, server.closed], [0, 0, 0])
    }

    func testAChatLinkChangesNameOnlyForSubmittedTextAndRollsBackOnRefusal() {
        for (value, names) in [(Value.null, []), (.string(""), [""]), (.string("Orders"), ["Orders"])] {
            let server = LinkServer(), contents = server.open()
            server.nameResult = value
            contents.editName?()
            XCTAssertEqual(contents.name, names.first ?? "Shop", "\(value)")
            XCTAssertEqual(server.asked.map(\.name), names, "\(value)")
            server.answers.first?.putError(.generic)
            XCTAssertEqual(contents.name, "Shop")
            XCTAssertEqual(server.refused, names.count)
        }
    }

    func testARefusedNameReturnsToTheLastOneTheServerKept() {
        for (firstIsKept, name) in [(false, "Shop"), (true, "Orders")] {
            let server = LinkServer(), contents = server.open()
            for name in ["Orders", "Prices"] {
                server.nameResult = .string(name)
                contents.editName?()
            }
            if firstIsKept {
                server.answers[0].putNext(.init(url: contents.link, message: "Hello", entities: [], title: "Orders", viewCount: 0))
            } else {
                server.answers[0].putError(.generic)
            }
            XCTAssertEqual(contents.name, "Prices")
            server.answers[1].putError(.generic)
            XCTAssertEqual(contents.name, name)
        }
    }
}
