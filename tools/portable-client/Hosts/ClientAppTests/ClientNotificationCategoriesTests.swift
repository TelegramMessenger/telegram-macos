@testable import ClientApp
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientNotificationCategoriesTests: XCTestCase {
    private typealias Exceptions = ClientNotificationExceptions
    private let names = ["privateChats", "groupChats", "channels", "stories"]
    private let mira = SamplePeers.id(2), tomas = SamplePeers.id(3), group = SamplePeers.id(7, Namespaces.Peer.CloudGroup)

    private func changed(_ actions: LoomActionRequest.Fields..., from settings: GlobalNotificationSettingsSet = .defaultSettings) -> GlobalNotificationSettingsSet {
        var settings = settings
        for action in actions { XCTAssertTrue(settings.apply(action), "\(action)") }
        return settings
    }

    private func settings(_ mute: PeerMuteState, sound: PeerMessageSound = .default) -> TelegramPeerNotificationSettings {
        TelegramPeerNotificationSettings(muteState: mute, messageSound: sound, displayPreviews: .default, storySettings: .default)
    }

    func testAMessageSwitchChangesOnlyItsOwnCategory() {
        for name in names.dropLast() {
            var expected = GlobalNotificationSettingsSet.defaultSettings
            expected[name].enabled = false
            XCTAssertEqual(changed(.toggleNotificationCategory(category: name)), expected, name)
            expected[name] = .defaultSettings
            expected[name].displayPreviews = false
            XCTAssertEqual(changed(.toggleCategoryPreviews(category: name)), expected, name)
            XCTAssertEqual(changed(.toggleNotificationCategory(category: name), .toggleCategoryPreviews(category: name), .toggleCategoryPreviews(category: name), .toggleNotificationCategory(category: name)), .defaultSettings, name)
        }
    }

    func testStoriesHaveNewImportantAndNone() {
        func mute(_ settings: GlobalNotificationSettingsSet) -> PeerStoryNotificationSettings.Mute { settings.privateChats.storySettings.mute }
        let all = changed(.toggleNotificationCategory(category: "stories")), none = changed(.toggleImportantStories(category: "stories"))
        XCTAssertEqual([mute(.defaultSettings), mute(all), mute(none)], [.default, .unmuted, .muted])
        XCTAssertEqual(changed(.toggleNotificationCategory(category: "stories"), from: all), .defaultSettings)
        XCTAssertEqual(changed(.toggleImportantStories(category: "stories"), from: none), .defaultSettings)
        XCTAssertEqual(mute(changed(.toggleNotificationCategory(category: "stories"), from: none)), .unmuted)
        XCTAssertTrue(all.privateChats.enabled && none.privateChats.enabled)
        let hidden = changed(.toggleCategoryPreviews(category: "stories"))
        XCTAssertEqual(hidden.privateChats.storySettings.hideSender, .hide)
        XCTAssertTrue(hidden.privateChats.displayPreviews)
        XCTAssertEqual(changed(.toggleCategoryPreviews(category: "stories"), from: hidden).privateChats.storySettings.hideSender, .show)
    }

    func testReactionsChooseWhoAndWhetherToNameThem() {
        for (name, source) in [("everyone", .everyone), ("contacts", .contacts), ("nobody", .nobody)] as [(String, PeerReactionNotificationSettings.Sources)] {
            XCTAssertEqual(changed(.setReactionNotifications(from: name)).reactionSettings.messages, source)
        }
        let hidden = changed(.toggleReactionSender)
        XCTAssertEqual([hidden.reactionSettings.hideSender, changed(.toggleReactionSender, from: hidden).reactionSettings.hideSender], [.hide, .show])
        var settings = GlobalNotificationSettingsSet.defaultSettings
        XCTAssertFalse(settings.apply(.setReactionNotifications(from: "somebody")))
        XCTAssertEqual(settings, .defaultSettings)
    }

    func testAToneBelongsToOneTarget() {
        func target(_ kind: String, _ category: String? = nil) -> LoomRecord { LoomRecord(["kind": .string(kind), "category": category.map { .string($0) } ?? .null]) }
        var expected = GlobalNotificationSettingsSet.defaultSettings
        expected.channels.sound = .bundledModern(id: 3)
        XCTAssertEqual(changed(.setNotificationTone(target: target("category", "channels"), id: "modern.3")), expected)
        expected = .defaultSettings
        expected.privateChats.storySettings.sound = .cloud(fileId: 77)
        XCTAssertEqual(changed(.setNotificationTone(target: target("category", "stories"), id: "cloud.77")), expected)
        expected = .defaultSettings
        expected.reactionSettings.sound = PeerMessageSound.none
        XCTAssertEqual(changed(.setNotificationTone(target: target("reactions"), id: "none")), expected)
        var settings = GlobalNotificationSettingsSet.defaultSettings
        XCTAssertFalse(settings.apply(.setNotificationTone(target: target("app"), id: "modern.3")))
        XCTAssertFalse(settings.apply(.setNotificationTone(target: target("category", "channels"), id: "modern.x")))
        XCTAssertEqual(settings, .defaultSettings)
    }

    func testToneNamesReadBackAndBrokenOnesDoNot() {
        for sound in [PeerMessageSound.none, .default, .bundledModern(id: 11), .bundledClassic(id: 0), .cloud(fileId: 5_078_299_559_046_677_209)] { XCTAssertEqual(ClientTone.sound(ClientTone.id(sound)), sound) }
        for name in ["", "none.1", "default.", "modern", "modern.x", "classic.99999999999", "cloud.", "cloud.1.2", "piano.1"] { XCTAssertNil(ClientTone.sound(name), name) }
    }

    func testStoredSettingsReadBackWithTheNameOfABundledTone() throws {
        let settings = changed(.setNotificationTone(target: LoomRecord(["kind": "category", "category": "groupChats"]), id: "modern.3"), .toggleNotificationCategory(category: "channels"), .toggleImportantStories(category: "stories"))
        let entry = try XCTUnwrap(PreferencesEntry(GlobalNotificationSettings(toBeSynchronized: settings, remote: .defaultSettings)))
        let read = try XCTUnwrap(entry.get(GlobalNotificationSettings.self)).effective
        XCTAssertEqual([read.channels.enabled, read.groupChats.enabled], [false, true])
        XCTAssertEqual(read.privateChats.storySettings.mute, .muted)
        XCTAssertEqual(ClientTone.legacy(read.groupChats.sound, []), ["index": 3, "category": "modern", "saved": false])
        XCTAssertEqual(ClientTone.legacy(.cloud(fileId: 77), []), .null)
    }

    func testEveryExceptionActionBecomesItsOwnRequests() {
        let id = String(tomas.toInt64())
        func check(_ action: LoomActionRequest.Fields, _ expected: [Exceptions.Change]?, line: UInt = #line) {
            let made = Exceptions.changes(action)
            XCTAssertEqual(made?.changes, expected, line: line)
            XCTAssertEqual(made?.peer, expected == nil ? nil : tomas, line: line)
        }
        check(.muteException(id: id, seconds: 3600), [.mute(3600)])
        check(.muteException(id: id, seconds: 2_147_483_647), [.mute(.max)])
        check(.muteException(id: id, seconds: 0), [.mute(0)])
        check(.setExceptionPreviews(id: id, show: false), [.previews(.hide)])
        check(.setExceptionStories(id: id, muted: true), [.stories(.muted)])
        check(.setExceptionSender(id: id, hide: false), [.sender(.show)])
        check(.keepException(id: id), [])
        check(.saveException(peer: id, category: "privateChats", mute: "off", previews: "on", sound: "none"), [.mute(.max), .previews(.show), .sound(PeerMessageSound.none)])
        check(.saveException(peer: id, category: "channels", mute: "on", previews: "", sound: ""), [.mute(0)])
        check(.saveException(peer: id, category: "stories", mute: "off", previews: "off", sound: "modern.1"), [.stories(.muted), .sender(.hide), .storySound(.bundledModern(id: 1))])
        check(.saveException(peer: id, category: "stories", mute: "", previews: "", sound: ""), [])
        check(.setNotificationTone(target: LoomRecord(["kind": "peer", "peer": .string(id), "category": "stories"]), id: "classic.2"), [.storySound(.bundledClassic(id: 2))])
        check(.setNotificationTone(target: LoomRecord(["kind": "peer", "peer": .string(id), "category": "groupChats"]), id: "classic.2"), [.sound(.bundledClassic(id: 2))])
        check(.setNotificationTone(target: LoomRecord(["kind": "category", "category": "groupChats"]), id: "classic.2"), nil)
        check(.muteException(id: "somebody", seconds: 1), nil)
    }

    func testTheListKeepsWhatWasAddedAndDropsWhatIsUnknown() {
        var list = Exceptions()
        list.add(mira)
        XCTAssertFalse(list.loaded)
        list.load(NotificationExceptionsList(peers: [group: EnginePeer(SamplePeers.user(7, "Stored"))], settings: [group: settings(.muted(until: .max)), tomas: settings(.unmuted), mira: settings(.muted(until: .max))]))
        list.add(mira)
        XCTAssertTrue(list.loaded)
        XCTAssertEqual(list.ids.count, 3)
        XCTAssertEqual(list.ids.first, mira)
        let local = [mira: settings(.unmuted, sound: .bundledModern(id: 1))]
        let shown = list.resolved(local, [mira: SamplePeers.user(2)], own: tomas)
        XCTAssertEqual(shown.map(\.peer.id), [mira, SamplePeers.id(7)])
        XCTAssertEqual(shown.map(\.settings), [settings(.unmuted, sound: .bundledModern(id: 1)), settings(.muted(until: .max))])
        XCTAssertTrue(list.resolved(local, [mira: SamplePeers.user(2, nil)], own: group).isEmpty)
        list.reset()
        XCTAssertTrue(list.ids.isEmpty && list.stored.isEmpty && list.loaded)
    }

    func testPagesReadBackEveryChangeFromTheDatabase() throws {
        let sample = try SampleApp(self), account = sample.account, labels = ClientLabels(sample.app.strings, events: sample.app.events, account: account.peerId)
        let categories = ClientNotificationCategories(account, engine: TelegramEngine(account: account), labels: labels, avatars: ClientAvatars(labels, pictures: ClientPictures(account)), manager: sample.app.session.manager, sample: true)
        func page(_ fields: LoomReadRequest.Fields, _ line: UInt = #line, where matches: @escaping ([String: Value]) -> Bool) throws -> [String: Value] {
            try XCTUnwrap(first(XCTUnwrap(categories.read(fields)), line, where: { $0.fields.map(matches) == true })?.fields)
        }
        func exception(_ record: [String: Value], _ id: PeerId) -> [String: Value]? { record["exceptions"]?.asList?.compactMap(\.fields).first { $0["id"]?.asString == String(id.toInt64()) } }

        categories.load()
        var private_ = try page(.notificationCategory(category: "privateChats")) { $0["loaded"] == true }
        XCTAssertEqual([private_["enabled"], private_["displayPreviews"], exception(private_, tomas)?["mute"], exception(private_, tomas)?["title"]], [true, true, "muted", "Tomas Berg"])
        XCTAssertEqual(exception(private_, group)?["kind"], "legacyGroup")

        XCTAssertTrue(categories.perform(.toggleNotificationCategory(category: "privateChats")))
        XCTAssertTrue(categories.perform(.toggleCategoryPreviews(category: "privateChats")))
        private_ = try page(.notificationCategory(category: "privateChats")) { $0["enabled"] == false && $0["displayPreviews"] == false }
        XCTAssertEqual(try page(.notificationCategory(category: "groupChats")) { _ in true }["enabled"], true)

        XCTAssertTrue(categories.perform(.saveException(peer: String(mira.toInt64()), category: "privateChats", mute: "on", previews: "off", sound: "modern.2")))
        private_ = try page(.notificationCategory(category: "privateChats")) { exception($0, self.mira)?["previews"] == "hide" && exception($0, self.mira)?["tone"] != "default" }
        XCTAssertEqual(exception(private_, mira)?["mute"], "unmuted")
        let sheet = try page(.notificationException(peer: String(mira.toInt64()), category: "privateChats")) { _ in true }
        XCTAssertEqual([sheet["mute"], sheet["displayPreviews"], sheet["enabled"], sheet["categoryDisplayPreviews"], sheet["tone"], sheet["categoryTone"]], ["unmuted", "hide", false, false, "modern.2", .string(ClientTone.id(defaultCloudPeerNotificationSound))])

        XCTAssertTrue(categories.perform(.removeExceptions(category: "privateChats", ids: [.string(String(tomas.toInt64())), .string(String(mira.toInt64()))])))
        private_ = try page(.notificationCategory(category: "privateChats")) { exception($0, self.tomas)?["mute"] == "default" && exception($0, self.mira)?["mute"] == "default" }
        XCTAssertEqual([exception(private_, mira)?["tone"], exception(private_, mira)?["previews"]], ["default", "default"])

        XCTAssertTrue(categories.perform(.setNotificationTone(target: LoomRecord(["kind": "reactions"]), id: "none")))
        XCTAssertEqual(try page(.reactionNotifications) { $0["sound"] == "none" }["messages"], "contacts")
        XCTAssertEqual(try page(.notificationSounds(target: LoomRecord(["kind": "reactions"]))) { _ in true }["tone"], "none")

        categories.reset()
        XCTAssertEqual(try page(.notificationCategory(category: "channels")) { _ in true }["exceptions"], [])
        XCTAssertFalse(categories.perform(.resetNotifications))
    }

    func testEveryPageOpensAndCloses() throws {
        let sample = try SampleApp(self), noor = SamplePeers.id(5), news = SamplePeers.id(8, Namespaces.Peer.CloudChannel)
        try sample.open("notifications", "Notifications")
        for (category, title, peer, name) in [("privateChats", "Private Chats", tomas, "Tomas Berg"), ("groupChats", "Group Chats", group, "Design Review"), ("channels", "Channels", news, "Layout News"), ("stories", "Stories", noor, "Noor Haddad")] {
            try sample.open(category, title)
            try sample.open("sound", "Notification Sound")
            try sample.back(title)
            try sample.sheet(String(peer.toInt64()), name)
            try sample.sheet("addException", "Add an Exception")
            try sample.back("Notifications")
        }
        try sample.open("reactions", "Reactions")
        try sample.open("sound", "Notification Sound")
        try sample.back("Reactions")
        try sample.back("Notifications")
        try sample.leave()
    }

    func testASwitchIsSavedAndShownInTheOverview() throws {
        let sample = try SampleApp(self)
        try sample.open("notifications", "Notifications")
        try sample.settle("overview") { sample.texts("groupChats") == ["Group Chats", "1 exception", "On"] }
        try sample.open("groupChats", "Group Chats")
        try sample.tap("enabled")
        try sample.back("Notifications")
        try sample.settle("saved switch") { sample.texts("groupChats") == ["Group Chats", "1 exception", "Off"] }
        XCTAssertEqual(sample.texts("privateChats").last, "On")
        try sample.open("reactions", "Reactions")
        try sample.tap("from")
        try sample.tap("Everyone")
        try sample.settle("sender") { sample.texts("from") == ["From", "Everyone"] }
        try sample.open("sound", "Notification Sound")
        try sample.tap("upload")
        try sample.settle("notice") { sample.dialog == "Unavailable" }
        try sample.tap("dialog-ok")
        try sample.tap("none")
        try sample.back("Reactions")
        try sample.settle("sound") { sample.texts("sound") == ["Sound", "None"] }
    }

    func testAnExceptionIsAddedChangedAndRemoved() throws {
        let sample = try SampleApp(self), oskar = "6"
        try sample.open("notifications", "Notifications")
        try sample.open("privateChats", "Private Chats")
        try sample.tap("addException")
        try sample.settle("picker") { sample.shows("Oskar Holm") }
        XCTAssertFalse(sample.shows("Design Review"))
        sample.type("osk")
        try sample.settle("search") { !sample.shows("Noor Haddad") }
        try sample.sheet("Oskar Holm", "Oskar Holm", close: "modal-primary")
        try sample.settle("new exception") { sample.texts(oskar) == ["Oskar Holm", "Always Off"] }
        try sample.sheet(oskar, "Oskar Holm", close: "modal-primary") {
            try sample.tap("alwaysOn")
            try sample.tap("previewOff")
        }
        try sample.settle("changed exception") { sample.texts(oskar) == ["Oskar Holm", "Always On, Hide Preview"] }
        try sample.tap(oskar, button: 1)
        try sample.tap("Remove from Exceptions")
        try sample.settle("removed exception") { !sample.shows(oskar) }
        XCTAssertTrue(sample.shows("Tomas Berg"))
        try sample.tap("deleteAll")
        try sample.tap("dialog-ok")
        try sample.settle("empty list") { !sample.shows("Tomas Berg") }
        try sample.back("Notifications")
        try sample.settle("other categories") { sample.texts("privateChats") == ["Private Chats", "On"] && sample.texts("channels") == ["Channels", "1 exception", "On"] }
    }
}
