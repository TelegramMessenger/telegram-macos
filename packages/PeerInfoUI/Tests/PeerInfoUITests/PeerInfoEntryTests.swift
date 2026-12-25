import Foundation; import PlatformServices
import InputDataUI
import LoomCore
import FoundationUtils
import Colors
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import XCTest
@testable import PeerInfoHeaderActions
@testable import PeerInfoUI

final class PeerInfoEntryTests: XCTestCase {
    private let card: PeerInfoViewType = .modern(position: .single, insets: PlatformEdgeInsets(top: 5, left: 7, bottom: 11, right: 13))

    func testTopicLinksAndEntryEqualityAndStableIDs() {
        XCTAssertEqual(topicShareLink(prefix: "https://t.me/", publicAddress: "sample_forum", groupId: 123, threadId: 12), "https://t.me/sample_forum/12")
        XCTAssertEqual(topicShareLink(prefix: "https://t.me/", publicAddress: nil, groupId: 123, threadId: 12), "https://t.me/c/123/12")
        XCTAssertEqual(topicShareLink(prefix: "https://t.me/", publicAddress: "", groupId: 123, threadId: 12), "https://t.me/c/123/12")

        typealias U = UserInfoEntry<EntryTestContext>
        let original = U(placement: .init(section: 2, position: card, id: 121, order: 2123, action: nil), content: .about(text: "About", launchApp: true, agentSetup: false))
        let changes: [U] = [
            .init(placement: .init(section: 3, position: card, id: 121, order: 3123, action: nil), content: .about(text: "About", launchApp: true, agentSetup: false)),
            .init(placement: .init(section: 2, position: card, id: 121, order: 2123, action: nil), content: .about(text: "Bio", launchApp: true, agentSetup: false)),
            .init(placement: .init(section: 2, position: card, id: 121, order: 2123, action: nil), content: .about(text: "About", launchApp: false, agentSetup: false)),
            .init(placement: .init(section: 2, position: card, id: 121, order: 2123, action: nil), content: .about(text: "About", launchApp: true, agentSetup: true)),
            .init(placement: .init(section: 2, position: .legacy, id: 121, order: 2123, action: nil), content: .about(text: "About", launchApp: true)),
            .init(placement: .init(section: 2, position: card, id: 122, order: 2127, action: nil), content: .aboutInfo(text: "About")),
        ]
        XCTAssertTrue(original.isEqual(to: original))
        for change in changes { XCTAssertFalse(original.isEqual(to: change) || change.isEqual(to: original)) }

        let first = U(placement: .init(section: 2, position: .textBottomItem, id: 204, order: 2204, action: nil), content: .agent(index: 4, row: ["id": "info"]))
        let moved = U(placement: .init(section: 3, position: .textBottomItem, id: 207, order: 3207, action: nil), content: .agent(index: 7, row: ["id": "info"]))
        XCTAssertEqual(first.stableId, moved.stableId)
        XCTAssertFalse(first.isEqual(to: moved))
        let rowId = U(placement: .init(section: 2, position: card, id: 126, order: 2126, action: nil), content: .peerId(value: "42")).stableId
        let agentId = U(placement: .init(section: 2, position: card, id: 200, order: 2200, action: nil), content: .agent(index: 0, row: ["id": "info"])).stableId
        XCTAssertEqual(rowId, AnyHashable(126))
        XCTAssertEqual(agentId, AnyHashable("agent_info"))
        XCTAssertNotEqual(rowId, agentId)

        typealias C = ChannelInfoEntry<EntryTestContext>
        let p = PeerInfoPlacement(section: 6, position: card, id: 8, order: 6008, action: nil)
        let missing = C(placement: p, content: .admins(count: nil))
        let zero = C(placement: p, content: .admins(count: 0))
        XCTAssertFalse(missing.isEqual(to: zero) || zero.isEqual(to: missing) || zero.isEqual(to: C(placement: p, content: .members(count: 0))))
        let discussion = C(placement: p, content: .discussion(group: nil, participantsCount: nil))
        XCTAssertTrue(discussion.isEqual(to: discussion))
        XCTAssertFalse(discussion.isEqual(to: C(placement: p, content: .discussion(group: nil, participantsCount: 0))))
    }

    func testProfileHeaderComparisonPreservesMissingPeerAndObservedFields() throws {
        try withPostbox { postbox in
            let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))
            let thread = threadData(author: id)
            let p0 = PeerInfoPlacement(section: 1, position: card, id: 0, order: 100000, action: nil)
            func topic(_ v: PeerView) -> TopicInfoEntry<EntryTestContext> { .init(placement: p0, content: .info(view: .init(view: v, matchesSingleMissingPeer: true), threadPeer: nil, editing: false, threadData: thread, threadId: 1)) }
            func user(_ v: PeerView) -> UserInfoEntry<EntryTestContext> { .init(placement: .init(section: 1, position: card, id: 100, order: 1100, action: nil), content: .info(peerView: .init(view: v), editable: false, updatingPhotoState: nil, stories: nil, savedMuicProfileState: nil, isAgent: false, mutedByDefault: false)) }
            func group(_ v: PeerView) -> GroupInfoEntry<EntryTestContext> { .init(placement: p0, content: .info(editingState: false, updatingPhotoState: nil, mutedByDefault: false, view: .init(view: v, matchesSingleMissingPeer: true))) }
            func channel(_ v: PeerView) -> ChannelInfoEntry<EntryTestContext> { .init(placement: .init(section: 1, position: card, id: 0, order: 1000, action: nil), content: .info(editable: false, updatingPhotoState: nil, stories: nil, mutedByDefault: false, peerView: .init(view: v))) }

            let missing = try peerView(postbox, id)
            XCTAssertTrue(user(missing).isEqual(to: user(missing)) && channel(missing).isEqual(to: channel(missing)))
            XCTAssertFalse(group(missing).isEqual(to: group(missing)) || topic(missing).isEqual(to: topic(missing)))

            try read(postbox.transaction { $0.updatePeersInternal([testUser(id: 7, firstName: "Before")]) { _, u in u } })
            let stored = try peerView(postbox, id)
            XCTAssertFalse(user(missing).isEqual(to: user(stored)))
            XCTAssertTrue(group(stored).isEqual(to: group(missing)) && group(missing).isEqual(to: group(stored)) && group(stored).isEqual(to: group(stored)))
            XCTAssertTrue(topic(stored).isEqual(to: topic(missing)) && topic(missing).isEqual(to: topic(stored)) && topic(stored).isEqual(to: topic(stored)))

            try read(postbox.transaction { $0.updatePeerCachedData(peerIds: [id]) { _, _ in CachedUserData().withUpdatedAbout("About") } })
            let withAbout = try peerView(postbox, id)
            XCTAssertFalse(user(stored).isEqual(to: user(withAbout)))
            XCTAssertTrue(channel(withAbout).isEqual(to: channel(try peerView(postbox, id))))

            try read(postbox.transaction { $0.updateCurrentPeerNotificationSettings([id: TelegramPeerNotificationSettings.defaultSettings]) })
            let withNotif = try peerView(postbox, id)
            XCTAssertFalse(channel(withAbout).isEqual(to: channel(withNotif)))
            XCTAssertTrue(group(withNotif).isEqual(to: group(try peerView(postbox, id))))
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
                    let change = peerInfoManagedChanges(.init(editingName: "", editingDescriptionText: "New"), view: try peerView(postbox, peerId), includesBasicGroups: includesBasic)
                    XCTAssertEqual(change.title, "")
                    XCTAssertNil(change.description)
                }
                try read(postbox.transaction { $0.updatePeerCachedData(peerIds: [peerId]) { _, _ in peerId == groupId ? (CachedGroupData().withUpdatedAbout("Previous") as CachedPeerData) : CachedChannelData().withUpdatedAbout("Previous") } })
                for includesBasic in [true, false] {
                    let view = try peerView(postbox, peerId)
                    let clear = peerInfoManagedChanges(.init(editingName: "Title", editingDescriptionText: ""), view: view, includesBasicGroups: includesBasic)
                    XCTAssertNil(clear.title)
                    if peerId == groupId && !includesBasic {
                        XCTAssertNil(clear.description)
                    } else {
                        XCTAssertEqual(clear.description, "")
                        let rename = peerInfoManagedChanges(.init(editingName: "New", editingDescriptionText: "Previous"), view: view, includesBasicGroups: includesBasic)
                        XCTAssertEqual(rename.title, "New")
                        XCTAssertNil(rename.description)
                    }
                }
            }
        }
    }

    func testPeerEntriesMapToPageSlotsAndWireHeaderEffectsAndNoteField() throws {
        InputDataUIHooks.install(.init(mainWindow: { fatalError() }))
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
                XCTAssertEqual(rowsWithoutAPageSlot(PeerInfoLoomEditEntry.replace(uRows, arguments: uArgs, view: uView)), [], "user \(editing)")

                let gArgs = testGroupArgs(context: context, peerId: supergroup.id, state: PeerInfoManagedState(editingState: editing ? .init(editingName: nil, editingDescriptionText: "Draft") : nil))
                let gView = try peerView(postbox, supergroup.id)
                let gRows = groupInfoEntries(view: gView, arguments: gArgs, mediaTabsData: media, inviteLinksCount: 2, joinRequestsCount: 1,
                                             availableReactions: nil, revenueState: nil, mutedByDefault: false, resolveMainPeer: { v, _ in peerViewMainPeer(v) })
                XCTAssertEqual(rowsWithoutAPageSlot(PeerInfoLoomEditEntry.replace(gRows, arguments: gArgs, view: gView)), [], "group \(editing)")

                let cArgs = testChannelArgs(context: context, peerId: broadcast.id, state: PeerInfoManagedState(editingState: editing ? .init(editingName: nil, editingDescriptionText: "") : nil))
                let cView = try peerView(postbox, broadcast.id)
                let cRows = channelInfoEntries(view: cView, arguments: cArgs, mediaTabsData: media, inviteLinksCount: 2, joinRequestsCount: 3,
                                               availableReactions: .init(hash: 0, reactions: []), stories: nil, revenueState: nil, tonRevenueState: nil, mutedByDefault: false,
                                               resolveMainPeer: { v, _ in peerViewMainPeer(v) })
                XCTAssertEqual(rowsWithoutAPageSlot(PeerInfoLoomEditEntry.replace(cRows, arguments: cArgs, view: cView)), [], "channel \(editing)")
            }
            let broadcastView = try peerView(postbox, broadcast.id)
            let channelArgs = testChannelArgs(context: context, peerId: broadcast.id)
            channelArgs.peer = broadcast
            var translated = 0
            let actions = peerInfoHeaderActions(arguments: channelArgs, peerView: broadcastView, peer: broadcast, threadId: nil, usesProfileLayout: true,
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
                let entry = UserInfoEntry<EntryTestContext>(placement: .init(section: 1, position: .singleItem, id: 105, order: 1105, action: nil, input: ["id": "note", "text": .string(text)]), content: .input)
                let field = try XCTUnwrap(entry.editField)
                XCTAssertEqual(field.id, .note)
                XCTAssertEqual(field.text, text)
                XCTAssertTrue(type(of: entry.item(initialSize: CGSize(width: 380, height: 600), arguments: noteArgs)) == PeerInfoRowItem.self)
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

        func uid(_ n: Int64) -> PeerId { .init(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(n)) }
        let limited = TelegramForbiddenInvitePeer(peer: EnginePeer(testChannel(id: 9, flags: [.isCreator])), canInviteWithPremium: true, premiumRequiredToContact: false)
        let botErr: (PeerId, AddChannelMemberError) = (uid(1), .bot(uid(11)))
        let ignored: (PeerId, AddChannelMemberError) = (uid(2), .botDoesntSupportGroups)
        XCTAssertTrue(peerInfoInvitesToChannel(testChannel(id: 11, broadcast: true)))
        XCTAssertTrue(peerInfoInvitesToChannel(testChannel(id: 22)))
        XCTAssertFalse(peerInfoInvitesToChannel(testUser(id: 23)))
        XCTAssertEqual(peerInfoMemberInviteFailure([]), .none)
        XCTAssertEqual(peerInfoMemberInviteFailure([ignored, (uid(4), .tooMuchBots)]), .none)
        XCTAssertEqual(peerInfoMemberInviteFailure([ignored, botErr, (uid(3), .bot(uid(12)))]), .bot(uid(11)))
        XCTAssertEqual(peerInfoMemberInviteFailure([botErr, (uid(4), .restricted(nil)), ignored, (uid(5), .limitExceeded), (uid(6), .restricted(limited)), (uid(7), .notMutualContact), (uid(8), .tooMuchJoined), (uid(9), .generic), (uid(10), .kicked)]), .privacy(ids: (4 ... 10).map(uid), forbidden: [limited]))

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
        InputDataUIHooks.install(.init(mainWindow: { fatalError() }))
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
                    actions = peerInfoHeaderActions(arguments: args, peerView: view, peer: broadcast, threadId: 42, usesProfileLayout: true, profileBandWidth: 360, colored: false, accent: "#0000ff", mutedByDefault: byDefault, translate: {}, width: 360, theme: theme)
                } else {
                    let args = testChannelArgs(context: context, peerId: broadcast.id)
                    args.peer = broadcast
                    actions = peerInfoHeaderActions(arguments: args, peerView: view, peer: broadcast, threadId: nil, usesProfileLayout: true, profileBandWidth: 360, colored: false, accent: "#0000ff", mutedByDefault: byDefault, translate: {}, width: 360, theme: theme)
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
            if entry is PeerInfoLoomRowsEntry || entry is PeerInfoLoomEditEntry || (entry as? PeerInfoEditRow)?.editField != nil { return nil }
            if let r = entry as? UserInfoEntry<EntryTestContext> { switch r.content { case .info, .section, .media, .botProfileWidget: return nil; default: break } }
            if let r = entry as? ChannelInfoEntry<EntryTestContext> { switch r.content { case .info, .section, .media: return nil; default: break } }
            if let r = entry as? GroupInfoEntry<EntryTestContext> { switch r.content { case .info, .section, .media: return nil; default: break } }
            if let r = entry as? TopicInfoEntry<EntryTestContext> { switch r.content { case .info, .section, .media: return nil; default: break } }
            return "\(type(of: entry)):\(entry.stableId)"
        }
    }

    private func withPostbox(_ body: (Postbox) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) } }
        initializeAccountManagement()
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 7, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        let signal = openPostbox(basePath: root.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption,
                                 timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
        let postbox = try read(signal |> mapToSignal { if case let .postbox(p) = $0 { return .single(p) }; return .complete() })
        try body(postbox)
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
