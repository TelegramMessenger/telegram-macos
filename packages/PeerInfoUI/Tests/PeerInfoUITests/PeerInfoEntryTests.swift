import AccountTestSupport
import Foundation; import PlatformServices
import HostedRows
import InputDataUI
import LoomCore
import FoundationUtils
import Colors
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import WindowChrome
import XCTest
@testable import PeerInfoHeaderActions
@testable import PeerInfoUI

final class PeerInfoEntryTests: XCTestCase {
    private let card: PeerInfoViewType = .modern(position: .single, insets: PlatformEdgeInsets(top: 5, left: 7, bottom: 11, right: 13))

    func testTopicLinksAndEntryEqualityAndStableIDs() {
        XCTAssertEqual(topicShareLink(prefix: "https://t.me/", publicAddress: "sample_forum", groupId: 123, threadId: 12), "https://t.me/sample_forum/12")
        XCTAssertEqual(topicShareLink(prefix: "https://t.me/", publicAddress: nil, groupId: 123, threadId: 12), "https://t.me/c/123/12")
        XCTAssertEqual(topicShareLink(prefix: "https://t.me/", publicAddress: "", groupId: 123, threadId: 12), "https://t.me/c/123/12")

        let size = CGSize(width: 380, height: 600)
        let arguments = testUserArgs(context: EntryTestContext(), peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(45)), state: UserInfoState())
        func entry(_ id: Int, _ content: PeerInfoEntry.Content, section: Int = 2, position: PeerInfoViewType? = nil) -> PeerInfoEntry {
            PeerInfoEntry(placement: .init(section: section, position: position ?? card, id: id, order: section * 1_000 + id), content: content)
        }
        let original = entry(121, .about(arguments, "About", launch: {}))
        let changes = [
            entry(121, .about(arguments, "About", launch: {}), section: 3), entry(121, .about(arguments, "Bio", launch: {})), entry(121, .about(arguments, "About")),
            entry(121, .about(arguments, "About", onlyInApp: true, launch: {})), entry(121, .about(arguments, "About", launch: {}), position: .legacy), entry(122, .action(arguments)),
        ]
        XCTAssertEqual(original, entry(121, .about(arguments, "About", launch: {})))
        for change in changes { XCTAssertFalse(original == change || change == original) }
        let absent: Int32? = nil, none: String? = nil
        XCTAssertEqual(entry(1, .action(arguments, [absent])), entry(1, .action(arguments, [absent])))
        let different: [any Equatable] = [Int32(0), none, "0"]
        for other in different {
            let lhs = entry(1, .action(arguments, [absent])), rhs = entry(1, .action(arguments, [other]))
            XCTAssertFalse(lhs == rhs || rhs == lhs)
        }

        let page: LoomRecord = ["blocks": [["rows": [["key": "0", "section": 2, "id": 204, "order": 2204, "position": "footer"], ["key": "gap", "section": 3, "id": 5, "order": 3005, "position": "single"]]],
                                           ["id": 7, "rows": [["key": "peerId", "section": 4, "id": 126, "order": 4126, "position": "single"]]],
                                           ["id": 8, "card": true, "rows": [["key": "peerId", "section": 5, "id": 127, "order": 5127, "position": "single"]]]]]
        let planned = PeerInfoEntry.Content.entries(page, arguments) { key, _ in key == "0" ? .init(["row"], id: "agent_info") { HostedRowItem($1, stableId: $0.stableId) } : .peerId(arguments, "42") }
        XCTAssertEqual(planned.map(\.stableId), [AnyHashable("agent_info"), 5, 50_007, 127])
        XCTAssertEqual(planned, planned.reversed().sorted())
        var moved = planned[0]
        moved.placement.id = 207
        moved.placement.order = 3207
        moved.placement.section = 3
        XCTAssertEqual(planned[0].stableId, moved.stableId)
        XCTAssertNotEqual(planned[0], moved)
        XCTAssertEqual(planned[2].rows.first?.stableId, AnyHashable(126))
        XCTAssertNotEqual(planned[0].stableId, planned[2].rows.first?.stableId)
        XCTAssertEqual(planned[1].item(size).height, PeerInfoView<EntryTestContext>.profileSectionSpacing)
        let topic = PeerInfoStructure.record("topicProfile", [:], environment: LoomStrings.shared)
        let topicRows = PeerInfoEntry.Content.entries(topic, arguments) { _, _ in nil }
        XCTAssertEqual(topicRows.first?.item(size).height, 20)

        func row(_ key: String, _ role: LoomRecord) -> PeerInfoEntry { .init(placement: .init(section: 6, position: card, id: 8, order: 6008, key: key, role: role), content: .action(arguments)) }
        let missing = row("administrators", ["count": .null]), zero = row("administrators", ["count": 0])
        XCTAssertFalse(missing == zero || zero == missing || zero == row("members", ["count": 0]))
        XCTAssertEqual(row("discussion", ["detail": "Add"]), row("discussion", ["detail": "Add"]))
        XCTAssertNotEqual(row("discussion", ["detail": "Add"]), row("discussion", ["detail": "@authors"]))
    }

    func testProfileHeaderComparisonPreservesMissingPeerAndObservedFields() throws {
        try withPostbox { postbox in
            let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))
            let thread = threadData(author: id)
            let arguments = testUserArgs(context: EntryTestContext(), peerId: id, state: UserInfoState())
            func header(_ v: PeerView, strict: Bool = false, thread: MessageHistoryThreadData? = nil) -> PeerInfoEntry {
                .init(placement: .init(section: 1, position: card, order: 1000), content: .header(arguments, .init(view: v, matchesSingleMissingPeer: strict), thread: thread, threadId: thread.map { _ in 1 }))
            }
            func topic(_ v: PeerView) -> PeerInfoEntry { header(v, strict: true, thread: thread) }
            func user(_ v: PeerView) -> PeerInfoEntry { header(v) }
            func group(_ v: PeerView) -> PeerInfoEntry { header(v, strict: true) }
            func channel(_ v: PeerView) -> PeerInfoEntry { header(v) }

            let missing = try peerView(postbox, id)
            XCTAssertTrue(user(missing) == user(missing) && channel(missing) == channel(missing))
            XCTAssertFalse(group(missing) == group(missing) || topic(missing) == topic(missing))

            try read(postbox.transaction { $0.updatePeersInternal([testUser(id: 7, firstName: "Before")]) { _, u in u } })
            let stored = try peerView(postbox, id)
            XCTAssertFalse(user(missing) == user(stored))
            XCTAssertTrue(group(stored) == group(missing) && group(missing) == group(stored) && group(stored) == group(stored))
            XCTAssertTrue(topic(stored) == topic(missing) && topic(missing) == topic(stored) && topic(stored) == topic(stored))

            try read(postbox.transaction { $0.updatePeerCachedData(peerIds: [id]) { _, _ in CachedUserData().withUpdatedAbout("About") } })
            let withAbout = try peerView(postbox, id)
            XCTAssertFalse(user(stored) == user(withAbout))
            XCTAssertTrue(channel(withAbout) == channel(try peerView(postbox, id)))

            try read(postbox.transaction { $0.updateCurrentPeerNotificationSettings([id: TelegramPeerNotificationSettings.defaultSettings]) })
            let withNotif = try peerView(postbox, id)
            XCTAssertFalse(channel(withAbout) == channel(withNotif))
            XCTAssertTrue(group(withNotif) == group(try peerView(postbox, id)))
        }
    }

    func testManagedDraftChangesPreserveMissingDataAndEmptyDescription() throws {
        try withPostbox { postbox in
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(8))
            let group = TelegramGroup(id: groupId, title: "Title", photo: [], participantCount: 1, role: .member,
                                      membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
            let channel = testChannel(id: 9, title: "Title", broadcast: true)
            try read(postbox.transaction { $0.updatePeersInternal([group, channel]) { _, u in u } })
            for peerId in [groupId, channel.id] {
                for includesBasic in [true, false] where !(peerId == groupId && !includesBasic) {
                    let change = peerInfoManagedChanges(.init(editingName: "", editingDescriptionText: "New"), peer: peerViewMainPeer(try peerView(postbox, peerId)), cachedData: try peerView(postbox, peerId).cachedData, includesBasicGroups: includesBasic)
                    XCTAssertEqual(change.title, "")
                    XCTAssertNil(change.description)
                }
                try read(postbox.transaction { $0.updatePeerCachedData(peerIds: [peerId]) { _, _ in peerId == groupId ? (CachedGroupData().withUpdatedAbout("Previous") as CachedPeerData) : CachedChannelData().withUpdatedAbout("Previous") } })
                let view = try peerView(postbox, peerId)
                for (name, about, edited) in [(nil, "", false), ("Title ", "Previous\n", false), ("Title", "", true), ("New", "Previous", true)] as [(String?, String, Bool)] {
                    let state = PeerInfoManagedState(editingState: name.map { .init(editingName: $0, editingDescriptionText: about) })
                    let arguments: PeerInfoArguments = peerId == groupId ? testGroupArgs(peerId: peerId, state: state) : testChannelArgs(peerId: peerId, state: state)
                    XCTAssertEqual(arguments.hasEdits(mainPeer: peerViewMainPeer(view), cachedData: view.cachedData), edited, "\(name ?? "nil") \(about)")
                    arguments.opened = state.editingState?.texts ?? [:]
                    XCTAssertFalse(arguments.hasEdits(mainPeer: peerViewMainPeer(view), cachedData: view.cachedData))
                }
                for includesBasic in [true, false] {
                    let clear = peerInfoManagedChanges(.init(editingName: "Title", editingDescriptionText: ""), peer: peerViewMainPeer(view), cachedData: view.cachedData, includesBasicGroups: includesBasic)
                    XCTAssertNil(clear.title)
                    if peerId == groupId && !includesBasic {
                        XCTAssertNil(clear.description)
                    } else {
                        XCTAssertEqual(clear.description, "")
                        let rename = peerInfoManagedChanges(.init(editingName: "New", editingDescriptionText: "Previous"), peer: peerViewMainPeer(view), cachedData: view.cachedData, includesBasicGroups: includesBasic)
                        XCTAssertEqual(rename.title, "New")
                        XCTAssertNil(rename.description)
                    }
                }
            }
        }
    }

    func testPeerEntriesMapToPageSlotsAndWireHeaderEffectsAndNoteField() throws {
        InputDataUIHooks.install(mainWindow: { fatalError() })
        UITestBootstrap.install()
        try withPostbox { postbox in
            let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
            let context = EntryTestContext(fixturePeerId: accountId)
            let user = testUser(id: 45, firstName: "Sample", username: "sample", phone: "888123", botInfo: .init(flags: [.hasWebApp, .canEdit], inlinePlaceholder: nil))
            let supergroup = testChannel(id: 11, flags: [.isCreator])
            let broadcast = testChannel(id: 33, flags: [.isCreator], broadcast: true)
            try read(postbox.transaction { transaction in
                transaction.updatePeersInternal([user, supergroup, broadcast]) { _, u in u }
                transaction.updatePeerCachedData(peerIds: [user.id]) { _, _ in CachedUserData().withUpdatedAbout("Bio").withUpdatedFlags([.translationHidden]) }
                transaction.updatePeerCachedData(peerIds: [supergroup.id, broadcast.id]) { _, _ in CachedChannelData().withUpdatedAbout("Info").withUpdatedFlags([.canViewStats, .translationHidden]).withUpdatedStatsDatacenterId(2) }
                transaction.updateCurrentPeerNotificationSettings([broadcast.id: TelegramPeerNotificationSettings.defaultSettings])
            })
            let media = PeerMediaTabsData(collections: [], loaded: true)
            for editing in [false, true] {
                let uArgs = testUserArgs(context: context, peerId: user.id, state: UserInfoState(editingState: editing ? .init(editingFirstName: "Draft") : nil))
                let uView = try peerView(postbox, user.id)
                let uRows = userInfoEntries(view: uView, arguments: uArgs, mediaTabsData: media, source: .none, stories: nil, personalChannel: nil,
                                            revenueState: nil, tonRevenueState: nil, webAppLocationAllowed: false, savedMuicProfileState: nil, mutedByDefault: false, accountPeerId: accountId)
                XCTAssertEqual(rowsWithoutAPageSlot(PeerInfoEditBlock.replace(uRows, arguments: uArgs, mainPeer: peerViewMainPeer(uView).map(EnginePeer.init), peerIsContact: uView.peerIsContact)), [], "user \(editing)")
                XCTAssertEqual(uArgs.hasEdits(mainPeer: peerViewMainPeer(uView), cachedData: uView.cachedData), editing)

                let gArgs = testGroupArgs(context: context, peerId: supergroup.id, state: PeerInfoManagedState(editingState: editing ? .init(editingName: nil, editingDescriptionText: "Draft") : nil))
                let gView = try peerView(postbox, supergroup.id)
                let gRows = groupInfoEntries(view: gView, arguments: gArgs, mediaTabsData: media, inviteLinksCount: 2, joinRequestsCount: 1,
                                             availableReactions: nil, revenueState: nil, mutedByDefault: false, resolveMainPeer: { peer, _ in peer })
                XCTAssertEqual(rowsWithoutAPageSlot(PeerInfoEditBlock.replace(gRows, arguments: gArgs, mainPeer: peerViewMainPeer(gView).map(EnginePeer.init), peerIsContact: gView.peerIsContact)), [], "group \(editing)")

                let cArgs = testChannelArgs(context: context, peerId: broadcast.id, state: PeerInfoManagedState(editingState: editing ? .init(editingName: nil, editingDescriptionText: "") : nil))
                let cView = try peerView(postbox, broadcast.id)
                let cRows = channelInfoEntries(view: cView, arguments: cArgs, mediaTabsData: media, inviteLinksCount: 2, joinRequestsCount: 3,
                                               availableReactions: .init(hash: 0, reactions: []), stories: nil, revenueState: nil, tonRevenueState: nil, mutedByDefault: false,
                                               resolveMainPeer: { peer, _ in peer })
                XCTAssertEqual(rowsWithoutAPageSlot(PeerInfoEditBlock.replace(cRows, arguments: cArgs, mainPeer: peerViewMainPeer(cView).map(EnginePeer.init), peerIsContact: cView.peerIsContact)), [], "channel \(editing)")
            }
            let broadcastView = try peerView(postbox, broadcast.id)
            let channelArgs = testChannelArgs(context: context, peerId: broadcast.id)
            channelArgs.peer = broadcast
            var translated = 0
            let actions = peerInfoHeaderActions(arguments: channelArgs, peerId: broadcastView.peerId, cachedData: broadcastView.cachedData, notificationSettings: broadcastView.notificationSettings as? TelegramPeerNotificationSettings, isContact: broadcastView.peerIsContact, isSecret: broadcastView.peers[broadcastView.peerId] is TelegramSecretChat, peer: broadcast, threadId: nil, usesProfileLayout: true,
                                                profileBandWidth: 360, colored: false, accent: "#0000ff", mutedByDefault: false, translate: { translated += 1 }, width: 360, theme: theme)
            let buttons = actions.buttons + actions.buttons.flatMap { ($0["subItems"]?.asList ?? []).compactMap { if case let .record(item) = $0 { return item } else { return nil } } }
            buttons.filter { $0["animation"]?.asString == "menu_translate" }.forEach { actions.effect($0)?.run() }
            XCTAssertEqual(translated, 1)

            let topicArgs = TopicInfoArguments(context: context, peerId: broadcast.id, state: TopicInfoState(threadId: 42), pushViewController: { _ in }, pullNavigation: { nil }, mediaController: { nil })
            let thread = threadData(author: broadcast.id)
            XCTAssertEqual(rowsWithoutAPageSlot(topicInfoEntries(view: broadcastView, threadData: thread, threadPeer: nil, arguments: topicArgs, mediaTabsData: media)), [])
            XCTAssertEqual(topicArgs.threadData, thread)

            let noteArgs = testUserArgs(context: context, peerId: user.id, state: UserInfoState(editingState: .init(editingFirstName: "Alice")))
            for text in ["", "First line\nSecond line"] {
                let entry = PeerInfoEntry(placement: .init(section: 1, position: .singleItem, id: 105, order: 1105, input: ["id": "note", "text": .string(text)]), content: PeerInfoEditBlock.input(noteArgs))
                let field = try XCTUnwrap(entry.editField)
                XCTAssertEqual(field.id, .note)
                XCTAssertEqual(field.text, text)
                XCTAssertTrue(type(of: entry.item(CGSize(width: 380, height: 600))) == PeerInfoRowItem.self)
            }
        }
    }

    func testProfileEditPermissionsRevenueInvitesCaptionsAvatarVideoAndAdminRights() {
        let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let group = testChannel(id: 11, adminRights: TelegramChatAdminRights(rights: [.canManageTopics]))
        let creator = testChannel(id: 11, flags: [.isCreator])
        let broadcast = testChannel(id: 11, flags: [.isCreator], broadcast: true)
        XCTAssertFalse(profileMayEdit(nil, peerId: accountId, accountId: accountId))
        XCTAssertTrue(profileMayEdit(group, peerId: group.id, accountId: accountId))
        XCTAssertTrue(profileMayEdit(group, peerId: group.id, accountId: accountId, threadOwned: false))
        XCTAssertFalse(profileMayEdit(group, peerId: group.id, accountId: accountId, threadOwned: true, hasThreadPeer: true))
        XCTAssertFalse(profileMayEdit(creator, peerId: creator.id, accountId: accountId, threadOwned: false))
        XCTAssertTrue(profileMayEdit(creator, peerId: creator.id, accountId: accountId, threadOwned: true))
        XCTAssertTrue(profileMayEdit(broadcast, peerId: broadcast.id, accountId: accountId, threadOwned: false, hasThreadPeer: true))

        let plainBot = testUser(id: 1, firstName: "Bot", botInfo: .init(flags: [], inlinePlaceholder: nil))
        let editableBot = testUser(id: 1, firstName: "Bot", botInfo: .init(flags: [.canEdit], inlinePlaceholder: nil))
        #if DEBUG
        let plainExpected = (true, true)
        #else
        let plainExpected = (false, false)
        #endif
        for (peer, stars, ton): (Peer, Bool, Bool) in [(editableBot, true, true), (plainBot, plainExpected.0, plainExpected.1), (creator, true, false), (broadcast, true, true), (testChannel(id: 11, broadcast: true), false, false)] {
            let actual = peerInfoRevenueAccess(peer)
            XCTAssertEqual(actual.stars, stars)
            XCTAssertEqual(actual.ton, ton)
        }

        XCTAssertTrue(peerInfoInvitesToChannel(EnginePeer(testChannel(id: 11, broadcast: true))))
        XCTAssertTrue(peerInfoInvitesToChannel(EnginePeer(testChannel(id: 22))))
        XCTAssertFalse(peerInfoInvitesToChannel(EnginePeer(testUser(id: 23))))

        XCTAssertEqual(peerInfoBirthdayCaptions(0), ["0️⃣"])
        XCTAssertEqual(peerInfoBirthdayCaptions(-101), ["1️⃣", "0️⃣", "1️⃣"])
        XCTAssertEqual(peerInfoBirthdayCaptions(42), ["4️⃣", "2️⃣"])

        XCTAssertNil(canInviteBotAsAdmin(testUser(id: 23)))
        XCTAssertNil(canInviteBotAsAdmin(plainBot))
        XCTAssertEqual(canInviteBotAsAdmin(testChannel(id: 22, adminRights: TelegramChatAdminRights(rights: [.canAddAdmins]))), true)
        XCTAssertEqual(canInviteBotAsAdmin(broadcast), true)
        XCTAssertEqual(canInviteBotAsAdmin(testChannel(id: 22)), false)
    }

    func testTheMuteButtonOfAProfileAsksTheRuleForTheChatAndForTheTopic() throws {
        InputDataUIHooks.install(mainWindow: { fatalError() })
        UITestBootstrap.install()
        try withPostbox { postbox in
            let now: Int32 = 1_800_000_000
            let context = EntryTestContext(fixturePeerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)))
            context.clock = now
            let broadcast = testChannel(id: 33, flags: [.isCreator], broadcast: true)
            func settings(_ state: PeerMuteState) -> TelegramPeerNotificationSettings { TelegramPeerNotificationSettings(muteState: state, messageSound: .default, displayPreviews: .default, storySettings: .default) }
            func shownAsMuted(chat: PeerMuteState, topic: PeerMuteState?, byDefault: Bool) throws -> Bool? {
                try read(postbox.transaction { transaction in
                    transaction.updatePeersInternal([broadcast]) { _, u in u }
                    transaction.updatePeerCachedData(peerIds: [broadcast.id]) { _, _ in CachedChannelData().withUpdatedAbout("Info") }
                    transaction.updateCurrentPeerNotificationSettings([broadcast.id: settings(chat)])
                })
                let view = try peerView(postbox, broadcast.id)
                let actions: PeerInfoHeaderActionSet
                if let topic {
                    let args = TopicInfoArguments(context: context, peerId: broadcast.id, state: TopicInfoState(threadId: 42), pushViewController: { _ in }, pullNavigation: { nil }, mediaController: { nil })
                    var thread = threadData(author: broadcast.id)
                    thread.notificationSettings = settings(topic)
                    _ = topicInfoEntries(view: view, threadData: thread, threadPeer: nil, arguments: args, mediaTabsData: PeerMediaTabsData(collections: [], loaded: true))
                    actions = peerInfoHeaderActions(arguments: args, peerId: view.peerId, cachedData: view.cachedData, notificationSettings: view.notificationSettings as? TelegramPeerNotificationSettings, isContact: view.peerIsContact, isSecret: view.peers[view.peerId] is TelegramSecretChat, peer: broadcast, threadId: 42, usesProfileLayout: true, profileBandWidth: 360, colored: false, accent: "#0000ff", mutedByDefault: byDefault, translate: {}, width: 360, theme: theme)
                } else {
                    let args = testChannelArgs(context: context, peerId: broadcast.id)
                    args.peer = broadcast
                    actions = peerInfoHeaderActions(arguments: args, peerId: view.peerId, cachedData: view.cachedData, notificationSettings: view.notificationSettings as? TelegramPeerNotificationSettings, isContact: view.peerIsContact, isSecret: view.peers[view.peerId] is TelegramSecretChat, peer: broadcast, threadId: nil, usesProfileLayout: true, profileBandWidth: 360, colored: false, accent: "#0000ff", mutedByDefault: byDefault, translate: {}, width: 360, theme: theme)
                }
                let buttons = actions.buttons + actions.buttons.flatMap { ($0["subItems"]?.asList ?? []).compactMap { if case let .record(item) = $0 { return item } else { return nil } } }
                guard let button = buttons.first(where: { $0["action"]?.asString == "mute" }), let label = button["label"]?.asString else { return nil }
                return label == "PeerInfo.Action.Unmute"
            }
            XCTAssertEqual(try shownAsMuted(chat: .default, topic: nil, byDefault: true), true)
            XCTAssertEqual(try shownAsMuted(chat: .default, topic: nil, byDefault: false), false)
            XCTAssertEqual(try shownAsMuted(chat: .unmuted, topic: nil, byDefault: true), false)
            XCTAssertEqual(try shownAsMuted(chat: .muted(until: now - 1), topic: nil, byDefault: false), false)
            XCTAssertEqual(try shownAsMuted(chat: .muted(until: now + 1), topic: nil, byDefault: false), true)
            XCTAssertEqual(try shownAsMuted(chat: .muted(until: now + 1), topic: .default, byDefault: false), true)
            XCTAssertEqual(try shownAsMuted(chat: .muted(until: now + 1), topic: .unmuted, byDefault: false), false)
            XCTAssertEqual(try shownAsMuted(chat: .default, topic: .default, byDefault: true), true)
            XCTAssertEqual(try shownAsMuted(chat: .default, topic: .muted(until: now - 1), byDefault: true), false)
        }
    }

    private func threadData(author: PeerId) -> MessageHistoryThreadData {
        MessageHistoryThreadData(
            creationDate: 100, isOwnedByMe: false, author: author, info: .init(title: "Topic", icon: nil, iconColor: 0x6FB9F0),
            incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0,
            isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false
        )
    }

    private func rowsWithoutAPageSlot(_ entries: [PeerInfoEntry]) -> [String] {
        entries.compactMap { entry -> String? in
            entry.rows.isEmpty && entry.editField == nil && !["info", "header", "gap", "media", "widget"].contains(entry.placement.key) ? "\(entry.placement.key):\(entry.stableId)" : nil
        }
    }

    func testAnOpenPhotoKeepsTheNameOverItThroughLaterLayoutPasses() throws {
        UITestBootstrap.install()
        WindowChrome.install()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let account = try OfflineAccount.open(at: folder.path).account, context = EntryTestContext(account: account), size = NSMakeSize(600, 700)
        let photo = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 640), resource: LocalFileMediaResource(fileId: 1), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let user = testUser(id: 7, firstName: "Alice").withUpdatedPhoto([photo])
        try read(account.postbox.transaction { $0.updatePeersInternal([user]) { _, u in u } })
        let arguments = testUserArgs(context: context, peerId: user.id)
        let view = PeerInfoEntryHeader(view: try peerView(account.postbox, user.id), matchesSingleMissingPeer: false)
        let header = try XCTUnwrap(PeerInfoEntry(placement: .init(section: 1, position: card, order: 1000), content: .header(arguments, view, thread: nil, threadId: nil)).item(size) as? PeerInfoProfileHeader<EntryTestContext>)
        guard case let .bundled(_, bundle) = PeerInfoLoomPage.source else { return XCTFail() }
        let surface = PeerInfoView<EntryTestContext>(frame: size.bounds), root = try LoomScreenController(.bundled(id: "peerinfo.root", bundle: bundle), environment: testLightEnvironment())
        root.loadViewIfNeeded()
        surface.page = root
        surface.list.attach(environment: testLightEnvironment(), account: NSObject())
        surface.list.peerInfoMerge(peerInfoInsert([header]))
        surface.updateProfileIdentity(header)
        surface.navigationBar.set("bar", ["actions": [["id": "edit", "title": "Edit"]]])
        root.set("width", .int(520))
        surface.updateLayout()
        surface.navigationBar.updateNow()
        let edge = try XCTUnwrap(surface.navigationBar.actionsLeadingEdge)
        root.set("width", .int(898))
        surface.updateLayout()
        XCTAssertEqual(try XCTUnwrap(surface.navigationBar.actionsLeadingEdge) - edge, 898 - 520, accuracy: 1)
        arguments.isAvatarExpanded = true
        _ = header.makeSize(size.width, oldWidth: 0)
        surface.list.placeInlineHeaderIdentity(header, top: 0, centerX: 300, nameTop: 400, visible: true)
        for _ in 0 ..< 2 { surface.refreshProfileIdentity(for: header) }
        XCTAssertFalse(surface.updateProfileIdentity(header))
        XCTAssertNotEqual(surface.list.screen?.loomView?.runtime.value(of: "inlineHeaderIdentity"), .null)
    }

    private func withPostbox(_ body: (Postbox) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) } }
        try body(OfflineAccount.database(at: root.path))
    }

    private func peerView(_ postbox: Postbox, _ id: PeerId) throws -> PeerView { try read(postbox.peerView(id: id)) }

    private func read<T>(_ signal: Signal<T, NoError>) throws -> T {
        let ready = expectation(description: "fixture")
        var value: T?
        let request = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0; ready.fulfill() })
        defer { request.dispose() }
        wait(for: [ready], timeout: 5)
        return try XCTUnwrap(value)
    }
}
