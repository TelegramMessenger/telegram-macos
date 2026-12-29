#if canImport(AppKit)
import AppKit
#endif
import ColorPalette
import Foundation
import InlineStickerLayer
import LoomCore
import LoomSignalBridge
import LoomTelegram
@testable import InputDataUI
@testable import LoomUI
import SwiftSignalKit
@_spi(Testing) import TelegramCore
import TelegramTheme
import TelegramUtils
import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

private extension LoomPlatformView {
    func descendant<T: LoomPlatformView>(of type: T.Type) -> T? {
        self as? T ?? subviews.lazy.compactMap { $0.descendant(of: type) }.first
    }
}

extension ChatHistoryMediaModeTests {
    private func measuredWidth(_ menu: LoomMenuHost) throws -> CGFloat {
        let document = try XCTUnwrap(LoomMenuDocument.document)
        let entries = LoomAppMenu(menu: menu).entries(menu).map(\.data)
        return LoomMenuLayout.measure(LoomView(document: document, initialState: ["items": .list(entries)]), maxHeight: 600, screenHeight: 900).width
    }

    private func waitUntil(_ description: String, _ done: @escaping () -> Bool) {
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in done() }, object: description as NSString)], timeout: 5)
        XCTAssertTrue(done(), description)
    }

    func testPeerRowsHostTheirNameMarkAsALoomLayer() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let verified = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(116059)), firstName: "Verified", flags: [.isVerified])
        let item = ChatPeerMenuItem(verified, context: context, message: nil) {}
        let mark = try XCTUnwrap(item.rowFields["nameMark"] as? [String: Any])
        let artwork = try XCTUnwrap(mark["layer"] as? LoomMenuLayerAccessory)
        XCTAssertEqual((mark["label"] as? Value)?.text, PremiumStatusControl.accessibilityLabel(verified, left: false))
        XCTAssertTrue((item.rowFields["nameMark"] as? [String: Any])?["layer"] as? LoomMenuLayerAccessory === artwork)
        let own = ChatPeerMenuItem(makeChatTestUser(id: context.peerId, firstName: "Current Peer", flags: [.isVerified]), context: context, message: nil) {}
        XCTAssertNil(own.rowFields["nameMark"])
    }

    func testReadMenuKeepsItsWidthWhileLoadingAndFollowsReplacedMessagesAndRenamedPeers() throws {
        applyMacEnglishStrings()
        let shared = try sharedCardAccount()
        let context = MediaModeTestContext(account: shared.account, accountManager: shared.accountManager)
        context.playbackWindow = UITestBootstrap.window(size: CGSize(width: 400, height: 300))
        let ann = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(91201)), bob = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(91202))
        let chatId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(91200))
        let group = makeChatTestChannel(id: chatId, title: "Group", info: .group(.init(flags: [])), flags: [.isCreator])
        let id = EngineMessage.Id(peerId: group.id, namespace: Namespaces.Message.Cloud, id: 7), like: MessageReaction.Reaction = .builtin("👍")
        func attribute(_ peers: [EnginePeer.Id]) -> ReactionsMessageAttribute {
            .init(canViewList: true, isTags: false, reactions: [.init(value: like, count: Int32(peers.count), chosenOrder: nil)], recentPeers: peers.map {
                .init(value: like, isLarge: false, isUnseen: false, isMy: false, peerId: $0, timestamp: 1_800_000_000)
            }, topPeers: [])
        }
        func store(_ peers: [EngineRawPeer], reactions: [EnginePeer.Id]? = nil) {
            run(context.account.postbox) { transaction in
                transaction.updatePeersInternal(peers, update: { _, updated in updated })
                guard let reactions else { return }
                _ = transaction.addMessages([EngineTestStoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: ann, text: "Message", attributes: [attribute(reactions)], media: [])], location: .UpperHistoryBlock)
            }
        }
        let people = [group, user(ann, name: "Ann"), user(bob, name: "Bob")] as [EngineRawPeer]
        store(people, reactions: [ann, bob])
        let captured = makeChatTestMessage(stableId: 1, id: id, timestamp: 1_800_000_000, flags: [.Incoming], author: people[1], text: "Message", attributes: [attribute([ann, bob])], peers: EngineSimpleDictionary(Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })))
        let interaction = ChatInteraction(chatLocation: .peer(group.id), context: context, mode: .history)

        var item: MessageReadMenuItem? = MessageReadMenuItem(context: context, chatInteraction: interaction, message: captured, availableReactions: nil)
        let menu = LoomMenuHost.menu([try XCTUnwrap(item)])
        XCTAssertNil(item?.documentSubmenu)
        let pending = try measuredWidth(menu)
        waitUntil("Both reactors load") { item?.documentSubmenu?.items.count == 2 }
        XCTAssertEqual(item?.title, "2 Reacted")
        XCTAssertEqual(try measuredWidth(menu), pending, accuracy: 0.5)

        let row = try XCTUnwrap(item?.documentSubmenu?.items.first { $0.title == "Ann" } as? ChatPeerMenuItem)
        store([user(ann, name: "Anna")])
        waitUntil("A renamed reactor shows the new name") { row.title == "Anna" }
        XCTAssertTrue(item?.documentSubmenu?.items.contains { $0 === row } == true)
        waitUntil("The creator may moderate") { row.documentSubmenu != nil }

        var questions: [Value] = [], answers: [(Value) -> Void] = []
        let provider = LoomAsk.presentProvider
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, reply in questions.append(spec); answers.append(reply) }
        defer { LoomAsk.presentProvider = provider }
        let delete = try XCTUnwrap(row.documentSubmenu?.items.first { $0.destructive })
        delete.handler?(); delete.handler?()
        waitUntil("Deleting asks") { !questions.isEmpty }
        delete.handler?()
        run(context.account.postbox) { _ in }
        XCTAssertEqual(questions.count, 1)
        guard case let .record(question)? = questions.first else { return XCTFail("The question has no fields") }
        XCTAssertEqual(question["text"]?.text, "Delete all reactions from Anna on this message, including any paid Stars reactions?")
        answers.first?(LoomAsk.answer(button: "cancel", checked: false))

        store([makeChatTestChannel(id: chatId, title: "Group", info: .group(.init(flags: [])))])
        waitUntil("Losing the right removes the moderation rows") { row.documentSubmenu == nil && row.handler != nil }
        delete.handler?()
        run(context.account.postbox) { _ in }
        XCTAssertEqual(questions.count, 1)

        store([], reactions: [bob])
        waitUntil("The replaced message shows its own reactions") { item?.title == "1 Reacted" }

        weak var dismissed = item
        menu.items = []
        item = nil
        waitUntil("Closing the menu while photos load frees the row") { dismissed == nil }
    }

    func testForwardingToATopicByKeyboardUsesTheRowsThread() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let forum = forumChannel(91210)
        run(context.account.postbox) { transaction in
            transaction.updatePeersInternal([forum], update: { _, updated in updated })
            let loaded = EngineTestStoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
            transaction.setPeerThreadCombinedState(peerId: forum.id, state: EngineCodableEntry(LoadedForumTopicList(validIndexBoundary: loaded)).map { EngineTestStoredPeerThreadCombinedState(data: $0, validIndexBoundary: loaded) })
            for (thread, title) in [(5, "Releases"), (6, "Support")] as [(Int32, String)] {
                _ = transaction.addMessages([EngineTestStoreMessage(id: EngineMessage.Id(peerId: forum.id, namespace: Namespaces.Message.Cloud, id: 20 + thread), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: Int64(thread), timestamp: 1_800_000_000 + thread, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "topic", attributes: [], media: [])], location: .UpperHistoryBlock)
                transaction.setMessageHistoryThreadInfo(peerId: forum.id, threadId: Int64(thread), info: self.stored(self.topicData(title: title, icon: nil, messageId: 20 + thread)))
            }
        }
        var forwarded: [Int64?] = []
        let forward = ChatPeerMenuItem.Forward(perform: { peerId, thread in XCTAssertEqual(peerId, forum.id); forwarded.append(thread) }, allows: { _ in true })
        let item = ChatPeerMenuItem(forum, context: context, selfSaved: true, message: nil, forward: forward) { forwarded.append(nil) }
        let menu = LoomMenuHost.menu([item]), submenu = try XCTUnwrap(item.documentSubmenu)
        XCTAssertTrue(submenu.items.isEmpty)

        let anchor = LoomPlatformView(frame: NSRect(x: 0, y: 0, width: 420, height: 300)), window = UITestBootstrap.window(size: anchor.bounds.size, deferred: false)
        window.show(anchor); window.makeKeyAndOrderFront(nil)
        let previous = LoomAppMenuHooks.context, tokens = LoomSkinHost.tokens
        LoomSkinHost.tokens["menuKeyboardSubmenus"] = 1
        LoomAppMenuHooks.context = { _ in LoomUIContext(theme: .light, localize: { $0 }) }
        defer { LoomMenuPresenter.closeAll(); window.close(); LoomAppMenuHooks.context = previous; LoomSkinHost.tokens = tokens }
        func send(_ code: UInt16, _ characters: String) {
            let event = UITestBootstrap.key(code, [], characters: characters, in: window)
            #if canImport(AppKit)
            if window.windowNumber > 0 { NSApp.sendEvent(event.native()!); return }
            #endif
            window.sendEvent(event)
        }
        #if canImport(AppKit)
        let host = try XCTUnwrap(window as? PointerWindow); host.hostsMenu = true; defer { host.hostsMenu = false }
        #endif
        LoomAppMenu(menu: menu).show(event: window.mouseEvent(.rightMouseDown, at: NSPoint(x: 100, y: 180)), view: anchor)
        XCTAssertTrue(menu.isShown)
        #if canImport(AppKit)
        let content = try XCTUnwrap((LoomAppMenu.activeWindow as? NSWindow)?.contentView?.descendant(of: LoomView.self))
        XCTAssertTrue(content.accessibilityChildren()?.contains { ($0 as? NSAccessibilityElement)?.accessibilityLabel()?.contains("Forum") == true } == true)
        #else
        let content = try XCTUnwrap(window.root.descendant(of: LoomView.self))
        var labels: [String] = []
        content.runtime.root.forEachDescendant { labels.append($0.style.accessibilityLabel) }
        XCTAssertTrue(labels.contains { $0.contains("Forum") }, "\(labels)")
        #endif
        send(125, "\u{f701}")
        send(36, "\r")
        XCTAssertTrue(menu.isShown)
        waitUntil("Topics load once their submenu opens") { submenu.items.count == 2 }
        XCTAssertTrue(item.documentSubmenu === submenu)
        XCTAssertEqual(submenu.items.map(\.title), ["Support", "Releases"])
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        send(126, "\u{f700}")
        send(36, "\r")
        XCTAssertEqual(forwarded, [5])
        XCTAssertFalse(menu.isShown)
    }

    func testLetterPhotosBesideMessagesTakeTheColorsOfANewTheme() throws {
        let previous = theme, group = try resizeConversation(id: 774, title: "Photos"), message = group.message(1, incoming: true, text: "Hi"), images = ChatLoomDrawnChromeAvatars()
        addTeardownBlock { telegramUpdateTheme(previous, animated: false) }
        let name = ChatLoomDrawnChromeAvatars.name(group.friend, message: message)
        images.register([(peer: group.friend, message: message, name: name, frame: .zero)], account: group.interaction.context.account)
        var pictures: [[UInt8]] = [], request: LoomImageRequest?
        for (count, palette) in [dayClassicPalette, nightAccentPalette].enumerated() {
            telegramUpdateTheme(generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: previous.wallpaper, liquidGlass: false), animated: false)
            request = request ?? images.loadImage(name, size: CGSize(width: 36, height: 36), scale: 1) { image, _ in image.map { pictures.append(ChatDecorationProbe.pixels($0)) } }
            waitUntil("a photo in the new colors") { pictures.count > count }
        }
        request?.cancel()
        XCTAssertEqual(Set(pictures).count, 2)
    }

    func testReactedSubmenuShowsOwnProfilePhoto() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let me = user(context.peerId, name: "Den S.")
        run(context.account.postbox) { $0.updatePeersInternal([me], update: { _, updated in updated }) }

        let author = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(116058)), name: "Sender")
        let groupId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(116057))
        let group = makeChatTestGroup(id: groupId, title: "Group", participantCount: 2)
        let reaction: MessageReaction.Reaction = .builtin("👍")
        let timestamp = context.timestamp
        let reactions = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: reaction, count: 2, chosenOrder: 0)], recentPeers: [
            .init(value: reaction, isLarge: false, isUnseen: false, isMy: true, peerId: me.id, timestamp: timestamp),
            .init(value: reaction, isLarge: false, isUnseen: false, isMy: false, peerId: author.id, timestamp: timestamp)
        ], topPeers: [])
        let message = makeChatTestMessage(
            stableId: 1, id: EngineMessage.Id(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: timestamp,
            flags: [.Incoming], author: author, text: "Group message", attributes: [reactions],
            peers: EngineSimpleDictionary([groupId: group, me.id: me, author.id: author])
        )
        let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
        XCTAssertTrue(MessageReadMenuItem.canViewReadStats(message: message, chatInteraction: interaction, appConfig: context.appConfiguration))

        let item = MessageReadMenuItem(context: context, chatInteraction: interaction, message: message, availableReactions: nil)
        _ = item.rowFields
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in item.documentSubmenu?.items.count == 2 }, object: nil)
        wait(for: [loaded], timeout: 5)

        XCTAssertEqual(item.title, "2 Reacted")
        let own = try XCTUnwrap(item.documentSubmenu?.items.first { $0.title == "Den S." })
        guard case let .record(drawable)? = own.rowFields["drawable"] as? Value else { return XCTFail("The signed-in reactor has no photo") }
        XCTAssertEqual(drawable["avatar"]?.text, "\(LoomPeerAvatars.name(me.id)):letters:6.5")
    }
}
