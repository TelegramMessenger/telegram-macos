import XCTest
import Postbox
import TelegramCore
import WidgetSandbox
@testable import HTMLBubbles

final class BotProfileWidgetTests: XCTestCase {
    private let bot = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(777))

    private func context(basePath: String, canQuery: Bool, backgroundQuery: Bool = false) -> HTMLWidgetContext {
        return HTMLWidgetContext(botProfilePeerId: bot, accountPeerId: PeerId(100), basePath: basePath, locale: "en", canQuery: canQuery, backgroundQuery: backgroundQuery, viewer: nil, isPremium: false)
    }

    func testProfileContextIsAPageWithoutAChat() {
        let context = context(basePath: "/tmp/x", canQuery: true, backgroundQuery: true)
        XCTAssertEqual(context.runtime.surface, .profile)
        XCTAssertNil(context.runtime.chatType)
        XCTAssertTrue(context.runtime.canQuery)
        XCTAssertTrue(context.runtime.backgroundQuery)
        XCTAssertFalse(context.runtime.isCopy)
        XCTAssertEqual(context.botProfilePeerId, bot)
        XCTAssertEqual(context.messageId.namespace, HTMLWidgetContext.profileNamespace)
    }

    func testProfileBeforeStartHasNoViewerAndNoQueries() {
        let context = context(basePath: "/tmp/x", canQuery: false)
        XCTAssertFalse(context.runtime.canQuery)
        XCTAssertFalse(context.runtime.backgroundQuery)
        XCTAssertNil(context.runtime.viewer)
    }

    func testMessageContextsAreUnchanged() {
        let message = HTMLWidgetContext(accountPeerId: PeerId(100), basePath: "/tmp/x", messageId: MessageId(peerId: bot, namespace: 0, id: 5), locale: "en")
        XCTAssertNil(message.botProfilePeerId)
        XCTAssertEqual(message.runtime.surface, .message)
        XCTAssertNotEqual(message, context(basePath: "/tmp/x", canQuery: false))
    }

    func testProfileStorageIsKeyedByBotAndSurvivesARestart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let context = context(basePath: directory.path, canQuery: true)
        let queue = DispatchQueue(label: "BotProfileWidgetTests.storage")
        let storage = HTMLWidgetStorage(queue: queue)
        storage.commit(.local, values: ["theme": "dark"], context: context)
        storage.flush(context)
        queue.sync {}
        let file = directory.appendingPathComponent("widget-storage/\(bot.toInt64())_profile.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        let reopened = HTMLWidgetStorage(queue: DispatchQueue(label: "BotProfileWidgetTests.reopened"))
        XCTAssertEqual(reopened.storage(for: context).local, ["theme": "dark"])

        let sameBotAfterStart = HTMLWidgetContext(botProfilePeerId: bot, accountPeerId: PeerId(100), basePath: directory.path, locale: "ru", canQuery: true, backgroundQuery: true, viewer: nil, isPremium: true)
        XCTAssertEqual(reopened.storage(for: sameBotAfterStart).local, ["theme": "dark"])
    }

    func testProfileStorageDoesNotCollideWithAMessageOfTheBot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let queue = DispatchQueue(label: "BotProfileWidgetTests.collision")
        let storage = HTMLWidgetStorage(queue: queue)
        let profile = context(basePath: directory.path, canQuery: true)
        let message = HTMLWidgetContext(accountPeerId: PeerId(100), basePath: directory.path, messageId: MessageId(peerId: bot, namespace: 0, id: 0), locale: "en")
        storage.commit(.local, values: ["a": "profile"], context: profile)
        storage.commit(.local, values: ["a": "message"], context: message)
        XCTAssertEqual(storage.storage(for: profile).local, ["a": "profile"])
        XCTAssertEqual(storage.storage(for: message).local, ["a": "message"])
    }

    func testRemovingABotsStorageRemovesItsProfileFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let queue = DispatchQueue(label: "BotProfileWidgetTests.remove")
        let storage = HTMLWidgetStorage(queue: queue)
        let context = context(basePath: directory.path, canQuery: true)
        storage.commit(.local, values: ["a": "b"], context: context)
        storage.flush(context)
        queue.sync {}
        storage.removeAll(basePath: directory.path, peerId: bot)
        queue.sync {}
        let file = directory.appendingPathComponent("widget-storage/\(bot.toInt64())_profile.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testProfileStateIsAPageThatKeepsTheDeviceAndChromeLayers() {
        let widget = BotProfileWidget(canQuery: false, backgroundQuery: false, payload: TelegramMediaWidget(html: "<p>hi</p>", width: 0, height: 0)?.payload ?? Data(), publicData: nil, publicDataHash: nil, chatData: nil)
        let context = context(basePath: "/tmp/x", canQuery: false)
        let state = HTMLWidgetStore.makeProfileState(widget: widget, context: context, viewportHeight: 700, safeArea: WidgetSafeArea(top: 1, right: 2, bottom: 3, left: 4), contentSafeArea: WidgetContentSafeArea(top: 60, bottom: 72))
        XCTAssertTrue(state.isProfilePage)
        XCTAssertTrue(state.isWidgetMessage)
        XCTAssertEqual(state.widgetViewportHeight, 700)
        XCTAssertEqual(state.widgetSafeArea, WidgetSafeArea(top: 1, right: 2, bottom: 3, left: 4))
        XCTAssertEqual(state.widgetContentSafeArea, WidgetContentSafeArea(top: 60, bottom: 72))
        state.configureProfilePage(viewportHeight: 500, safeArea: WidgetSafeArea(), contentSafeArea: WidgetContentSafeArea(top: 60))
        XCTAssertEqual(state.widgetViewportHeight, 500)
        XCTAssertEqual(state.widgetSafeArea, WidgetSafeArea())
        XCTAssertEqual(state.widgetContentSafeArea.bottom, 0)
    }

    func testConfiguringAMessageStateAsAProfileDoesNothing() {
        let media = TelegramMediaWidget(html: "<p>hi</p>", width: 0, height: 0)!
        let state = HTMLWidgetStore.preview(widget: media)
        state.configureProfilePage(viewportHeight: 700, safeArea: WidgetSafeArea(top: 5), contentSafeArea: WidgetContentSafeArea(top: 60))
        XCTAssertFalse(state.isProfilePage)
        XCTAssertEqual(state.widgetViewportHeight, 0)
        XCTAssertEqual(state.widgetSafeArea, WidgetSafeArea())
    }

    func testWidgetDataCarriesBothStatesOfTheProfileWidget() {
        let widget = BotProfileWidget(canQuery: true, backgroundQuery: false, payload: Data([1]), publicData: Data("p".utf8), publicDataHash: 9, chatData: Data("c".utf8))
        let data = HTMLWidgetStore.data(widget)
        XCTAssertEqual(data.chatData, "c")
        XCTAssertEqual(data.publicData, "p")
    }

    private func profileWidget(payload: Data = TelegramMediaWidget(html: "<p>hi</p>", width: 0, height: 0)?.payload ?? Data(), canQuery: Bool = false, chatData: Data? = nil) -> BotProfileWidget {
        return BotProfileWidget(canQuery: canQuery, backgroundQuery: false, payload: payload, publicData: nil, publicDataHash: nil, chatData: chatData)
    }

    func testProfileDataUpdatePreservesTheLaidOutViewport() {
        let store = HTMLWidgetStore()
        let context = context(basePath: "/tmp/x", canQuery: false)
        let safeArea = WidgetSafeArea()
        let contentSafeArea = WidgetContentSafeArea(top: 64)
        let first = store.profileState(widget: profileWidget(), context: context, viewportHeight: 700, safeArea: safeArea, contentSafeArea: contentSafeArea)
        first.configureProfilePage(viewportHeight: 648, safeArea: safeArea, contentSafeArea: contentSafeArea)
        let second = store.profileState(widget: profileWidget(chatData: Data("c".utf8)), context: context, viewportHeight: 700, safeArea: safeArea, contentSafeArea: contentSafeArea)
        XCTAssertTrue(first === second)
        XCTAssertEqual(second.widgetViewportHeight, 648)
        XCTAssertEqual(second.widgetData.chatData, "c")

        second.configureProfilePage(viewportHeight: 580, safeArea: safeArea, contentSafeArea: contentSafeArea)
        XCTAssertEqual(first.widgetViewportHeight, 580)
    }

    func testProfileStateIsRebuiltWhenThePayloadOrTheFlagsChange() {
        let store = HTMLWidgetStore()
        let before = context(basePath: "/tmp/x", canQuery: false)
        let first = store.profileState(widget: profileWidget(), context: before, viewportHeight: 700, safeArea: WidgetSafeArea(), contentSafeArea: WidgetContentSafeArea())
        let started = context(basePath: "/tmp/x", canQuery: true, backgroundQuery: true)
        let afterStart = store.profileState(widget: profileWidget(canQuery: true), context: started, viewportHeight: 700, safeArea: WidgetSafeArea(), contentSafeArea: WidgetContentSafeArea())
        XCTAssertFalse(first === afterStart)
        let changedPayload = store.profileState(widget: profileWidget(payload: TelegramMediaWidget(html: "<p>new</p>", width: 0, height: 0)?.payload ?? Data(), canQuery: true), context: started, viewportHeight: 700, safeArea: WidgetSafeArea(), contentSafeArea: WidgetContentSafeArea())
        XCTAssertFalse(afterStart === changedPayload)
    }

    func testProfileStatesAreKeptPerBotAndCanBeRemoved() {
        let store = HTMLWidgetStore()
        let other = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(888))
        let a = store.profileState(widget: profileWidget(), context: context(basePath: "/tmp/x", canQuery: false), viewportHeight: 700, safeArea: WidgetSafeArea(), contentSafeArea: WidgetContentSafeArea())
        let b = store.profileState(widget: profileWidget(), context: HTMLWidgetContext(botProfilePeerId: other, accountPeerId: PeerId(100), basePath: "/tmp/x", locale: "en", canQuery: false, backgroundQuery: false, viewer: nil, isPremium: false), viewportHeight: 700, safeArea: WidgetSafeArea(), contentSafeArea: WidgetContentSafeArea())
        XCTAssertFalse(a === b)
        store.removeProfileStates(basePath: "/tmp/x")
        let again = store.profileState(widget: profileWidget(), context: context(basePath: "/tmp/x", canQuery: false), viewportHeight: 700, safeArea: WidgetSafeArea(), contentSafeArea: WidgetContentSafeArea())
        XCTAssertFalse(a === again)
    }
}
