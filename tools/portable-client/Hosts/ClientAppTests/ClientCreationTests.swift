@testable import ClientApp
import ClientUploads
import Foundation
import ImageDecodeIsolated
import InAppSettings
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientCreationTests: XCTestCase {
    private final class SlowGroups: ClientGroups {
        private(set) var asked: [(title: String, people: [PeerId], timer: Int32)] = []
        private(set) var photos: [PeerId] = []
        private(set) var running = 0
        private var answers: [Subscriber<CreateGroupResult?, CreateGroupError>] = []

        func create(_ title: String, _ people: [PeerId], timer: Int32) -> Signal<CreateGroupResult?, CreateGroupError> {
            Signal { subscriber in
                self.asked.append((title, people, timer))
                self.answers.append(subscriber)
                self.running += 1
                return ActionDisposable { self.running -= 1 }
            }
        }

        func setPhoto(_ photo: Attachment, of group: PeerId) -> Signal<Never, UploadPeerPhotoError> {
            photos.append(group)
            return .fail(.generic)
        }

        func refuse(_ error: CreateGroupError) { answers.removeLast().putError(error) }

        func make(_ id: PeerId, without people: [Peer] = []) {
            let refused = people.map { TelegramForbiddenInvitePeer(peer: EnginePeer($0), canInviteWithPremium: false, premiumRequiredToContact: false) }
            answers.removeLast().putNext(CreateGroupResult(peerId: id, result: TelegramInvitePeersResult(forbiddenPeers: refused)))
        }
    }

    private final class Panels: PlatformFilePanels, PlatformPanel {
        var answer = PlatformPanelResult<[URL]>.cancelled
        private(set) var asked = 0

        func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
            asked += 1
            completion(answer)
            return self
        }

        func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel { self }
        func cancel() {}
    }

    private let mira = SamplePeers.id(2), tomas = SamplePeers.id(3), ada = SamplePeers.id(4), oskar = SamplePeers.id(6), design = SamplePeers.id(7, Namespaces.Peer.CloudGroup)

    private func row(_ id: PeerId) -> String { String(id.toInt64()) }

    private func chat(_ sample: SampleApp) -> String { sample.app.window?.value("chat").fields?["title"]?.asString ?? "" }

    private func members(_ sample: SampleApp) -> [PeerId] { ClientCreation.people(sample.page?.value("peerIds").asList ?? []) }

    private func menu(_ sample: SampleApp) -> [String] { sample.app.window?.value("menu").asList?.compactMap { $0.fields?["title"]?.asString } ?? [] }

    private func peer(_ sample: SampleApp, _ id: PeerId) throws -> Peer { try XCTUnwrap(first(sample.account.postbox.transaction { $0.getPeer(id) }) ?? nil) }

    private func openMenu(_ sample: SampleApp, _ id: PeerId) throws {
        sample.app.main?.open(id)
        try sample.settle("chat") { sample.history?.place.peerId == id && sample.shows("cluster|menu") }
        try sample.tap("cluster|menu")
        try sample.settle("menu") { !menu(sample).isEmpty }
    }

    private func direct(_ sample: SampleApp, _ id: PeerId) throws {
        try openMenu(sample, id)
        try sample.pick("Create Group")
        try sample.settle("page") { sample.title == "New Group" && sample.shows(row(id)) }
    }

    private func choosing(_ sample: SampleApp) throws {
        try sample.tap("compose")
        try sample.pick("New Group")
        try sample.settle("people") { sample.title.hasPrefix("Select Users") && Self.shows(sample, "Ada Park") }
    }

    private static func shows(_ sample: SampleApp, _ person: String) -> Bool { sample.page?.value("list").fields?["items"]?.asList?.contains { $0.fields?["title"]?.asString == person } == true }

    private func toggle(_ sample: SampleApp, _ id: PeerId) { _ = sample.page?.send("open", [.string(row(id))]) }

    private func slow(_ sample: SampleApp) -> SlowGroups {
        let groups = SlowGroups()
        sample.app.main?.pages.account.groups = groups
        return groups
    }

    private func create(_ sample: SampleApp, _ groups: SlowGroups) throws {
        let before = groups.asked.count
        try sample.act("Create")
        try sample.settle("request") { groups.asked.count > before }
    }

    private func setLimit(_ sample: SampleApp, _ limit: Int32) throws {
        var limits = LimitsConfiguration.defaultValue
        limits.maxGroupMemberCount = limit
        let entry = PreferencesEntry(limits)
        let _ = sample.account.postbox.transaction { $0.setPreferencesEntry(key: PreferencesKeys.limitsConfiguration, value: entry) }.start()
        try sample.settle("limit") { sample.app.main?.pages.account.creation.limit == Int(limit) }
    }

    func testTheMenuOffersAGroupOnlyWithPeople() throws {
        let sample = try SampleApp(self, opensSettings: false), service = SamplePeers.user(777_000, "Telegram")
        let _ = sample.account.postbox.transaction { $0.updatePeersInternal([service]) { $1 } }.start()
        for (id, isOffered) in [(mira, true), (ClientSample.bot.id, true), (sample.account.peerId, false), (service.id, false), (design, false)] {
            try openMenu(sample, id)
            XCTAssertEqual(menu(sample).contains("Create Group"), isOffered, "\(id)")
            _ = sample.app.window?.emitted?("menuClosed", [])
            sample.app.show(["menu": .null])
            try sample.settle("no menu") { menu(sample).isEmpty }
        }
    }

    func testTheComposeButtonOffersOnlyWhatTheClientCreates() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.tap("compose")
        try sample.settle("menu") { !menu(sample).isEmpty }
        XCTAssertEqual(menu(sample), ["New Group"])
        _ = sample.app.window?.emitted?("menuClosed", [])
        try sample.settle("no menu") { menu(sample).isEmpty && sample.page == nil }
        try sample.tap("contacts-open")
        try sample.tap("contact-add")
        try sample.settle("the form at once") { sample.sheet == "Add Contact" && menu(sample).isEmpty }
    }

    func testTheComposeButtonIsThereAgainAfterAForum() throws {
        let sample = try SampleApp(self, opensSettings: false), forum = ClientSample.forum.id
        try sample.tap(PeerAndThreadId(peerId: forum, threadId: nil).row)
        try sample.settle("topics") { sample.place == ClientSample.forum.title && !sample.shows("compose") }
        try sample.tap("place-back")
        try sample.settle("all chats") { sample.place.isEmpty && sample.shows("compose") }
        try sample.tap("compose")
        try sample.settle("menu") { menu(sample) == ["New Group"] }
    }

    func testAChatWithAPersonBecomesAGroupWithAName() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try direct(sample, mira)
        try sample.settle("name") { sample.page?.value("name").asString == "Alex & Mira" }
        XCTAssertEqual(members(sample), [mira])
        try sample.act("Create")
        try sample.settle("new chat") { chat(sample) == "Alex & Mira" && sample.page == nil }
        let id = try XCTUnwrap(sample.history?.place.peerId), group = try XCTUnwrap(try peer(sample, id) as? TelegramGroup)
        XCTAssertEqual([group.participantCount, sample.chats.filter { $0 == id }.count], [2, 1])
        XCTAssertTrue(sample.dialog.isEmpty)
    }

    func testContactsLeadThroughMembersToTheNewGroup() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try choosing(sample)
        try sample.settle("counter") { sample.title.hasSuffix("0/200,000") }
        for id in [mira, tomas] { toggle(sample, id) }
        try sample.settle("chips and counter") { sample.title.hasSuffix("2/200,000") && sample.page?.value("selected").asList?.count == 2 }
        _ = sample.page?.send("searchChanged", ["ada"])
        try sample.settle("found") { Self.shows(sample, "Ada Park") && !Self.shows(sample, "Tomas Berg") }
        toggle(sample, ada)
        try sample.settle("everybody again") { Self.shows(sample, "Tomas Berg") && sample.title.hasSuffix("3/200,000") }
        _ = sample.page?.send("removeToken", [.int(Int(tomas.toInt64()))])
        try sample.settle("one less") { sample.title.hasSuffix("2/200,000") }
        try sample.act("Next")
        try sample.settle("group page") { sample.title == "New Group" && members(sample) == [mira, ada] }
        try sample.settle("name field") { sample.page?.editing == true }
        try sample.settle("suggested name") { sample.page?.value("name").asString == "Alex & Mira, Ada" }
        sample.page?.show(["name": ""])
        try sample.act("Create")
        sample.draw(5)
        XCTAssertEqual([sample.page?.value("creating"), sample.page?.value("name")], [false, ""])
        sample.type("Lake Walks")
        try sample.settle("name") { sample.page?.value("name").asString == "Lake Walks" }
        try sample.act("Create")
        try sample.settle("new chat") { chat(sample) == "Lake Walks" && sample.page == nil }
        XCTAssertTrue(sample.texts().contains { $0.contains("Lake Walks") })
    }

    func testGoingBackKeepsTheChosenPeople() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try choosing(sample)
        toggle(sample, mira)
        try sample.act("Next")
        try sample.settle("group page") { sample.title == "New Group" }
        try sample.tap("page-close")
        try sample.settle("members page") { sample.title.hasSuffix("1/200,000") }
        try sample.tap("page-close")
        try sample.settle("empty page") { sample.page == nil }
    }

    func testMembersAreAddedAndRemovedOnThePage() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try direct(sample, mira)
        try sample.tap("add")
        try sample.settle("picker") { sample.sheet == "Select users" && sample.app.screens["modal"]?.value("list").fields?["items"]?.asList?.isEmpty == false }
        let picker = try XCTUnwrap(sample.app.screens["modal"])
        XCTAssertEqual(picker.value("list").fields?["items"]?.asList?.filter { $0.fields?["enabled"] == false }.compactMap { $0.fields?["peerId"]?.asString }, [row(mira)])
        for id in [tomas, ada] { _ = picker.send("open", [.string(row(id))]) }
        try sample.settle("OK") { sample.app.window?.value("modal").fields?["enabled"] == true }
        try sample.tap("modal-primary")
        try sample.settle("three members") { sample.sheet.isEmpty && members(sample) == [mira, tomas, ada] && sample.shows(row(ada)) }
        try sample.tap(row(tomas))
        try sample.pick("Remove")
        try sample.settle("two members") { members(sample) == [mira, ada] }
    }

    func testABasicGroupTakesNoMoreThanItsLimit() throws {
        let sample = try SampleApp(self, opensSettings: false), full = "You will be able to add more members after you create the group."
        try setLimit(sample, 2)
        try choosing(sample)
        try sample.settle("limit on the page") { sample.page?.value("limits").fields?["maxGroupMembers"] == 2 }
        for id in [mira, tomas, ada] { toggle(sample, id) }
        try sample.settle("the limit") { sample.dialog == full }
        try sample.tap("primary")
        XCTAssertEqual(sample.page?.value("selected").asList?.count, 2)
        try sample.act("Next")
        try sample.settle("full group") { members(sample) == [mira, tomas] && sample.title == "New Group" }
        try sample.tap("add")
        try sample.settle("nobody more") { sample.dialog == full && sample.sheet.isEmpty }
        try sample.tap("primary")
        try setLimit(sample, 4)
        try sample.tap("add")
        try sample.settle("picker") { sample.sheet == "Select users" && sample.app.screens["modal"]?.value("list").fields?["items"]?.asList?.count == 5 }
        for id in [ada, SamplePeers.id(5), oskar] { _ = sample.app.screens["modal"]?.send("open", [.string(row(id))]) }
        try sample.settle("the limit in the picker") { sample.dialog == full }
        try sample.tap("primary")
        try sample.tap("modal-primary")
        try sample.settle("four") { members(sample).count == 4 }
    }

    func testTheTimerStartsWithTheAccountsDefault() throws {
        let sample = try SampleApp(self, opensSettings: false), groups = slow(sample)
        sample.app.main?.pages.open("settings.autoremove")
        try sample.tap("604800")
        try sample.settle("question") { !sample.dialog.isEmpty }
        try sample.tap("primary")
        try direct(sample, mira)
        try sample.settle("a week") { sample.texts("timer").contains("1 weeks") }
        try create(sample, groups)
        groups.refuse(.generic)
        try sample.settle("refusal") { !sample.dialog.isEmpty }
        try sample.tap("primary")
        try sample.tap("timer")
        try sample.pick("1 days")
        try sample.settle("a day") { sample.texts("timer").contains("1 days") }
        try create(sample, groups)
        groups.refuse(.generic)
        try sample.settle("refusal") { !sample.dialog.isEmpty }
        try sample.tap("primary")
        try sample.tap("timer")
        try sample.pick("Disable")
        try sample.settle("off") { sample.texts("timer").contains("Off") }
        try create(sample, groups)
        XCTAssertEqual(groups.asked.map(\.timer), [604_800, 86400, 0])
    }

    func testTheTimerGoesToTheNewGroup() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try direct(sample, mira)
        try sample.tap("timer")
        try sample.pick("2 days")
        try sample.act("Create")
        try sample.settle("new chat") { chat(sample) == "Alex & Mira" && sample.page == nil }
        let id = try XCTUnwrap(sample.history?.place.peerId)
        let data = try XCTUnwrap(first(sample.account.postbox.transaction { $0.getPeerCachedData(peerId: id) as? CachedGroupData }) ?? nil)
        XCTAssertEqual(data.autoremoveTimeout, .known(CachedPeerAutoremoveTimeout.Value(peerValue: 172_800)))
    }

    func testARefusalNamesTheReasonAndKeepsWhatWasTyped() throws {
        let sample = try SampleApp(self, opensSettings: false), groups = slow(sample)
        try direct(sample, mira)
        try sample.settle("name field") { sample.page?.editing == true && sample.page?.value("name").asString == "Alex & Mira" }
        try sample.tap("timer")
        try sample.pick("1 days")
        let reasons: [(CreateGroupError, String)] = [
            (.privacy, "Sorry, you can't create a group with these users due to their privacy settings."), (.tooMuchJoined, "Sorry, you are a member of too many groups and channels. Please leave some before creating a new one."),
            (.serverProvided("Groups are closed until Monday."), "Groups are closed until Monday."), (.restricted, sample.app.strings.strings["UnknownError"] ?? ""), (.generic, sample.app.strings.strings["UnknownError"] ?? ""),
        ]
        for (error, text) in reasons {
            try create(sample, groups)
            groups.refuse(error)
            try sample.settle(text) { !text.isEmpty && sample.dialog == text }
            try sample.tap("primary")
            XCTAssertEqual([sample.page?.value("name"), sample.page?.value("autoremove"), sample.page?.value("creating")], ["Alex & Mira", 86400, false])
            XCTAssertEqual(members(sample), [mira])
        }
        XCTAssertEqual(chat(sample), "Mira Lindqvist")
    }

    func testTheSampleRefusesAGroupWithNobodyWhoAllowsIt() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try direct(sample, oskar)
        try sample.act("Create")
        try sample.settle("privacy") { sample.dialog == "Sorry, you can't create a group with these users due to their privacy settings." }
        XCTAssertEqual(sample.title, "New Group")
    }

    func testTheNewGroupSaysWhoIsMissing() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try choosing(sample)
        for id in [mira, oskar] { toggle(sample, id) }
        try sample.act("Next")
        try sample.settle("group page") { sample.title == "New Group" && sample.page?.editing == true && sample.page?.value("name") == "Alex & Mira, Oskar" }
        sample.type("")
        XCTAssertEqual(sample.page?.focus(on: "name", selectAll: true), true)
        sample.type("Bridge")
        try sample.act("Create")
        try sample.settle("new chat") { chat(sample) == "Bridge" && sample.dialog.hasPrefix("Oskar Holm restricts adding them to groups.") }
        let id = try XCTUnwrap(sample.history?.place.peerId)
        XCTAssertEqual((try peer(sample, id) as? TelegramGroup)?.participantCount, 2)
    }

    func testEveryMissingPersonIsNamed() throws {
        let sample = try SampleApp(self, opensSettings: false), groups = slow(sample)
        try direct(sample, mira)
        try create(sample, groups)
        groups.make(design, without: [try peer(sample, ada), try peer(sample, oskar)])
        try sample.settle("both") { chat(sample) == "Design Review" && sample.dialog.hasPrefix("Ada Park, Oskar Holm\n\n2 users restrict") }
    }

    func testTwoPressesMakeOneGroup() throws {
        let sample = try SampleApp(self, opensSettings: false), groups = slow(sample)
        try direct(sample, mira)
        try create(sample, groups)
        try sample.settle("progress") { sample.app.window?.value("page").fields?["action"]?.fields?["loading"] == true }
        _ = sample.app.window?.emitted?("pageAction", [])
        _ = sample.page?.send("done")
        _ = sample.page?.emitted?("submit", [])
        try sample.tap("add")
        sample.draw(10)
        XCTAssertEqual(groups.asked.count, 1)
        XCTAssertTrue(sample.sheet.isEmpty)
        groups.make(design)
        _ = sample.page?.send("done")
        try sample.settle("chat") { chat(sample) == "Design Review" && sample.page == nil }
        XCTAssertEqual(groups.asked.count, 1)
    }

    func testClosingThePageCancelsTheRequest() throws {
        let sample = try SampleApp(self, opensSettings: false), groups = slow(sample)
        try direct(sample, mira)
        try create(sample, groups)
        sample.draw(5)
        XCTAssertEqual(groups.running, 1)
        try sample.tap("page-close")
        try sample.settle("cancelled request") { sample.page == nil && groups.running == 0 }

        try direct(sample, mira)
        try create(sample, groups)
        XCTAssertEqual([groups.asked.count, groups.running], [2, 1])
        sample.app.main?.open(tomas)
        try sample.settle("cancelled by another chat") { chat(sample) == "Tomas Berg" && groups.running == 0 }

        try direct(sample, mira)
        try create(sample, groups)
        XCTAssertEqual([groups.asked.count, groups.running], [3, 1])
        groups.make(design)
        try sample.settle("the only group") { chat(sample) == "Design Review" && groups.running == 0 }
    }

    func testALateAnswerOpensNothing() throws {
        let sample = try SampleApp(self, opensSettings: false), groups = slow(sample)
        try direct(sample, mira)
        try create(sample, groups)
        try sample.tap("page-close")
        try sample.settle("the chat below") { sample.page == nil }
        groups.make(design, without: [try peer(sample, oskar)])
        sample.draw(20)
        XCTAssertEqual([chat(sample), sample.dialog], ["Mira Lindqvist", ""])

        try direct(sample, tomas)
        try create(sample, groups)
        weak var before = sample.app.main
        sample.app.session.beginAddingAccount()
        try sample.settle("second account") { sample.app.main != nil && sample.app.main !== before && sample.app.screens["chats"] != nil && sample.page == nil }
        groups.make(design)
        sample.draw(20)
        XCTAssertEqual([chat(sample), sample.dialog], ["", ""])

        let last = slow(sample)
        try direct(sample, ada)
        try create(sample, last)
        sample.app.main?.shutdown()
        sample.app.main?.pages.clear()
        last.make(design)
        sample.draw(20)
        XCTAssertEqual(chat(sample), "Ada Park")
    }

    func testAPhotoIsPickedChangedAndRemoved() throws {
        let sample = try SampleApp(self, opensSettings: false), panels = Panels()
        let helpers = HeadlessIsolatedHelpers(), jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 0xFF, 0xD9])
        helpers.handle(IsolatedHelper.imageDecode.name) { request, reply in
            let isPicture = PhotoRequest(request.payload)?.input.starts(with: Data([0x89, 0x50, 0x4E, 0x47])) == true
            reply(isPicture ? EncodedPhoto(width: 1280, height: 800, jpeg: jpeg).map { .reply($0.encode()) } ?? .crash : .failure(.unsupportedInput))
        }
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.imageDecode)
        let photos = Attachments(sample.account.postbox.mediaBox, photos: ImageDecodeIsolatedClient(service: { service }), panels: panels)
        sample.app.main?.pages.photos = photos
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/sample").standardized
        func picked() -> String { sample.page?.value("photo").asString ?? "" }
        try direct(sample, mira)
        try sample.tap("photo")
        sample.draw(5)
        XCTAssertEqual([picked(), "\(panels.asked)"], ["", "1"])
        panels.answer = .chosen([folder.appendingPathComponent("notes.txt")])
        try sample.tap("photo")
        try sample.settle("not a photo") { sample.dialog == "Telegram didn't change the photo." }
        try sample.tap("primary")
        panels.answer = .chosen([folder.appendingPathComponent("photo.png")])
        try sample.tap("photo")
        try sample.settle("photo") { !picked().isEmpty }
        try sample.tap("photo")
        try sample.pick("Remove photo")
        try sample.settle("no photo") { picked().isEmpty }
        try sample.tap("photo")
        try sample.settle("photo again") { !picked().isEmpty }
        try sample.act("Create")
        try sample.settle("new chat") { chat(sample) == "Alex & Mira" && sample.page == nil }
        let id = try XCTUnwrap(sample.history?.place.peerId)
        try sample.settle("photo of the group") { (try? peer(sample, id))?.smallProfileImage != nil }
        let picture = try XCTUnwrap(try peer(sample, id).smallProfileImage)
        try sample.settle("stored") { sample.account.postbox.mediaBox.completedResourcePath(picture.resource) != nil }

        let groups = slow(sample)
        try direct(sample, tomas)
        try sample.tap("photo")
        try sample.settle("photo") { !picked().isEmpty }
        try create(sample, groups)
        groups.make(design)
        try sample.settle("the failed upload") { chat(sample) == "Design Review" && sample.dialog == "Telegram didn't change the photo." }
        XCTAssertEqual(groups.photos, [design])
    }
}
