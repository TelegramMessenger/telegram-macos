import Foundation
import Localization
import LockdownMode
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

extension TelegramAgentEnvironment {
    func waitForAgentOperation(_ semaphore: DispatchSemaphore, timeout: TimeInterval) -> Bool {
        let deadline = DispatchTime.now() + timeout
        while LocalAgentOperationAccess.isAllowed {
            if semaphore.wait(timeout: min(deadline, .now() + 0.1)) == .success {
                return LocalAgentOperationAccess.isAllowed
            }
            if DispatchTime.now() >= deadline {
                return false
            }
        }
        return false
    }

    func onMainAsync(_ make: @escaping () -> Void) {
        let access = LocalAgentOperationAccess.current ?? LocalAgentOperationAccess(gates: [passcodeGate])
        DispatchQueue.main.async {
            guard access.isValid else {
                return
            }
            access.perform(make)
        }
    }

    func onMain(_ make: () -> Void) {
        let _: Void? = onMain { () -> Void? in
            make()
            return ()
        }
    }

    func onMainBool(_ make: () -> Bool) -> Bool {
        return onMain({ Optional(make()) }) ?? false
    }

    func onMain<T>(_ make: () -> T?) -> T? {
        let access = LocalAgentOperationAccess.current ?? LocalAgentOperationAccess(gates: [passcodeGate])
        if Thread.isMainThread {
            guard access.isValid else {
                return nil
            }
            return access.perform(make)
        }
        return DispatchQueue.main.sync {
            guard access.isValid else {
                return nil
            }
            return access.perform(make)
        }
    }

    func makeOnMain<T>(_ make: () -> T) -> T? {
        return onMain { Optional(make()) }
    }

    static func details(_ message: Message) -> LocalAgentMessageDetails {
        var details = LocalAgentMessageDetails()
        details.sending = message.id.namespace != Namespaces.Message.Cloud
        if let author = message.author, author.id.namespace == Namespaces.Peer.CloudUser, author.id != message.id.peerId {
            details.fromId = author.id.toInt64()
        }
        details.authorUsername = message.author?.addressName
        for attribute in message.attributes {
            if let reply = attribute as? ReplyMessageAttribute, reply.messageId.peerId == message.id.peerId {
                details.replyTo = reply.messageId.id
            } else if let reactions = attribute as? ReactionsMessageAttribute, !reactions.reactions.isEmpty {
                details.reactions = reactions.reactions.map { reaction -> String in
                    switch reaction.value {
                    case let .builtin(emoji):
                        return "\(emoji) \(reaction.count)"
                    case .custom:
                        return "custom \(reaction.count)"
                    case .stars:
                        return "⭐️ \(reaction.count)"
                    }
                }.joined(separator: ", ")
            } else if let views = attribute as? ViewCountMessageAttribute {
                details.views = views.count
            } else if let thread = attribute as? ReplyThreadMessageAttribute, let channel = message.peers[message.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
                details.comments = Int(thread.count)
            } else if let markup = attribute as? ReplyMarkupMessageAttribute, markup.flags.contains(.inline) {
                details.buttons = markup.rows.map { $0.buttons.map { $0.title } }
            } else if attribute is InlineBotMessageAttribute || attribute is InlineBusinessBotMessageAttribute || attribute is GuestChatMessageAttribute {
                details.viaBot = true
            }
        }
        if let forward = message.forwardInfo {
            details.forwardedFrom = forward.author?.debugDisplayTitle ?? forward.authorSignature ?? "hidden user"
        }
        for media in message.media {
            if let poll = media as? TelegramMediaPoll {
                details.poll = poll.options.map { $0.text }
            } else if media is TelegramMediaImage || media is TelegramMediaFile {
                details.hasMedia = true
            }
        }
        return details
    }

    private func loadMessages(_ ids: [MessageId]) -> [Message]? {
        let signal = context.engine.messages.getMessagesLoadIfNecessary(ids) |> `catch` { _ in Signal<GetMessagesResult, NoError>.single(.result([])) } |> mapToSignal { result -> Signal<[Message], NoError> in
            switch result {
            case .progress:
                return .complete()
            case let .result(messages):
                return .single(messages)
            }
        }
        return wait(signal, timeout: 20)
    }

    func loadMessage(_ id: Int32, in chat: LocalAgentChat) -> Message? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        return loadMessages([messageId(id, in: peerId)])?.first
    }

    func openInvoiceCheckout(_ id: Int32, in chat: LocalAgentChat) -> String? {
        guard let message = loadMessage(id, in: chat) else {
            return "The invoice message didn't load. Check the chat and message_id."
        }
        guard let invoice = message.media.compactMap({ $0 as? TelegramMediaInvoice }).first else {
            return "That message isn't a Telegram invoice."
        }
        guard invoice.receiptMessageId == nil else {
            return "This invoice already has a payment receipt."
        }
        guard invoice.currency != "XTR" else {
            return "This invoice uses Telegram Stars, not a card."
        }
        guard AppActions.isRegistered(.localAgentOpenInvoiceCheckout) else {
            return "Invoice checkout isn't available in this build."
        }
        onMain {
            AppActions.perform(.localAgentOpenInvoiceCheckout, context, (message.id, invoice))
        }
        return nil
    }

    func firstMessage(after timestamp: Int32, in chat: LocalAgentChat, topic: Int64?) -> Int32? {
        if case let .message(id) = dayEdge(after: timestamp, in: chat, topic: topic) {
            return id
        }
        return nil
    }

    func dayEdge(after timestamp: Int32, in chat: LocalAgentChat, topic: Int64?) -> LocalAgentDayEdge {
        guard let peerId = peerId(chat), let id = wait(context.engine.messages.searchMessageIdByTimestamp(peerId: peerId, threadId: topic, timestamp: timestamp) |> take(1), timeout: 15).flatMap({ $0 }) else {
            return .unknown
        }
        let stored = wait(context.account.postbox.transaction { $0.getMessage(id)?.timestamp }).flatMap { $0 }
        return TelegramAgentEnvironment.dayEdge(id, sentAt: stored ?? loadMessages([id])?.first?.timestamp, after: timestamp, in: peerId)
    }

    func messages(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64?) -> [LocalAgentMessage] {
        return (try? recentMessages(in: chat, limit: limit, before: before, topic: topic).get()) ?? []
    }

    func recentMessages(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64?) -> Result<[LocalAgentMessage], LocalAgentActionError> {
        return history(in: chat, limit: limit, before: before, topic: topic)
    }

    func messages(in chat: LocalAgentChat, limit: Int, after: Int32?, topic: Int64?) -> [LocalAgentMessage]? {
        return page(in: chat, limit: limit, after: after, topic: topic)?.messages
    }

    func page(in chat: LocalAgentChat, limit: Int, after: Int32?, topic: Int64?) -> LocalAgentHistoryPage? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        var anchor: MessageHistoryAnchorIndex = .lowerBound
        var edge: MessageIndex?
        if let after {
            guard let index = index(of: after, in: chat, peerId: peerId) else {
                return nil
            }
            anchor = .message(index)
            edge = index
        }
        let signal = context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: topic), index: anchor, anchorIndex: anchor, count: max(10, after == nil ? limit : limit * 2 + 2), ignoreRelatedChats: true, fixedCombinedReadStates: nil)
        func later(_ view: MessageHistoryView) -> [MessageHistoryEntry] {
            return view.entries.filter { TelegramAgentEnvironment.isLater($0.message.index, than: edge, in: peerId) }
        }
        let key = patienceKey(peerId, topic: topic)
        var whole = false
        let loaded = TelegramAgentEnvironment.settled(signal, patience: { self.holePatience(key) }, timeout: 15, usable: { view, _, _ in
            !view.isLoading
        }, complete: { view, _, _ in
            let found = later(view)
            if found.count >= limit {
                whole = true
            } else {
                let highest = found.last { $0.message.id.namespace == Namespaces.Message.Cloud }?.message.id.id
                whole = TelegramAgentEnvironment.historyIsWhole(found: found.count, limit: limit, holes: self.holes(in: peerId, topic: topic), above: highest ?? after)
            }
            return whole
        }, ranOut: {
            TelegramAgentEnvironment.readPatience.ranOut(key)
        }, unsettled: {
            whole = false
        })
        guard let (view, _, _) = loaded else {
            return nil
        }
        return LocalAgentHistoryPage(messages: later(view).prefix(limit).map { localMessage($0.message, chatTitle: chat.title) }, newerNotLoaded: !whole, olderElsewhere: after == nil && topic == nil && earlierHistoryElsewhere(peerId, view: view))
    }

    func messages(ids: [Int32], in chat: LocalAgentChat) -> [LocalAgentMessage]? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        return loadMessages(ids.map { messageId($0, in: peerId) })?.sorted { $0.id < $1.id }.map { localMessage($0, chatTitle: chat.title) }
    }

    func messages(around id: Int32, in chat: LocalAgentChat, count: Int) -> [LocalAgentMessage]? {
        guard let peerId = peerId(chat), let message = loadMessage(id, in: chat) else {
            return nil
        }
        let anchor = MessageHistoryAnchorIndex.message(message.index)
        let signal = context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), index: anchor, anchorIndex: anchor, count: max(10, count * 2 + 1), ignoreRelatedChats: true, fixedCombinedReadStates: nil)
        let key = patienceKey(peerId, topic: nil)
        let loaded = TelegramAgentEnvironment.settled(signal, patience: { self.holePatience(key) }, timeout: 15, usable: { view, _, _ in
            !view.isLoading
        }, complete: { view, _, _ in
            let stored = view.entries.filter { $0.message.id.peerId == peerId && $0.message.id.namespace == Namespaces.Message.Cloud }.map { $0.message.id.id }
            if let at = stored.firstIndex(of: id), at >= count, stored.count - 1 - at >= count {
                return true
            }
            return TelegramAgentEnvironment.surroundingsAreWhole(of: id, in: stored, count: count, holes: self.holes(in: peerId, topic: nil))
        }, ranOut: {
            TelegramAgentEnvironment.readPatience.ranOut(key)
        })
        guard let (view, _, _) = loaded else {
            return nil
        }
        let messages = view.entries.map { $0.message }.filter { $0.id.peerId == peerId }
        guard let index = messages.firstIndex(where: { $0.id.id == id }) else {
            return [localMessage(message, chatTitle: chat.title)]
        }
        return messages[max(0, index - count) ... min(messages.count - 1, index + count)].map { localMessage($0, chatTitle: chat.title) }
    }

    func channel(internalId: Int64) -> LocalAgentChat? {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(internalId))
        return wait(context.account.postbox.transaction { $0.getPeer(peerId) }).flatMap { $0 }.map { chat(from: $0) }
    }

    private func inviteState(_ hash: String) -> Result<ExternalJoiningChatState, LocalAgentActionError> {
        let signal = context.engine.peers.joinLinkInformation(hash) |> map(Optional.init) |> `catch` { _ in Signal<ExternalJoiningChatState?, NoError>.single(nil) }
        guard let state = wait(signal, timeout: 20) else {
            return .failure(.failed(L.localAgent.engineServiceInviteNotLoaded))
        }
        guard let state else {
            return .failure(.failed(L.localAgent.engineServiceInvalidInvite))
        }
        return .success(state)
    }

    func inviteInfo(_ hash: String) -> Result<[String: Any], LocalAgentActionError> {
        return inviteState(hash).flatMap { state in
            switch state {
            case let .invite(invite):
                var object: [String: Any] = ["invite": true, "title": invite.title, "type": invite.flags.isBroadcast ? "channel" : "group", "members": Int(invite.participantsCount), "needs_approval": invite.flags.requestNeeded]
                if let about = invite.about, !about.isEmpty {
                    object["about"] = about
                }
                object["note"] = "Not joined yet; join_chat with this link joins it."
                return .success(object)
            case let .alreadyJoined(peer), let .peek(peer, _):
                return .success(["chat": self.chatInfo(self.chat(from: peer._asPeer())), "joined": true])
            case .invalidHash:
                return .failure(.failed(L.localAgent.engineServiceInvalidInvite))
            }
        }
    }

    func joinInvite(_ hash: String) -> Result<[String: Any], LocalAgentActionError> {
        if case let .success(.alreadyJoined(peer)) = inviteState(hash) {
            return .success(["joined": chat(from: peer._asPeer()).json, "already_member": true])
        }
        var failure: JoinLinkError?
        let signal = context.engine.peers.joinChatInteractively(with: hash) |> map(Optional.init) |> `catch` { error -> Signal<JoinLinkResult?, NoError> in
            failure = error
            return .single(nil)
        }
        guard let result = wait(signal, timeout: 20) else {
            return .failure(.failed("joining timed out"))
        }
        switch result {
        case let .joined(peer)?:
            return .success(["joined": peer.map { chat(from: $0._asPeer()).json } ?? true])
        case .webView?:
            return .failure(.failed(L.localAgent.engineServiceInviteNeedsConfirmation))
        case nil:
            switch failure {
            case .requestSent?:
                return .success(["requested": true, "note": "The admins must approve the request."])
            case .tooMuchJoined?:
                return .failure(.failed(L.localAgent.engineServiceTooManyChats))
            default:
                return .failure(.failed(L.localAgent.engineServiceInviteRefused))
            }
        }
    }

    func topics(in chat: LocalAgentChat, limit: Int) -> [[String: Any]]? {
        guard let peerId = peerId(chat), peerId.namespace == Namespaces.Peer.CloudChannel else {
            return nil
        }
        let isForum = wait(context.account.postbox.transaction { ($0.getPeer(peerId) as? TelegramChannel)?.flags.contains(.isForum) ?? false }) ?? false
        guard isForum else {
            return nil
        }
        guard AppActions.isRegistered(.localAgentForumTopics) else {
            return nil
        }
        let account = context.account
        guard let polling = makeOnMain({ ForumChannelTopics(account: account, peerId: peerId) }) else {
            return nil
        }
        guard let signal = AppActions.perform(.localAgentForumTopics, context, peerId) else {
            return nil
        }
        let items = wait(signal |> filter { !$0.isEmpty }, timeout: 15) ?? wait(signal) ?? []
        withExtendedLifetime(polling) {}
        return items.prefix(limit).compactMap { item -> [String: Any]? in
            guard case let .forum(id) = item.id, let data = item.threadData else {
                return nil
            }
            var object: [String: Any] = ["id": Int(id), "title": data.info.title, "unread": Int(data.incomingUnreadCount)]
            if data.isClosed {
                object["closed"] = true
            }
            if let message = item.messages.last?._asMessage() {
                object["last_message"] = localMessage(message, chatTitle: chat.title).json
            }
            return object
        }
    }

    func translate(_ texts: [String], to language: String) -> [String]? {
        let signal = context.engine.messages.translate(texts: texts.map { ($0, []) }, toLang: language) |> map { Optional($0.map { $0.0 }) } |> `catch` { _ in Signal<[String]?, NoError>.single(nil) }
        return wait(signal, timeout: 30).flatMap { $0 }
    }

    func enqueue(_ media: Media, text: String = "", to chat: LocalAgentChat, topic: Int64?) -> Bool {
        guard let peerId = peerId(chat) else {
            return false
        }
        let message = EnqueueMessage.message(text: text, attributes: [], inlineStickers: [:], mediaReference: .standalone(media: media), threadId: topic, replyToMessageId: topic.flatMap { $0 > 1 ? EngineMessageReplySubject(messageId: messageId(Int32(clamping: $0), in: peerId), quote: nil, innerSubject: nil) : nil }, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        return !(wait(enqueueMessages(account: context.account, peerId: peerId, messages: [message])) ?? []).compactMap { $0 }.isEmpty
    }

    func sendPoll(_ poll: LocalAgentPoll, to chat: LocalAgentChat, topic: Int64?) -> Bool {
        let options = poll.options.enumerated().map { index, text in
            TelegramMediaPollOption(text: text, entities: [], opaqueIdentifier: Data([UInt8(index)]), date: nil, addedBy: nil)
        }
        let kind: TelegramMediaPollKind = poll.correct == nil ? .poll(multipleAnswers: poll.multiple) : .quiz(multipleAnswers: false)
        let media = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.LocalPoll, id: Int64.random(in: 1 ... Int64.max)), publicity: poll.anonymous ? .anonymous : .public, kind: kind, text: poll.question, textEntities: [], options: options, correctAnswers: poll.correct.map { [Data([UInt8($0)])] }, results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        return enqueue(media, to: chat, topic: topic)
    }

    func sendLocation(latitude: Double, longitude: Double, title: String?, address: String?, to chat: LocalAgentChat) -> Bool {
        let venue = title.map { MapVenue(title: $0, address: address, provider: nil, id: nil, type: nil) }
        return enqueue(TelegramMediaMap(latitude: latitude, longitude: longitude, heading: nil, accuracyRadius: nil, venue: venue), to: chat, topic: nil)
    }

    func sendSticker(emoji: String, to chat: LocalAgentChat) -> String? {
        let signal = context.engine.stickers.searchStickers(query: nil, emoticon: [emoji]) |> filter { $0.isFinalResult || !$0.items.isEmpty }
        guard let found = wait(signal, timeout: 20), let sticker = found.items.first?.file else {
            return L.localAgent.engineServiceNoMatchingSticker(emoji)
        }
        return enqueue(sticker, to: chat, topic: nil) ? nil : "could not send the sticker"
    }

    func vote(_ id: Int32, in chat: LocalAgentChat, options: [Int]) -> String? {
        guard let message = loadMessage(id, in: chat), let poll = message.media.compactMap({ $0 as? TelegramMediaPoll }).first else {
            return L.localAgent.engineServiceNotPoll
        }
        guard options.allSatisfy({ poll.options.indices.contains($0) }) else {
            return "the poll has \(poll.options.count) options, indexes 0 to \(poll.options.count - 1)"
        }
        if options.count > 1 && !poll.kind.multipleAnswers {
            return "this poll takes one answer"
        }
        switch finish(context.engine.messages.requestMessageSelectPollOption(messageId: message.id, opaqueIdentifiers: options.map { poll.options[$0].opaqueIdentifier }), timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return L.localAgent.engineServiceVoteRefused
        case .none:
            return "voting timed out"
        }
    }

    func sendFile(_ file: LocalAgentFile, caption: String?, to chat: LocalAgentChat, topic: Int64?) -> String? {
        guard AppActions.isRegistered(.localAgentSendFile), let peerId = peerId(chat) else {
            return "sending files isn't available"
        }
        guard let parsed = importMarkdown(caption ?? "") else { return "could not format the caption" }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agent-files/\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(file.name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try file.data.write(to: url)
        } catch {
            return "could not stage the file"
        }
        guard let signal = AppActions.perform(.localAgentSendFile, context, (peerId, url.path, file.kind, parsed.text, parsed.entities, topic)) else {
            return "sending files isn't available"
        }
        let sent = wait(signal, timeout: 60) ?? false
        DispatchQueue.global().asyncAfter(deadline: .now() + 600) {
            try? FileManager.default.removeItem(at: folder)
        }
        return sent ? nil : "could not send the file"
    }

    func downloadMedia(_ id: Int32, in chat: LocalAgentChat, maxBytes: Int) -> Result<LocalAgentFile, LocalAgentActionError> {
        guard let message = loadMessage(id, in: chat) else {
            return .failure(.failed(L.localAgent.engineServiceMessageNotFound))
        }
        var target: (media: Media, resource: MediaResource, name: String, kind: LocalAgentFile.Kind, mime: String?, size: Int64?)?
        for media in message.media {
            if let image = media as? TelegramMediaImage, let representation = largestImageRepresentation(image.representations) {
                target = (image, representation.resource, "photo-\(id).jpg", .photo, "image/jpeg", representation.resource.size)
            } else if let file = media as? TelegramMediaFile {
                let kind: LocalAgentFile.Kind = file.isVoice ? .voice : (file.isVideo ? .video : (file.isMusic ? .audio : (file.mimeType.hasPrefix("image/") ? .photo : .document)))
                let fallback = "file-\(id)" + (file.isVoice ? ".ogg" : (file.isVideo ? ".mp4" : ""))
                target = (file, file.resource, file.fileName ?? fallback, kind, file.mimeType, file.size)
            } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content, let image = content.image, let representation = largestImageRepresentation(image.representations) {
                target = (webpage, representation.resource, "preview-\(id).jpg", .photo, "image/jpeg", representation.resource.size)
            }
        }
        guard let target else {
            return .failure(.failed(L.localAgent.engineServiceNoMedia))
        }
        let fileRule: (TelegramMediaFile) -> LockdownMode.Rule = { file in
            if let rule = LocalAgentHooks.shared?.lockdownFileRule {
                return rule(file, .extended)
            }
            return LockdownMode.effectiveRule(for: .riskyFiles, scope: .extended)
        }
        if let file = target.media as? TelegramMediaFile, fileRule(file) != .allow {
            let semaphore = DispatchSemaphore(value: 0)
            var confirmed = false
            onMainAsync {
                if let confirm = LocalAgentHooks.shared?.confirmLockdownFileAction {
                    confirm(file, self.context.window, .extended, L.lockdown.fileActionsDownloadRiskyFileTitle, L.lockdown.fileActionsAssistantReadInfo(target.name), L.lockdown.fileActionsDownload) { allowed in
                        confirmed = allowed
                        semaphore.signal()
                    }
                } else {
                    semaphore.signal()
                }
            }
            guard waitForAgentOperation(semaphore, timeout: 170), confirmed else {
                return .failure(.lockdown("download_media"))
            }
        }
        if let size = target.size, size > Int64(maxBytes) {
            return .failure(.failed(L.localAgent.engineServiceFileTooLargeToDownload(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))))
        }
        let mediaBox = context.account.postbox.mediaBox
        let reference = AnyMediaReference.message(message: MessageReference(message), media: target.media).resourceReference(target.resource)
        let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(message.id.peerId), userContentType: .other, reference: reference).start()
        let data = wait(mediaBox.resourceData(target.resource) |> filter { $0.complete }, timeout: 120)
        fetch.dispose()
        guard let data, data.complete, let reader = data.reader() else {
            return .failure(.failed(L.localAgent.engineServiceDownloadIncomplete))
        }
        if let file = target.media as? TelegramMediaFile, fileRule(file) == .never {
            return .failure(.lockdown("download_media"))
        }
        guard reader.contentSize <= Int64(maxBytes) else {
            return .failure(.failed(L.localAgent.engineServiceFileTooLarge))
        }
        let payload = LocalAgentPayload(count: Int(reader.contentSize), read: { buffer, count, offset in
            reader.read(buffer, count: count, at: offset)
        })
        return .success(LocalAgentFile(name: target.name, payload: payload, kind: target.kind, mimeType: target.mime))
    }

    func peer(_ peerId: PeerId) -> LocalAgentChat? {
        return wait(context.account.postbox.transaction { $0.getPeer(peerId) }).flatMap { $0 }.map { chat(from: $0) }
    }

    static func describe(_ error: AddChannelMemberError) -> String {
        switch error {
        case .restricted, .notMutualContact:
            return L.localAgent.engineServicePrivacyPreventsAdding
        case .limitExceeded:
            return L.localAgent.engineServiceChatFull
        case .tooMuchJoined:
            return L.localAgent.engineServiceMemberTooManyChats
        case .bot, .botDoesntSupportGroups:
            return L.localAgent.engineServiceBotCannotJoin
        case .tooMuchBots:
            return L.localAgent.engineServiceTooManyBots
        case .kicked:
            return L.localAgent.engineServiceUnbanFirst
        case .generic:
            return L.localAgent.engineServiceAddMemberRefused
        }
    }

    static func privacy(_ setting: SelectivePrivacySettings) -> String {
        switch setting {
        case let .enableEveryone(disableFor):
            return disableFor.isEmpty ? "everybody" : "everybody except \(disableFor.count)"
        case let .enableContacts(enableFor, disableFor, _, _):
            var text = "my contacts"
            if !enableFor.isEmpty {
                text += " and \(enableFor.count) more"
            }
            if !disableFor.isEmpty {
                text += " except \(disableFor.count)"
            }
            return text
        case let .disableEveryone(enableFor, _, _, _):
            return enableFor.isEmpty ? "nobody" : "nobody except \(enableFor.count)"
        }
    }

    func call(_ user: LocalAgentChat, video: Bool) -> Bool {
        guard AppActions.isRegistered(.localAgentCall), let peerId = peerId(user) else {
            return false
        }
        let context = self.context
        DispatchQueue.main.async {
            AppActions.perform(.localAgentCall, context, (peerId, video))
        }
        return true
    }

}

extension TelegramAgentEnvironment {
    static func adminFlags(_ names: [String]) -> TelegramChatAdminRightsFlags {
        let map: [String: TelegramChatAdminRightsFlags] = ["change_info": .canChangeInfo, "post_messages": .canPostMessages, "edit_messages": .canEditMessages, "delete_messages": .canDeleteMessages, "ban_users": .canBanUsers, "invite_users": .canInviteUsers, "pin_messages": .canPinMessages, "add_admins": .canAddAdmins, "anonymous": .canBeAnonymous, "manage_calls": .canManageCalls, "manage_topics": .canManageTopics, "post_stories": .canPostStories, "edit_stories": .canEditStories, "delete_stories": .canDeleteStories]
        return names.reduce(TelegramChatAdminRightsFlags()) { $0.union(map[$1] ?? []) }
    }

    static func bannedFlags(_ names: [String]) -> TelegramChatBannedRightsFlags {
        let media: TelegramChatBannedRightsFlags = [.banSendMedia, .banSendPhotos, .banSendVideos, .banSendInstantVideos, .banSendFiles, .banSendVoice, .banSendMusic, .banSendStickers, .banSendGifs, .banSendGames, .banSendInline, .banSendPolls]
        let map: [String: TelegramChatBannedRightsFlags] = ["read": .banReadMessages, "send_text": .banSendText, "send_media": media, "send_photos": .banSendPhotos, "send_videos": [.banSendVideos, .banSendInstantVideos], "send_files": .banSendFiles, "send_voice": .banSendVoice, "send_music": .banSendMusic, "send_stickers": [.banSendStickers, .banSendGames, .banSendInline], "send_gifs": .banSendGifs, "send_polls": .banSendPolls, "embed_links": .banEmbedLinks, "send_reactions": .banSendReactions, "add_members": .banAddMembers, "pin_messages": .banPinMessages, "change_info": .banChangeInfo, "manage_topics": .banManageTopics]
        return names.reduce(TelegramChatBannedRightsFlags()) { $0.union(map[$1] ?? []) }
    }

    func messageLink(_ messageId: Int32, in chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        return wait(context.engine.messages.exportMessageLink(peerId: peerId, messageId: self.messageId(messageId, in: peerId)), timeout: 20).flatMap { $0 }
    }

    func readReceipts(_ messageId: Int32, in chat: LocalAgentChat) -> Result<[String: Any], LocalAgentActionError> {
        guard let peerId = peerId(chat) else {
            return .failure(.failed("unknown chat"))
        }
        guard let stats = wait(context.engine.messages.messageReadStats(id: self.messageId(messageId, in: peerId)), timeout: 20).flatMap({ $0 }) else {
            return .failure(.failed(L.localAgent.engineServiceNoReadReceipts))
        }
        let formatter = ISO8601DateFormatter()
        let unread = unreadCounts(stats.peers.map { $0.id })
        let readers: [[String: Any]] = stats.peers.map { peer in
            var item = self.chat(from: peer._asPeer(), unread: unread[peer.id] ?? 0).json
            if let date = stats.readTimestamps[peer.id] {
                item["read_at"] = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(date)))
            }
            return item
        }
        return .success(["chat": chat.json, "message_id": Int(messageId), "read_by": readers, "reactions": stats.reactionCount])
    }

    func commonGroups(with user: LocalAgentChat, limit: Int) -> [LocalAgentChat]? {
        guard let peerId = peerId(user) else {
            return nil
        }
        let groups = GroupsInCommonContext(account: context.account, peerId: peerId)
        let ready = groups.state |> filter { state in
            if case .ready = state.dataState {
                return true
            }
            return false
        }
        return wait(ready, timeout: 20).map { state in
            self.chats(from: state.peers.prefix(limit).compactMap { $0.peer })
        }
    }

    func setUsername(_ username: String?, for chat: LocalAgentChat?) -> String? {
        let domain: AddressNameDomain
        if let chat {
            guard let peerId = peerId(chat) else {
                return "unknown chat"
            }
            domain = .peer(peerId)
        } else {
            domain = .account
        }
        if let username {
            switch wait(context.engine.peers.addressNameAvailability(domain: domain, name: username), timeout: 20) {
            case .some(.available):
                break
            case .some(.taken):
                return L.localAgent.engineServiceUsernameTaken(username)
            case .some(.purchaseAvailable):
                return L.localAgent.engineServiceUsernameForSale(username)
            case .some(.invalid):
                return L.localAgent.engineServiceUsernameInvalid(username)
            case .none:
                return "checking the username timed out"
            }
        }
        switch finish(context.engine.peers.updateAddressName(domain: domain, name: username), timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return L.localAgent.engineServiceUsernameRefused
        case .none:
            return "changing the username timed out"
        }
    }
}

extension TelegramAgentEnvironment {

    func reactions(_ messageId: Int32, in chat: LocalAgentChat, limit: Int) -> Result<[String: Any], LocalAgentActionError> {
        guard let message = loadMessage(messageId, in: chat) else {
            return .failure(.failed(L.localAgent.engineServiceMessageNotFound))
        }
        let list = context.engine.messages.messageReactionList(message: EngineMessage(message), readStats: nil, reaction: nil)
        let ready = list.state |> filter { !$0.items.isEmpty || !$0.canLoadMore }
        guard let state = wait(ready, timeout: 15) else {
            return .failure(.failed(L.localAgent.engineServiceReactionsNotLoaded))
        }
        let formatter = ISO8601DateFormatter()
        let people: [[String: Any]] = state.items.prefix(limit).map { item in
            var entry: [String: Any] = ["name": item.peer.debugDisplayTitle, "id": String(item.peer.id.toInt64())]
            if let username = item.peer.addressName {
                entry["username"] = "@" + username
            }
            switch item.reaction {
            case let .builtin(emoji)?:
                entry["reaction"] = emoji
            case .custom?:
                entry["reaction"] = "custom emoji"
            case .stars?:
                entry["reaction"] = "⭐️ stars"
            case nil:
                break
            }
            if let timestamp = item.timestamp {
                entry["at"] = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
            }
            return entry
        }
        var result: [String: Any] = ["chat": chat.json, "message_id": Int(messageId), "total": state.totalCount, "people": people]
        if people.isEmpty {
            result["note"] = "Telegram shows who reacted only in groups and private chats; channels show reaction counts only (see reactions in read_messages)."
        }
        return .success(result)
    }

    func openInApp(_ link: String) -> Bool {
        guard AppActions.isRegistered(.localAgentOpenLink) else {
            return false
        }
        let context = self.context
        DispatchQueue.main.async {
            AppActions.perform(.localAgentOpenLink, context, link)
        }
        return true
    }
}
