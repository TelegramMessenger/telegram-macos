import AppKit
@testable import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit
import XCTest
@testable import ChatUI

private final class GroupDeletionTestContext: MediaModeTestContext, LoomUIContextProviding {
    private lazy var memberContexts = PeerChannelMemberCategoriesContextsManager(engine, account: account)
    override var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { memberContexts }

    let loomUI: LoomUIEnvironment

    init(_ context: MediaModeTestContext, environment: LoomUIEnvironment) {
        self.loomUI = environment
        super.init(account: context.account, accountManager: context.accountManager)
    }
}

extension ChatHistoryMediaModeTests {
    private static let deletionModalCloseImage: NSImage = {
        let image = TestImages.named("Icon_Pip_Close")
        _ = image.setName("Icon_Pip_Close")
        return image
    }()

    func testSupergroupAdminCanDeleteIncomingMessagesWhileAdminRosterIsLoading() throws {
        let group = TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(810)),
            accessHash: .personal(1), title: "Group", username: nil, photo: [], creationDate: 0, version: 0,
            participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil,
            adminRights: .init(rights: [.canDeleteMessages]), bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
        try checkGroupMessageDeletion(group, screen: "chat.delete_group_messages")
    }

    func testBasicGroupAdminCanDeleteIncomingMessagesForEveryone() throws {
        let group = TelegramGroup(
            id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(811)),
            title: "Group", photo: [], participantCount: 3, role: .admin(.init(rights: [.canDeleteMessages]), rank: nil),
            membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0
        )
        try checkGroupMessageDeletion(group, screen: "alerts.modal")
    }

    private func checkGroupMessageDeletion(_ group: Peer, screen: String) throws {
        let previousPanels = ChatPanelsHooks.isInstalled ? ChatPanelsHooks.shared : nil
        let previousInput = InputDataUIHooks.current
        let previousInterface = ChatInterfaceHooks.isInstalled ? ChatInterfaceHooks.shared : nil
        addTeardownBlock {
            if let previousPanels { ChatPanelsHooks.install(previousPanels) }
            if let previousInput { InputDataUIHooks.install(previousInput) }
            if let previousInterface { ChatInterfaceHooks.install(previousInterface) }
        }

        UITestBootstrap.install()
        _ = Self.deletionModalCloseImage
        ChatPanelsHooks.install(.placeholder)
        ChatLoomScreens.register()
        if !ChatInterfaceHooks.isInstalled {
            ChatInterfaceHooks.install(.init(executeUrl: { _, _ in }, executeConfirmedUrl: { _, _ in }, makeNewPollController: { _, _ in nil }, makeTopicIconFile: { _, _, _ in fatalError() }, peerIsForum: { _ in false }))
        }

        let environment = LoomUIEnvironment {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = LoomTelegramLibraries.registry()
            context.libraries.implementAction("ui.done") { args, call in
                guard let view = call.origin as? NSView else { return }
                LoomScreenController.owner(of: view)?.finish(args.first ?? .null)
            }
            return context
        }
        let context = GroupDeletionTestContext(try sharedCardAccount(), environment: environment)
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 500, height: 500), styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        context.playbackWindow = window
        InputDataUIHooks.install(.init(checkSendingAbility: { _ in true }, mainWindow: { window }, detectExternalURL: { _ in nil }, loomEnvironment: { _ in environment }))
        defer {
            closeAllModals(window: window)
            window.close()
        }

        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(812)), name: "Member")
        let ids = (1...3).map { MessageId(peerId: group.id, namespace: Namespaces.Message.Cloud, id: $0) }
        let saved = expectation(description: "Store incoming messages")
        let seed = context.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([group, author], update: { _, peer in peer })
            _ = transaction.addMessages(ids.map { id in
                StoreMessage(id: .Id(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                             timestamp: context.timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                             forwardInfo: nil, authorId: author.id, text: "Incoming message", attributes: [], media: [])
            }, location: .Random)
        }.start(completed: { saved.fulfill() })
        wait(for: [saved], timeout: 5)
        seed.dispose()

        let location = ChatLocation.peer(group.id)
        let controller = ChatController(context: context, chatLocation: location)
        let interaction = controller.chatInteraction
        interaction.update { $0.updatedPeer { _ in group } }
        controller.installDeletionActions(chatLocation: { location })
        var adminRosterReady = false
        let adminRoster = (group as? TelegramChannel).map { channel in
            context.peerChannelMemberCategoriesContextsManager.admins(peerId: channel.id) { state in
                if case .ready = state.loadingState { adminRosterReady = true }
            }.0
        }
        defer { adminRoster?.dispose() }

        for (index, messageIds) in [[ids[0]], Array(ids.dropFirst())].enumerated() {
            if index == 0 {
                interaction.deleteMessages(messageIds, nil)
            } else {
                interaction.update { $0.withSelectedMessages(messageIds) }
                interaction.deleteSelectedMessages()
            }
            let modal = try waitForDeletionModal(screen, window: window)
            if group is TelegramChannel {
                XCTAssertFalse(adminRosterReady)
                XCTAssertEqual(modal.screen.loomView?.runtime.value(of: "deleteSelected"), .bool(true))
            }
            modal.handlePrimary()

            let queued = expectation(description: "Delete selected messages for everyone")
            let check = (context.account.postbox.mergedOperationLogView(tag: OperationLogTags.CloudChatRemoveMessages, limit: 20)
            |> filter { view in
                view.entries.contains { entry in
                    guard let operation = entry.contents as? CloudChatRemoveMessagesOperation else { return false }
                    return Set(operation.messageIds) == Set(messageIds) && operation.type == .forEveryone
                }
            }
            |> take(1)).start(next: { _ in queued.fulfill() })
            wait(for: [queued], timeout: 5)
            check.dispose()
            XCTAssertNil(interaction.presentation.selectionState)
        }
    }

    private func waitForDeletionModal(_ id: String, window: Window) throws -> LoomModalController {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if let modal = activeModalControllers(for: window).compactMap({ $0 as? LoomModalController }).last,
               modal.screen.screenId == id, modal.screen.loomView != nil {
                return modal
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return try XCTUnwrap(nil, "Expected \(id) to open")
    }
}
