import AppKit
import PlatformServices
import LottiePlayer
import InputView
import ChatCore; import ChatHistoryModel; import ChatModeTypes
@testable import InlineStickerLayer; @testable import InlineStickers
import InputDataUI
import LoomCore; @testable import LoomUI
import TelegramCore; import TelegramTheme; import TelegramUtils
import LoomAppKit; import FoundationUtils
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testCustomReactionKeepsItsFramesThroughFlightAndLateDelivery() throws {
        let previous = FrameSource.shared
        LottieRemoteHooks.install()
        defer { FrameSource.install(previous) }
        installImageDecodeFixture()
        applyMacEnglishStrings()
        let chat = try resizeConversation(id: 467, title: "Group"), context = chat.interaction.context
        context.reactions.installAvailable(testAvailableReactions())
        let frame = CGRect(x: 0, y: 0, width: 460, height: 240), window = UITestBootstrap.window(size: frame.size, deferred: false)
        defer { window.contentView = nil; window.close() }
        let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame, bubbleShape: .direct))
        window.contentView = list.view
        let id: Int64 = 9823010, value = MessageReaction.Reaction.custom(id)
        let file = localTestFile(id, mime: "image/webp", attributes: [.CustomEmoji(isPremium: false, isSingleColor: false, alt: "✅", packReference: nil)])
        let attrs = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: value, count: 1, chosenOrder: 0)], recentPeers: [.init(value: value, isLarge: false, isUnseen: false, isMy: true, peerId: chat.me.id, timestamp: nil)], topPeers: [])
        let message = makeChatTestMessage(stableId: 1, id: chat.message(1, incoming: false).id, timestamp: 1_800_000_030, flags: [], author: chat.me, text: "Test", attributes: [attrs], peers: chat.peers, associatedMedia: [EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id): file])
        let row = try XCTUnwrap(prepareRows([bubbleTestEntry(message)], interaction: chat.interaction, width: frame.width).first as? ChatCompactTextItem)
        list.set(newestFirst: [row], animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
        list.view.updateNow()
        list.view.rustPage?.flushPendingSync()
        let key = list.key(for: row)
        func registered() throws -> String {
            guard case let .record(data) = list.drawnRows.registration(for: key)?.value, case let .record(chip) = data["reactions"]?.asList?.first else { XCTFail("Missing reaction"); return "" }
            let name = try XCTUnwrap(chip["emoji"]?.asString)
            XCTAssertEqual(chip["avatars"]?.asList?.count, 1)
            XCTAssertEqual(chip["selected"], .bool(true))
            XCTAssertEqual(list.realizedRowPart(key: key, id: ChatLoomDrawnReactions.iconID(value))?.style.image, name)
            return try XCTUnwrap(name.split(separator: ":").dropFirst().first.map(String.init))
        }
        let media = try registered(), (icon, picture) = try XCTUnwrap(list.drawnReactionIcon(for: row, value: value))
        XCTAssertNotNil(picture())
        let element = try XCTUnwrap(list.realizedRowPart(key: key, id: ChatLoomDrawnReactions.iconID(value)))
        let layers = try XCTUnwrap(list.view.captureLayers(of: element))
        func concealed() -> Bool { layers.contains { layer in (layer.animationKeys() ?? []).contains { (layer.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath == "opacity" } } }
        let flight = ChatReactionIconHandoff(hide: { icon.hide(for: ChatDrawnReactionFlight.iconSafety) }, show: { icon.show() })
        flight.contentDidDraw()
        XCTAssertTrue(concealed())
        XCTAssertEqual(try registered(), media)
        flight.finish()
        XCTAssertFalse(concealed())
        XCTAssertEqual(try registered(), media)
        let delivered = expectation(description: "reaction pixels")
        let bytes = try XCTUnwrap(Data(base64Encoded: "UklGRjYAAABXRUJQVlA4TCkAAAAvAkAAEC8gEEjaH3qN+RcQFPk/moCg6LrlAvilbCkIBMgQLZZE9D9yAAA="))
        context.engine.resources.storeResourceData(id: EngineMediaResource(file.resource).id, data: bytes, synchronous: true)
        let request = try XCTUnwrap(EmojiFrames.firstFrame(key: media, width: 3, height: 2) { image in
            XCTAssertEqual(image?.width, 3)
            delivered.fulfill()
        })
        withExtendedLifetime(request) { wait(for: [delivered], timeout: 5) }
        XCTAssertEqual(try registered(), media)
    }

    func testASentMessageLandsWithoutAFade() throws {
        let context = try sharedCardAccount(), peer = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Peer"), me = user(context.peerId, name: "Me")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history), frame = CGRect(x: 0, y: 0, width: 460, height: 160)
        func sendRow(_ ns: Int32, _ id: Int32, _ flags: EngineMessage.Flags, _ read: Bool, edited: Bool = false) throws -> ChatCompactTextItem {
            let ts: Int32 = edited ? 1_800_000_060 : 1_800_000_000
            let m = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peer.id, namespace: ns, id: id), timestamp: ts, flags: flags, author: me, text: "test", attributes: edited ? [EditedMessageAttribute(date: ts, isHidden: false)] : [], peers: EngineSimpleDictionary([peer.id: peer, me.id: me]))
            return try XCTUnwrap(prepareRows([.MessageEntry(m, m.index, read, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: interaction).first as? ChatCompactTextItem)
        }
        let pending = try sendRow(Namespaces.Message.Local, 1, [.Unsent], false), confirmed = try sendRow(Namespaces.Message.Cloud, 2, [], true), updated = try sendRow(Namespaces.Message.Cloud, 2, [], true, edited: true)
        let flightList = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame, bubbleShape: .direct))
        flightList.set(newestFirst: [pending], animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
        let fKey = flightList.key(for: pending); flightList.set(newestFirst: [confirmed], animated: false)
        func flightLayers() throws -> [CALayer] {
            _ = try XCTUnwrap(flightList.realizedRowElement(key: fKey))
            guard case let .record(rec)? = flightList.drawnRows.registration(for: fKey)?.value else { return [] }
            let sent = try XCTUnwrap(rec["state"]?.asString), read = try XCTUnwrap(rec["read"]?.asString)
            return try ["body", sent, read].map { name in
                let part = try XCTUnwrap(flightList.realizedRowPart(key: fKey, last: true) { part in
                    if name != "body" { return part.style.image == name }
                    guard case let .record(span)? = part.style.spans.asList?.first else { return false }
                    return span["text"]?.asString == "test"
                }, name)
                return try XCTUnwrap(flightList.view.attachmentLayer(for: part), name)
            }
        }
        let landed = try flightLayers()
        flightList.set(newestFirst: [updated], animated: false, morphing: [updated.stableId])
        let refreshed = try flightLayers()
        XCTAssertTrue(zip(landed, refreshed).allSatisfy { $0 === $1 })
        for layer in landed + refreshed {
            XCTAssertTrue(layer.opacity == 1 && layer.animation(forKey: kCATransition) == nil && !(layer.animationKeys() ?? []).contains { (layer.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath == "opacity" })
        }
    }

    func testAnInlineStickerStartsAtItsPlace() throws {
        let context = try sharedCardAccount(), sFrame = CGRect(x: 42, y: 18, width: 16, height: 16)
        let eWin = UITestBootstrap.window(size: NSSize(width: 200, height: 100), deferred: false)
        let eView = NSView(frame: NSRect(origin: .zero, size: eWin.frame.size)); eView.wantsLayer = true; eWin.contentView = eView
        let renderer = offscreenRenderer(for: eWin); defer { withExtendedLifetime(renderer) { eWin.close() } }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: nil, emoji: .init(fileId: 1, file: nil, emoji: ""), size: sFrame.size, playPolicy: .playCount(2), checkStatus: true)
        sticker.frame = sFrame; try XCTUnwrap(eView.layer).addSublayer(sticker)
        CATransaction.commit(); CATransaction.flush()
        XCTAssertEqual(try XCTUnwrap(sticker.presentation()).frame, sFrame); XCTAssertNil(sticker.animation(forKey: "position"))
    }

    func testVisibleHistoryBubblesSurviveRustUpdates() throws {
        let old = LoomRustPage.isOn, previous = ProcessInfo.processInfo.environment["TG_RUST_UI"]
        setenv("TG_RUST_UI", "1", 1); LoomRustPage.isOn = true
        defer { LoomRustPage.isOn = old; if let previous { setenv("TG_RUST_UI", previous, 1) } else { unsetenv("TG_RUST_UI") } }
        applyMacEnglishStrings()
        let frame = CGRect(x: 0, y: 0, width: 460, height: 420), window = UITestBootstrap.window(size: frame.size, deferred: false)
        defer { window.contentView = nil; window.close() }
        let chats = try [11, 21].map { id in
            let group = try resizeConversation(id: Int64(id), title: "Group")
            let environment = LoomUIEnvironment { LoomUIContext(theme: id == 11 ? .light : .dark, localize: { $0 }) }
            let list = try XCTUnwrap(ChatLoomHistoryList(context: group.interaction.context, environment: environment, frame: frame, bubbleShape: .direct))
            func item(_ n: Int32, _ edit: Int, _ reaction: Bool) throws -> ChatCompactTextItem {
                let message = group.message(n, incoming: true, text: "Row \(n) \(edit)", attributes: reaction ? [resizeReactions()] : [])
                return try XCTUnwrap(self.prepareRows([bubbleTestEntry(message)], interaction: group.interaction, width: list.view.bounds.width).first as? ChatCompactTextItem)
            }
            return (list, item)
        }
        let start = Date().timeIntervalSince1970
        var seed: UInt64 = 0xdec27, chat = 0
        func next(_ limit: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1; return Int(seed >> 32) % limit }
        var histories = try chats.map { _, item in try (1 ... 60).reversed().map { try item(Int32($0), 0, false) } }
        for step in 0 ... 150 {
            let action = step == 0 ? -1 : next(11)
            if action == 9 { chat = 1 - chat }
            let (list, item) = chats[chat], view = list.view
            if window.contentView !== view { window.contentView = view }
            var rows = histories[chat], inserted = Set<AnyHashable>()
            let index = rows.indices.first { list.realizedRowRect(key: list.key(for: rows[$0]))?.intersects(view.bounds) == true } ?? next(rows.count)
            switch action {
            case 0, 1, 2, 8:
                let scroll = try XCTUnwrap(list.scrollElement)
                let delta = [step == 1 ? -200 : -150, 170, next(2) == 0 ? 305 : -305][min(action, 2)]
                for _ in 0 ..< (action == 2 ? 5 : 1) { view.scrollByUser(scroll, by: CGFloat(delta)) }
            case 3, 4:
                let added = try item(Int32(10_000 + step), 0, false)
                rows.insert(added, at: action == 3 ? 0 : rows.count); inserted.insert(added.stableId)
            case 5, 6: rows[index] = try item(try XCTUnwrap(rows[index].message).id.id, step, action == 6)
            case 7: rows.remove(at: index)
            case 10: let moved = rows.remove(at: index); rows.insert(moved, at: next(rows.count))
            default: break
            }
            if action == 8 { window.setContentSize(CGSize(width: 350 + next(200), height: 350 + next(200))) }
            histories[chat] = rows
            list.set(newestFirst: rows, animated: step > 0, drawnWidth: .init(points: view.bounds.width, epoch: Int(view.bounds.width), isSettled: true), inserted: inserted)
            view.updateNow()
            let page = try XCTUnwrap(view.rustPage)
            page.flushPendingSync()
            page.clock = { start + Double(step + 1) }; page.sync(.motion); page.flushPendingSync()
            XCTAssertTrue(page.isLive)
            let scroll = try XCTUnwrap(list.scrollElement)
            var y = max(0, view.bounds.height - rows.reduce(0) { $0 + ChatLoomHistoryList.height($1) }) - scroll.scrollPosition, checked = 0
            for row in rows.reversed() {
                let key = list.key(for: row), height = ChatLoomHistoryList.height(row)
                defer { y += height }
                guard y >= 0 && y + height <= view.bounds.height else { continue }
                let tag = "step \(step) action \(action) key \(key) y \(y)"
                let element = try XCTUnwrap(list.realizedRowElement(key: key), tag)
                let layers = page.layers(of: [element])[ObjectIdentifier(element)] ?? []
                func painted(_ layer: CALayer) -> Bool {
                    guard !layer.isHidden, layer.opacity > 0.01 else { return false }
                    if layer.contents != nil, let root = view.layer, (y ... y + height).contains(layer.convert(layer.bounds, to: root).midY) { return true }
                    return layer.sublayers?.contains(where: painted) == true
                }
                guard layers.contains(where: painted) else { return XCTFail("\(tag) layers=\(layers.count) frame=\(view.rect(of: element)) registered=\(list.drawnRows.registration(for: key) != nil)") }
                checked += 1
            }
            XCTAssertGreaterThan(checked, 0)
        }
    }

    func testHistoryWindowPointer() throws {
        applyMacEnglishStrings()
        for width: CGFloat in [460, 540] { try historyPointer(width) }
    }

    private func historyPointer(_ width: CGFloat) throws {
        let base = try sharedCardAccount(), chat = try resizeConversation(id: 1862, title: "History")
        let context = LoomMediaTestContext(account: base.account, accountManager: base.accountManager)
        let interaction = ChatInteraction(chatLocation: .peer(chat.groupId), context: context, mode: .history), size = CGSize(width: width, height: 1500)
        interaction.update { $0.updatingHeader { $0.peer = chat.peers[chat.groupId] } }
        let window = UITestBootstrap.pointerWindow(size: size), model = ChatLoomHistoryModel(frame: CGRect(origin: .zero, size: size))
        let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, bubbleShape: .direct))
        context.playbackWindow = window
        context.reactions.installAvailable(testAvailableReactions())
        let forwardObject = ChatHistoryUIHooks.makeForwardMessagesObject
        defer { ChatHistoryUIHooks.makeForwardMessagesObject = forwardObject }
        installChatHistoryTestHooks(forwardObject: { NoForward() })
        window.makeKeyAndOrderFront(nil)
        window.resize(to: size)
        window.acceptsMouseMovedEvents = true
        window.mount(model.container)
        let list = host.list, view = list.view, pins = try host.pinsInScene(), selection = ChatSelectText(source: host)
        host.pins.photos.isEnabled = true
        selection.initializeHandlers(for: window, chatInteraction: interaction)
        defer { selection.removeHandlers(for: window); selectManager.removeAll(); context.playbackWindow = nil; window.close() }
        var actions: [String] = []
        interaction.openInfo = { peer, _, _, _ in actions.append("peer \(peer == chat.friend.id)") }
        interaction.requestMessageActionCallback = { id, _, _ in actions.append("markup \(id.id)") }
        interaction.focusMessageId = { _, target, _ in actions.append("reply \(target.messageId.id)") }
        interaction.setupReplyMessage = { message, _ in actions.append("double \(message?.id.id ?? 0)") }
        let group = EngineMessage.GroupInfo(stableId: 902)
        let video = localTestFile(904, mime: "video/mp4", attributes: [.Video(duration: 5, size: PixelDimensions(width: 480, height: 300), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let file = localTestFile(905, mime: "application/pdf", attributes: [.FileName(fileName: "Notes.pdf")])
        let voice = localTestFile(906, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
        for id: Int64 in 901...904 { context.account.postbox.mediaBox.storeResourceData(LocalFileMediaResource(fileId: id).id, data: Data([0]), synchronous: true) }
        let original = chat.message(901, incoming: true, media: [localTestPhoto(901)])
        let album = [902, 903].map { bubbleTestEntry(chat.message(Int32($0), incoming: true, media: [localTestPhoto(Int64($0))], groupInfo: group)) }
        let link = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0..<4, type: .TextUrl(url: "https://example.org"))])
        let reply = ReplyMessageAttribute(messageId: original.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        let channel = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(887)), title: "News", info: .broadcast(.init(flags: [])))
        let forward = EngineMessage.ForwardInfo(author: channel, source: channel, sourceMessageId: nil, date: original.timestamp, authorSignature: nil, psaType: nil, flags: [])
        let text = chat.message(907, incoming: true, text: "Link and selectable words", attributes: [link, reply, resizeReactions(), resizeMarkup(actionTitle: "Details", inline: true)], forward: forward, associatedMessages: EngineSimpleDictionary([original.id: original]))
        let entries: [ChatHistoryEntry] = [bubbleTestEntry(original), .groupedPhotos(album, groupInfo: group), bubbleTestEntry(chat.message(904, incoming: true, media: [video])), bubbleTestEntry(chat.message(905, incoming: true, media: [file])), bubbleTestEntry(chat.message(906, incoming: true, media: [voice])), bubbleTestEntry(text)]
        func filler(_ id: Int32) -> ChatHistoryEntry { bubbleTestEntry(chat.message(id, incoming: false, text: "Message \(id)")) }
        let rows = prepareRows([.DateEntry(original.index, .bubble, theme, .init())] + (851...900).map(filler) + entries + [filler(908), filler(909)], interaction: interaction)
        for row in rows { _ = row.makeSize(size.width) }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: Array(rows.enumerated()), updated: [], state: .down(false)))
        let media = rows.compactMap { $0 as? ChatCompactMediaItem }
        for item in media { for i in item.messages.indices { item.visualCell(i).parameters.showMedia = { actions.append("media \($0.id.id)") } } }
        let emit = view.onEmit, pinEmit = pins.onEmit, missing = LoomScreenConfiguration.missingScreen, menu = LoomAppMenuHooks.customPresenter
        defer { LoomScreenConfiguration.missingScreen = missing; LoomAppMenuHooks.customPresenter = menu }
        let oldBinding = LoomScreenConfiguration.missingLibrary
        defer { LoomScreenConfiguration.missingLibrary = oldBinding }
        LoomScreenConfiguration.missingLibrary = { message in
            XCTAssertEqual(message, "share.modal is bound to FeatureScreensUI.ShareHost, which is not a LoomBoundLibrary")
            actions.append(String(message.prefix { !$0.isWhitespace }))
        }
        LoomScreenConfiguration.missingScreen = { actions.append($0) }
        let item = try XCTUnwrap(rows.first { ($0 as? ChatCompactTextItem)?.message?.id == text.id }), messageKey = list.key(for: item)
        let dateKey = String(list.key(for: try XCTUnwrap(rows.first { $0 is ChatLoomHistoryDateItem })))
        pins.onEmit = { name, args in
            if name == "openDate" { actions.append("date \(args.first?.asString ?? "")"); return }
            if name == "openAuthor" { actions.append("avatar") }
            pinEmit?(name, args)
        }
        view.onEmit = { name, args in
            if name == "chatAudio" { actions.append("audio \(args.first?.asString ?? "") \(args.last?.asString ?? "")") }
            else if name == "drawnReaction" { actions.append(args == [.int(messageKey), .string("builtin.👍"), .string("tap")] ? "reaction" : "wrong reaction") }
            else { emit?(name, args) }
        }
        func settle() {
            view.updateNow(); pins.updateNow(); window.showChanges()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
            view.rustPage?.flushPendingSync(); pins.rustPage?.flushPendingSync()
        }
        settle()
        let scroll = try XCTUnwrap(list.scrollElement)
        for stage in ["initial", "scroll", "older", "resync"] {
            XCTAssertTrue(window.makeFirstResponder(view))
            if stage == "scroll" {
                let before = view.visualScrollOffset(of: scroll)
                view.scrollByUser(scroll, by: -45)
                settle()
                XCTAssertNotEqual(view.visualScrollOffset(of: scroll), before)
            }
            if stage == "older" {
                let count = model.count, older = prepareRows((821...850).map(filler), interaction: interaction)
                model.merge(with: ChatHistoryTransition(deleted: [], inserted: older.enumerated().map { (model.count + $0.offset, $0.element) }, updated: []))
                XCTAssertEqual(model.count, count + 30)
            }
            settle()
            if stage == "resync" { view.rustPage?.sync(.update); settle() }
            let tag = "width=\(width) \(stage)"
            XCTAssertTrue(view.rustPage?.isLive == true, tag)
            XCTAssertTrue(view.rustDeferredLayout, tag)
            let measures = view.layoutMeasures
            func send(_ kind: PlatformEventKind, _ point: CGPoint, _ name: String, clicks: Int = 1) {
                window.mouse(kind, at: view.convert(point, to: nil), clicks: clicks)
                XCTAssertTrue(view.rustDeferredLayout && pins.rustDeferredLayout && view.layoutMeasures == measures, "\(tag) \(name) \(kind)")
            }
            func click(_ frame: CGRect, _ expected: String, clicks: Int = 1) {
                let point = CGPoint(x: frame.midX, y: frame.midY)
                XCTAssertTrue(view.bounds.contains(point), "\(tag) \(expected) \(frame)")
                actions.removeAll()
                for kind in [PlatformEventKind.mouseMoved, .mouseDown, .mouseUp] { send(kind, point, expected, clicks: clicks) }
                XCTAssertEqual(actions, expected == "avatar" ? ["avatar", "peer true"] : [expected], "\(tag) \(expected)")
            }
            XCTAssertEqual(media.count, 3)
            for item in media.reversed() {
                let target = try XCTUnwrap(list.drawnTarget(for: item), tag)
                for i in item.messages.indices {
                    let cell = item.visualCell(i)
                    click(target.rootRect(cell.frame), "media \(cell.message.id.id)")
                }
            }
            func button(_ key: Int, _ accepts: (Element) -> Bool) throws -> CGRect {
                let part = list.realizedRowPart(key: key) { $0.style.onTap != nil && accepts($0) }
                return view.rect(of: try XCTUnwrap(part, "\(tag) button \(key)"))
            }
            let files = rows.compactMap { $0 as? ChatCompactAttachmentItem }
            XCTAssertEqual(files.count, 2)
            for row in files { click(try button(list.key(for: row)) { $0.kind != .text && !$0.style.id.hasPrefix("document.") }, "audio \(list.key(for: row)) button") }
            let target = try XCTUnwrap(list.drawnTarget(for: item), tag)
            func region(_ kind: ChatLoomTextBubble.Region) throws -> CGRect { target.rootRect(try XCTUnwrap(target.regions.last { $0.region == kind }, "\(tag) \(kind)").frame) }
            click(try region(.reply), "reply 901")
            let name = try region(.senderName)
            let author = try XCTUnwrap(target.text(at: target.local(CGPoint(x: name.midX, y: name.midY))))
            author.layout.interactions.processURL = {
                if case let .peerInfo(_, peer, action, open, _, callback)? = $0 as? inAppLink { callback(peer, open, nil, action) }
            }
            click(name, "peer true")
            click(target.rootRect(try XCTUnwrap(target.anchors.first { $0.id == "markup:0:1" }).frame), "markup 907")
            click(try button(target.key) { $0.style.id.hasPrefix("reaction-") }, "reaction")
            let body = try XCTUnwrap(target.body), line = target.rootRect(body.frame)
            let link = try XCTUnwrap(body.link(at: CGPoint(x: 1, y: body.frame.height / 2)))
            let linkRect = target.rootRect(body.outer(link.3))
            body.layout.interactions.processURL = { _ in actions.append("link") }
            let cursor = view.pointerCursor
            var pointing = false
            view.pointerCursor = { point in let result = cursor?(point); pointing = result == .pointingHand; return result }
            click(linkRect, "link")
            view.pointerCursor = cursor
            XCTAssertTrue(pointing, "link cursor " + tag)
            XCTAssertEqual(view.value(of: "chromeHover")?.asInt, target.key, tag)
            settle()
            let refreshed = try XCTUnwrap(list.drawnTarget(for: item))
            click(refreshed.rootRect(try XCTUnwrap(refreshed.regions.last { $0.region == .share }, tag).frame), "share.modal")
            let photos = pins.value(of: "senderPhotos")?.asList ?? []
            let photo = try XCTUnwrap(photos.compactMap { value -> String? in
                guard case let .record(row) = value, row["last"]?.asInt == target.key else { return nil }
                return row["id"]?.asString
            }.first, tag)
            click(try XCTUnwrap(pins.pageRect(id: "photo:" + photo), tag), "avatar")
            if let near = pins.pageRect(id: "near:" + dateKey) {
                send(.mouseMoved, CGPoint(x: near.midX, y: near.midY), "date")
                settle()
            }
            click(try XCTUnwrap(pins.pageRect(id: "date:" + dateKey), "date " + tag), "date " + dateKey)
            let beside = CGRect(x: target.row.maxX - 20, y: line.midY, width: 1, height: 1)
            click(beside, "double 907", clicks: 2)
            actions.removeAll()
            let shown = expectation(description: "link menu " + tag)
            LoomAppMenuHooks.customPresenter = { _, _ in actions.append("menu"); shown.fulfill(); return true }
            send(.rightMouseDown, CGPoint(x: linkRect.midX, y: linkRect.midY), "menu")
            wait(for: [shown], timeout: 3)
            XCTAssertEqual(actions, ["menu"], tag)
            XCTAssertEqual(body.layout.selectedRange.range, link.2, tag)
            let start = CGPoint(x: linkRect.maxX + 6, y: line.midY), end = CGPoint(x: line.maxX - 4, y: line.midY)
            send(.mouseDown, start, "drag")
            send(.mouseDragged, end, "drag")
            send(.mouseUp, end, "drag")
            XCTAssertGreaterThan(body.layout.selectedRange.range.length, link.2.length, tag)
            selectManager.removeAll()
        }
    }
}
