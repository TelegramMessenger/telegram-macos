import HostedRows
import InputDataUI
import ChatModeTypes; import TelegramContext; import TelegramCore
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func actionPhoto() -> TelegramMediaImage {
        TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 9_820_001),
                           representations: [.init(dimensions: PixelDimensions(width: 640, height: 640), resource: LocalFileMediaResource(fileId: 9_820_001), progressiveSizes: [], immediateThumbnailData: nil)],
                           immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func makeActionItem(_ action: TelegramMediaActionType, incoming: Bool, bubble: Bool = true, from id: Int64 = 2, attributes: [EngineMessage.Attribute] = [], timestamp: Int32 = 1_800_000_000, in context: MediaModeTestContext) -> ChatCompactActionCardItem? {
        let peer = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), name: "Alice")
        let author: EngineRawPeer = incoming ? peer : user(context.peerId, name: "Me")
        var peers: [EnginePeer.Id: EngineRawPeer] = [peer.id: peer]; peers[author.id] = author
        let msg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: timestamp,
                                      flags: incoming ? [.Incoming] : [], author: author, attributes: attributes, media: [TelegramMediaAction(action: action)],
                                      peers: EngineSimpleDictionary(peers))
        let entry = ChatHistoryEntry.MessageEntry(msg, msg.index, true, bubble ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let item = ChatCompactActionCardItem.makeAction(CGSize(width: 460, height: 0), entry: entry, interaction: ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history), presentation: theme)
        _ = item?.makeSize(460, oldWidth: 0)
        return item
    }

    func testActionCardsSuggestedPhotoWallpaperGiftThemePhotoUpdateAndCommunity() throws {
        applyMacEnglishStrings()
        try withContext { context in
            let photo = actionPhoto()
            for (incoming, bubble) in [(true, true), (false, false)] {
                let photoItem = try XCTUnwrap(makeActionItem(.suggestedProfilePhoto(image: photo), incoming: incoming, bubble: bubble, in: context))
                XCTAssertNil(photoItem.pill)
                let photoCard = try XCTUnwrap(photoItem.drawnCard(width: 460))
                XCTAssertEqual(photoCard.kind, .suggestPhoto)
                XCTAssertEqual(photoItem.cardFrame(rowWidth: 460).size, CGSize(width: 200, height: photoItem.cardHeight))
                XCTAssertEqual(photoItem.buttonTitles["open"], "View Photo")
                XCTAssertNotNil(photoCard.regions.first { $0.name == ChatCompactActionCardItem.openRegion })

                let wpItem = try XCTUnwrap(makeActionItem(.setChatWallpaper(wallpaper: .color(0x336699), forBoth: false), incoming: incoming, bubble: bubble, in: context))
                let wpDrawn = try XCTUnwrap(wpItem.drawnCard(width: 460))
            XCTAssertTrue(wpItem.pill != nil && wpItem.cardHeight == 160 && wpDrawn.kind == .wallpaper)
                XCTAssertEqual(wpItem.buttonTitles["open"], incoming ? "View Wallpaper" : "Update Wallpaper")
            }

            let peer = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Alice")
            let updMsg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000,
                                             flags: [.Incoming], author: peer, media: [TelegramMediaAction(action: .photoUpdated(image: photo))], peers: EngineSimpleDictionary([peer.id: peer]))
            let updItem = try XCTUnwrap(ChatCompactPhotoUpdateItem.makePhotoUpdate(CGSize(width: 460, height: 0), entry: bubbleTestEntry(updMsg), interaction: ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history), presentation: theme))
            _ = updItem.makeSize(460, oldWidth: 0)
            let updCard = try XCTUnwrap(updItem.drawnCard(width: 460))
            let updLayers = updCard.groups.flatMap(\.layers)
            XCTAssertEqual(updCard.kind, .photoUpdate)
            XCTAssertTrue(updLayers.contains { if case let .imageSource(n, f) = $0 { return n.contains("photoupdate") && f.size == CGSize(width: 200, height: 200) }; return false })
            XCTAssertFalse(updLayers.contains { if case .fill = $0 { return true }; return false })

            XCTAssertNil(makeActionItem(.suggestedProfilePhoto(image: nil), incoming: true, in: context))
            XCTAssertNil(makeActionItem(.historyScreenshot, incoming: true, in: context))
            let answer = try XCTUnwrap(makeActionItem(.suggestedPostApprovalStatus(status: .approved(timestamp: nil, amount: nil)), incoming: true, in: context))
            XCTAssertNil(answer.pill)
            XCTAssertEqual(answer.accessibilityLabel, "🤝 Agreement reached!")
            XCTAssertEqual(try XCTUnwrap(answer.drawnCard(width: 460)).kind, .suggestPost)
            XCTAssertTrue(ChatCompactActionCardItem.isActionCard(.setChatWallpaper(wallpaper: .color(0x336699), forBoth: true)))
            XCTAssertFalse(ChatCompactActionCardItem.isActionCard(.setChatTheme(chatTheme: .emoticon("x"))))

            let file = makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 9_830_010), resource: LocalFileMediaResource(fileId: 9_830_010), mimeType: "application/x-tgsticker", size: 100, attributes: [.Sticker(displayText: "\u{1F381}", packReference: nil, maskData: nil)])
            let gift = makeChatTestUniqueGift(file)
            let themeItem = try XCTUnwrap(makeActionItem(.setChatTheme(chatTheme: .gift(.unique(gift), [])), incoming: true, in: context))
            let themeCard = try XCTUnwrap(themeItem.drawnCard(width: 460))
            XCTAssertTrue(themeItem.pill == nil && themeCard.kind == .setTheme && themeItem.buttonTitles["open"] == "View")
            XCTAssertEqual(themeCard.media.first?.frame.size, CGSize(width: 50, height: 50))
            XCTAssertTrue(themeCard.groups.flatMap(\.layers).contains { if case let .imageSource(n, f) = $0 { return n.contains("gift:") && f.size == CGSize(width: 80, height: 80) }; return false })

            let wpItem = try XCTUnwrap(makeActionItem(.setChatWallpaper(wallpaper: .color(0x336699), forBoth: false), incoming: false, in: context))
            func wpSummary() throws -> (radial: Int, texts: [String], regions: [String]) {
                let card = try XCTUnwrap(wpItem.drawnCard(width: 460))
                let layers = card.groups.flatMap(\.layers)
                return (layers.filter { if case .radial = $0 { return true }; return false }.count,
                        layers.compactMap { if case let .text(l, _) = $0 { return l.attributedString.string }; return nil },
                        card.regions.map(\.name))
            }
            let baseHeight = wpItem.height
            XCTAssertEqual(try wpSummary().radial, 0)
            wpItem.setUploadProgress(0.4)
            let uploading = try wpSummary()
            XCTAssertTrue(uploading.radial == 1 && !uploading.texts.contains("Update Wallpaper") && uploading.texts.contains { $0.contains("40") } && uploading.regions.contains(ChatCompactActionCardItem.cancelRegion))
            XCTAssertEqual(wpItem.height, baseHeight)
            wpItem.setUploadProgress(0.409)
            XCTAssertEqual(wpItem.uploadProgress, 0.409)
            wpItem.setUploadProgress(nil)
            XCTAssertEqual(try wpSummary().radial, 0)

            let videoImg = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 9_820_003), representations: photo.representations,
                                              videoRepresentations: [.init(dimensions: PixelDimensions(width: 640, height: 640), resource: LocalFileMediaResource(fileId: 9_820_002), startTimestamp: 1)],
                                              immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let moving = try XCTUnwrap(makeActionItem(.suggestedProfilePhoto(image: videoImg), incoming: true, in: context))
            let still = try XCTUnwrap(makeActionItem(.suggestedProfilePhoto(image: photo), incoming: true, in: context))
            XCTAssertTrue(moving.hasVideoPicture && !still.hasVideoPicture)
            let movCard = try XCTUnwrap(moving.drawnCard(width: 460))
            XCTAssertEqual(movCard.media.first?.frame.size, CGSize(width: 100, height: 100))
            let layer = try XCTUnwrap(ChatLoomDrawnActionMedia.layer(token: movCard.media[0].token, item: { moving }))
            XCTAssertTrue(layer.playsMedia && layer.playbackVisibleAncestorID == "suggested-photo-video-viewport")
            XCTAssertNil(ChatLoomDrawnActionMedia.layer(token: "action.video.1", item: { still }))

            let channel = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(401)), title: "News", creationDate: 1_800_000_000, info: .broadcast(.init(flags: [])))
            let community = TelegramCommunity(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(402)), accessHash: nil, title: "My Community", photo: [], creationDate: 1_800_000_000, participationStatus: .member, flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
            let cPeers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>([channel.id: channel, community.id: community])
            let cInt = ChatInteraction(chatLocation: .peer(channel.id), context: context, mode: .history)
            let added = makeChatTestMessage(stableId: 10, id: EngineMessage.Id(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 10), timestamp: 1_800_000_000, flags: [.Incoming], author: channel, media: [TelegramMediaAction(action: .communityChanged(communityId: community.id))], peers: cPeers)
            let addedItem = try XCTUnwrap(ChatCompactActionCardItem.makeAction(CGSize(width: 460, height: 0), entry: bubbleTestEntry(added), interaction: cInt, presentation: theme))
            _ = addedItem.makeSize(460, oldWidth: 0)
            let addedCard = try XCTUnwrap(addedItem.drawnCard(width: 460))
            XCTAssertTrue(addedCard.kind == .community && addedItem.buttonTitles["open"] == "View")
            XCTAssertTrue(addedCard.groups.flatMap(\.layers).contains { if case let .imageSource(n, f) = $0 { return n.contains("community_\(community.id.toInt64())") && f.size == CGSize(width: 80, height: 80) }; return false })
            let removed = makeChatTestMessage(stableId: 11, id: EngineMessage.Id(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 11), timestamp: 1_800_000_001, flags: [.Incoming], author: channel, media: [TelegramMediaAction(action: .communityChanged(communityId: nil))], peers: cPeers)
            XCTAssertNil(ChatCompactActionCardItem.makeAction(CGSize(width: 460, height: 0), entry: bubbleTestEntry(removed), interaction: cInt, presentation: theme))
            XCTAssertNotNil(ChatLoomHistoryServiceItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(removed), interaction: cInt, presentation: theme, anyAction: true))
        }
    }

    func testGiftOffersAskTheSellerAndTheBuyerOnlyWhileTheyAreOpen() throws {
        applyMacEnglishStrings()
        try withContext { context in
            let file = makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 9_830_011), resource: LocalFileMediaResource(fileId: 9_830_011), mimeType: "application/x-tgsticker", size: 100, attributes: [.Sticker(displayText: "\u{1F381}", packReference: nil, maskData: nil)])
            let gift = StarGift.unique(makeChatTestUniqueGift(file)), now = context.timestamp
            func sale(incoming: Bool = true, expires: Int32 = 3600, accepted: Bool = false, declined: Bool = false) throws -> ChatCompactActionCardItem {
                try XCTUnwrap(makeActionItem(.starGiftPurchaseOffer(gift: gift, amount: .init(amount: .init(value: 1500, nanos: 0), currency: .stars), expireDate: now + expires, isAccepted: accepted, isDeclined: declined), incoming: incoming, in: context))
            }
            let open = try sale(), card = try XCTUnwrap(open.drawnCard(width: 460))
            XCTAssertTrue(card.kind == .offer && open.cardWidth == 240 && open.pill == nil && card.media.first?.frame.size == CGSize(width: 50, height: 50))
            XCTAssertEqual(open.buttonTitles, ["reject": "Reject", "accept": "Accept"])
            XCTAssertEqual(card.regions.map(\.name), ["open", "reject", "accept"])
            XCTAssertEqual(open.accessibilityCustomActions?.map(\.name), ["Reject", "Accept"])
            XCTAssertTrue(open.accessibilityLabel?.contains("Alice offered you 1,500 Stars for your gift Plush Pepe #1234.") == true)
            for closed in [try sale(incoming: false), try sale(expires: -1), try sale(accepted: true), try sale(declined: true)] {
                XCTAssertTrue(closed.buttonTitles.isEmpty && closed.height == open.height - 40 && !closed.perform("accept") && !closed.perform("reject"))
            }
            let ending = try sale(expires: 1)
            XCTAssertEqual(ending.buttonTitles.count, 2)
            wait(for: [expectation(for: NSPredicate { _, _ in ending.buttonTitles.isEmpty }, evaluatedWith: nil)], timeout: 10)
            XCTAssertTrue(ending.accessibilityLabel?.contains("This offer has expired.") == true)

            struct Offer: Encodable {
                let flags: StarGiftOnchainOffer.Flags, gift: StarGift, expiresAt: Int32
                let offerId: Int64 = 5, amount: Int64 = 2_500_000_000, feeBps: Int32 = 200, offerAddress = "escrow"
            }
            func chain(_ flags: StarGiftOnchainOffer.Flags, from: Int64 = 777000, reply: Bool = false) throws -> ChatCompactActionCardItem? {
                let offer = try JSONDecoder().decode(StarGiftOnchainOffer.self, from: JSONEncoder().encode(Offer(flags: flags, gift: gift, expiresAt: now + 3600)))
                let original = ReplyMessageAttribute(messageId: EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(777000)), namespace: Namespaces.Message.Cloud, id: 9), threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
                return makeActionItem(.starGiftOnchainOffer(offer), incoming: true, from: from, attributes: reply ? [original] : [], in: context)
            }
            AppActions.unregister(.starsResolveOnchainGiftOffer)
            XCTAssertEqual(try XCTUnwrap(try chain([])).buttonTitles, [:])
            var answers: [(EngineMessage.Id, StarGiftOnchainOfferDecision)] = []
            AppActions.register(.starsResolveOnchainGiftOffer) { answers.append($1) }
            defer { AppActions.unregister(.starsResolveOnchainGiftOffer) }
            let seller = try XCTUnwrap(try chain([])), buyer = try XCTUnwrap(try chain(.buyer))
            XCTAssertEqual(seller.buttonTitles, ["decline": "Reject", "review": "Review"])
            XCTAssertEqual(buyer.buttonTitles, ["withdraw": "Withdraw"])
            XCTAssertTrue(seller.perform("review") && seller.perform("decline") && buyer.perform("withdraw") && !buyer.perform("review") && !seller.perform("withdraw"))
            XCTAssertEqual(answers.map(\.1), [.accept, .decline, .cancel])
            XCTAssertEqual(Set(answers.map(\.0)), [seller.message?.id])
            XCTAssertEqual(try XCTUnwrap(try chain(.accepting)).buttonTitles, [:])
            XCTAssertNil(try chain([], from: 2))
            XCTAssertNil(try chain([.buyer, .accepted], reply: true))
        }
    }

    func testASharingRequestIsAnsweredWithItsOwnValueAndMessage() throws {
        applyMacEnglishStrings()
        try withContext { context in
            let (window, ask, now) = (context.playbackWindow, LoomAsk.presentProvider, context.timestamp)
            defer { (context.playbackWindow, LoomAsk.presentProvider, OfflineRequests.received) = (window, ask, nil) }
            func request(_ disables: Bool = true, incoming: Bool = true, expired: Bool = false, sent: Int32 = 0) -> ChatCompactActionCardItem? {
                makeActionItem(.copyProtectionRequest(hasExpired: expired, previousValue: !disables, newValue: disables), incoming: incoming, timestamp: now + sent, in: context)
            }
            for closed in [request(incoming: false), request(expired: true), request(sent: -86_500)] { XCTAssertNil(closed) }
            context.playbackWindow = UITestBootstrap.window()
            let stale = try XCTUnwrap(request(sent: -3600))
            let previous = context.appConfiguration
            context.appConfiguration.data = .dictionary(["no_forwards_request_expire_period": .number(60)])
            XCTAssertFalse(stale.perform("accept"))
            context.appConfiguration = previous
            let peer = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Alice")
            _ = context.engine.peers.cachePeers([peer]).start()
            let on = Data([0xB5, 0x75, 0x72, 0x99, 1, 0, 0, 0]), off = Data([0x37, 0x97, 0x79, 0xBC, 1, 0, 0, 0])
            for (disables, region, answer) in [(true, "accept", on), (true, "reject", off), (false, "accept", off), (false, "reject", on)] {
                let item = try XCTUnwrap(request(disables)), refused = expectation(description: "\(disables) \(region)")
                XCTAssertEqual(try XCTUnwrap(item.drawnCard(width: 460)).regions.map(\.name), ["reject", "accept"])
                XCTAssertEqual(item.buttonTitles, ["reject": "Reject", "accept": "Accept"])
                XCTAssertEqual(item.pill?.label.value.string, "Alice would like to \(disables ? "disable" : "enable") sharing in this chat, which includes:\nForwarding messages\nSaving photos and videos\nCopying messages\nTaking screenshots")
                LoomAsk.presentProvider = { _, _, _, _, _, _, _, _ in refused.fulfill() }
                OfflineRequests.received = { sent in
                    guard String(describing: sent.metadata).contains("toggleNoForwards") else { return }
                    XCTAssertEqual(sent.payload.suffix(8), answer)
                    sent.completed(.failure(.init(error: .init(errorCode: 400, errorDescription: "MESSAGE_ID_INVALID"), info: .init(timestamp: 0, networkType: 0, duration: 0))))
                }
                XCTAssertTrue(item.perform(region) && !item.perform(region))
                wait(for: [refused], timeout: 5)
            }
        }
    }

    func testStoryMentionCardsRingsForwardedHeaderAndLoadingPlaceholder() throws {
        applyMacEnglishStrings()
        let liveStored = Stories.StoredItem.item(Stories.Item(id: 5, timestamp: 1_800_000_000, expirationTimestamp: 1_900_000_000, media: nil, alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, paid: nil, myPaidReactionCount: 0, myPaidReactionPrivacy: nil, forwardInfo: nil, music: nil, authorId: nil, folderIds: nil))
        let ringCases: [(Int32?, Bool, Bool, Int32, ChatCompactStoryMentionItem.Ring?)] = [
            (4, true, false, 1_800_000_000, .unseen), (5, true, false, 1_800_000_000, .seen), (4, false, false, 1_800_000_000, .seen),
            (nil, true, false, 1_800_000_000, nil), (4, true, true, 1_800_000_000, nil), (4, true, false, 1_900_000_001, nil)
        ]
        for (read, inc, load, now, exp) in ringCases { XCTAssertEqual(ChatCompactStoryMentionItem.ring(for: liveStored, readMaxId: read, isIncoming: inc, isLoading: load, now: now), exp) }

        try cardContext { context, chat, interaction in
            func storyUser(_ id: Int64, _ name: String) -> TelegramUser { makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: .personal(7), firstName: name) }
            func storyMsg(chat: TelegramUser, mention: Bool, stored: Bool, expired: Bool = false, forwardedFrom: EngineRawPeer? = nil) -> EngineRawMessage {
                let sid = EngineStoryId(peerId: chat.id, id: 5)
                var stories: [EngineStoryId: EngineCodableEntry] = [:]
                if expired { stories[sid] = EngineCodableEntry(data: Data()) } else if stored, let e = EngineCodableEntry(liveStored) { stories[sid] = e }
                let fwd = forwardedFrom.map { EngineMessage.ForwardInfo(author: $0, source: nil, sourceMessageId: nil, date: 1_800_000_000, authorSignature: nil, psaType: nil, flags: []) }
                return makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: [.Incoming], forwardInfo: fwd, author: chat, media: [TelegramMediaStory(storyId: sid, isMention: mention)], peers: EngineSimpleDictionary([chat.id: chat]), associatedStories: stories)
            }

            let alice = storyUser(40, "Alice")
            var opened: [EngineStoryId] = []
            interaction.showStory = { _, id, _ in opened.append(id) }
            let liveMsg = storyMsg(chat: alice, mention: true, stored: true)
            let item = try XCTUnwrap(ChatCompactStoryMentionItem.makeMention(CGSize(width: 460, height: 0), entry: bubbleTestEntry(liveMsg, isRead: false), interaction: interaction, presentation: theme))
            XCTAssertTrue(item.viewClass() == HostedRowView.self && item.backdorColor == .clear && item.info.attributedString.string == "Alice mentioned you in a story")
            XCTAssertEqual(try XCTUnwrap(item.drawnCard(width: 460)).kind, .story)
            XCTAssertTrue(item.open())
            XCTAssertEqual(opened, [EngineStoryId(peerId: alice.id, id: 5)])
            for (mention, stored, expired) in [(true, true, true), (true, false, false), (false, true, false)] {
                XCTAssertNil(ChatCompactStoryMentionItem.makeMention(CGSize(width: 460, height: 0), entry: bubbleTestEntry(storyMsg(chat: alice, mention: mention, stored: stored, expired: expired), isRead: false), interaction: interaction, presentation: theme))
            }

            func ringLayers(_ read: Int32?) throws -> [(frame: CGRect, seen: PlatformColor?)] {
                let entry = ChatHistoryEntry.MessageEntry(liveMsg, liveMsg.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, MessageEntryAdditionalData(storyReadMaxId: read)))
                return try XCTUnwrap(try XCTUnwrap(ChatCompactStoryMentionItem.makeMention(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme)).drawnCard(width: 460)).groups.flatMap(\.layers).compactMap {
                    if case let .storyRing(f, s) = $0, f.width == ChatCompactStoryMentionItem.ringSide { return (f, s) }; return nil
                }
            }
            let (unseen, seen) = (try ringLayers(4), try ringLayers(5))
            XCTAssertTrue(try ringLayers(nil).isEmpty && unseen.count == 1 && unseen.first?.seen == nil && seen.first?.frame == unseen.first?.frame)
            XCTAssertEqual(seen.first?.seen, theme.colors.isDark ? theme.colors.grayText.withAlphaComponent(0.5) : PlatformColor(rgb: 0xD8D8E1))

            let fwdMsg = storyMsg(chat: storyUser(42, "Alice"), mention: false, stored: true, forwardedFrom: storyUser(43, "Carol"))
            let fwdSrc = try XCTUnwrap(ChatCompactForward.source(fwdMsg, entry: bubbleTestEntry(fwdMsg, isRead: false), interaction: interaction, presentation: theme, incoming: true))
            XCTAssertTrue(fwdSrc.text.string.contains("Alice") && !fwdSrc.text.string.contains("Carol"))

            let shared = storyMsg(chat: chat, mention: false, stored: false)
            XCTAssertFalse(ChatCompactTextEntry.isLoadingStory(shared, context: context))
            XCTAssertNil(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: bubbleTestEntry(shared, isRead: false), interaction: interaction, presentation: theme, channelCommentButton: nil))
            ChatCompactTextEntry.loadingStoryProbe = { _ in true }
            defer { ChatCompactTextEntry.loadingStoryProbe = nil }
            let loadingItem = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: bubbleTestEntry(shared, isRead: false), interaction: interaction, presentation: theme, channelCommentButton: nil))
            XCTAssertEqual(loadingItem.accessibilityLabel, "Loading...")
            for width in [700, 200] as [CGFloat] {
                _ = loadingItem.makeSize(width, oldWidth: 0)
                let geom = try XCTUnwrap(loadingItem.geometry)
                let side = max(1, min(geom.blockWidth, 320))
                XCTAssertEqual(geom.contentSize.height, side, accuracy: 0.5)
                XCTAssertEqual(geom.contentSize.width, side * 9 / 16, accuracy: 0.5)
                let bubble = try XCTUnwrap(loadingItem.textRowLayout(width: width, textOffset: 0))
                let shimmer = try XCTUnwrap(bubble.extras.rich.first { $0.id == "textShimmer" })
                XCTAssertTrue(bubble.hidesBody && bubble.extras.shimmer == nil && shimmer.custom == "wpShimmer" && shimmer.overlay && shimmer.frame == bubble.extras.boxes.first?.frame)
            }
            XCTAssertNil(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: bubbleTestEntry(storyMsg(chat: chat, mention: true, stored: false), isRead: false), interaction: interaction, presentation: theme, channelCommentButton: nil))
            let listItem = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 700, height: 0), entry: .MessageEntry(shared, shared.index, false, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()), interaction: interaction, presentation: theme, channelCommentButton: nil))
            _ = listItem.makeSize(700, oldWidth: 0)
            XCTAssertTrue(listItem.isList && listItem.isIncoming && listItem.geometry?.contentSize.height == 320)
            ChatCompactTextEntry.loadingStoryProbe = { _ in false }
            _ = loadingItem.makeSize(460, oldWidth: 0)
            XCTAssertEqual(loadingItem.accessibilityLabel, "Loading...")
        }
    }
}
