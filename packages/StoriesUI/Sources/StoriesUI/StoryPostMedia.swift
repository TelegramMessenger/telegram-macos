import FeatureNavigation
import Foundation; import ChatCore
import HiddenChats
import InAppSettings
import InputDataUI
import InputTextView
import InputView
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramMedia

import TelegramEngineBackend
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils

func storyAgentCaption(context: any AccountContextProtocol, target: Stories.PendingTarget, textState: ChatTextInputState, upload: @escaping (String) -> Void) {
    let peerId = if case let .peer(id) = target { id } else { context.peerId }
    guard textState.messageTextEntities().isEmpty, !textState.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let rewrite = ChatAgentHooks.transformInAccount?(context.peerId.toInt64(), peerId, .story, textState.inputText) else {
        upload(textState.inputText)
        return
    }
    _ = (rewrite |> take(1) |> deliverOnMainQueue).start(next: upload)
}

private func storySender(_ peer: EnginePeer) -> LoomRecord {
    ["id": .string(String(peer.id.toInt64())), "title": .string(peer._asPeer().displayTitle), "avatar": .string(LoomPeerAvatars.name(peer.id))]
}

private func storyRefusal(_ availability: StoriesUploadAvailability, count: Int) -> [Value]? {
    switch availability {
    case let .available(remaining): remaining >= count ? nil : remaining > 0 ? ["remaining", .int(Int(remaining))] : ["active"]
    case .expiringLimit: ["active"]
    case .premiumRequired: ["premium"]
    case .weeklyLimit: ["weekly"]
    case .monthlyLimit: ["monthly"]
    case .channelBoostRequired, .unknownLimit: ["error"]
    }
}

private func reportRefusal(of upload: Signal<Int32, NoError>, to peerId: EnginePeer.Id, context: any AccountContextProtocol) -> Signal<Int32, NoError> {
    let messages = context.engine.messages
    return upload |> afterNext { [weak window = context.window] id in
        let waits = messages.pendingStoryUploads() |> map { $0[id] != nil }
        _ = (waits |> filter { $0 } |> take(1) |> mapToSignal { _ in waits |> filter { !$0 } } |> take(1) |> deliverOnMainQueue).startStandalone(next: { _ in
            if messages.lookUpPendingStoryIdMapping(peerId: peerId, stableId: id) == nil, let window { _ = LoomToast.present(ToastRequest(text: L.story.notConfirmed), for: window) }
        })
    }
}

public enum StoryPrivacyReason {
    case share(StoryContentItem)
    case upload(EngineMedia, EnginePeer)
    case create(StoryCreationSubmission)
    case settings(StoryContentItem)
}

public final class StoryPostMedia: LoomAppDataHost, LoomScreenLibrary {
    private let context: any AccountContextProtocol
    private let presentation: TelegramPresentationTheme
    private let reason: StoryPrivacyReason, mode: String, story: StoryContentItem?, batchCaptions: [String]
    private weak var screen: LoomScreenController?
    private let request = MetaDisposable(), posting = MetaDisposable()
    private var emojiPopover: (any StoryEmojiPopoverHost)?, images: (any LoomPeerAvatarSource)?
    private lazy var blocked = BlockedPeersContext(account: context.account, subject: .stories)
    private var hiddenFrom: Set<EnginePeer.Id> = [], newerAudience: EngineStoryPrivacy?
    private static let closeFriendsStored = Promise<Void>(())
    private var storedFriends: Signal<[EnginePeer], NoError> { context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.CloseFriends()) }

    public init(context: any AccountContextProtocol, presentation: TelegramPresentationTheme, reason: StoryPrivacyReason) {
        (self.context, self.presentation, self.reason) = (context, presentation, reason)
        switch reason {
        case let .create(submission): (mode, story, batchCaptions) = ("create", nil, submission.captions.map(\.string))
        case let .share(story): (mode, self.story, batchCaptions) = ("share", story, [])
        case .upload: (mode, story, batchCaptions) = ("upload", nil, [])
        case let .settings(story): (mode, self.story, batchCaptions) = ("settings", story, [])
        }
    }

    deinit { close() }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let preview = preview(), images = images(preview: preview)
        self.images = images
        screen.environment = InputDataUIHooks.loomEnvironment(presentation)
        (screen.images, screen.presentation) = (images, presentation)
        screen.state.merge([
            "mode": .string(mode),
            "batchCaptions": .list(batchCaptions.map(Value.string)),
            "previewAuthor": preview.map { .record(storySender($0.peer)) } ?? .null,
            "previewImage": .string(preview?.item == nil ? "" : LoomMediaImages.name("storyPrivacy")),
        ]) { $1 }
    }

    public func attach(_ screen: LoomScreenController) {
        self.screen = screen
        _ = screen.hostObject("storyPost") { self }
        screen.onPublish = { [weak self] in self?.publish($0) }
    }

    public func close() {
        request.dispose()
        posting.dispose()
        emojiPopover = nil
    }

    private func images(preview: (peer: EnginePeer, item: LoomMediaImages.Item?)?) -> any LoomPeerAvatarSource {
        let media = LoomMediaImages()
        if let item = preview?.item { media.update(["storyPrivacy": item]) }
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: media, placeholderFont: { $0.width == 16 ? .avatar(5) : $0.width == 25 ? .avatar(14) : .avatar(.text) })
        if let preview { avatars.update([preview.peer._asPeer()]) }
        return avatars
    }

    private func preview() -> (peer: EnginePeer, item: LoomMediaImages.Item?)? {
        let (peer, media, storyId): (EnginePeer, EngineMedia, Int32?)
        switch reason {
        case let .share(story):
            guard let author = story.peer else { return nil }
            guard !story.storyItem.isForwardingDisabled || author.id == context.peerId else { return (author, nil) }
            (peer, media, storyId) = (author, story.storyItem.media, story.storyItem.id)
        case let .upload(upload, author): (peer, media, storyId) = (author, upload, nil)
        default: return nil
        }
        let account = context.account, reference = PeerReference(peer._asPeer())
        switch media {
        case let .image(image):
            let imageReference: ImageMediaReference = storyId.flatMap { id in reference.map { .story(peer: $0, id: id, media: image) } } ?? .standalone(media: image)
            return (peer, .init(media: image, dimensions: image.representations.first?.dimensions.size, signal: { chatMessagePhoto(account: account, imageReference: imageReference, toRepresentationSize: NSMakeSize(10000, 10000), scale: $0, autoFetchFullSize: true) }))
        case let .file(file) where file.isVideo:
            let fileReference: FileMediaReference = storyId.flatMap { id in reference.map { .story(peer: $0, id: id, media: file) } } ?? .standalone(media: file)
            return (peer, .init(media: file, dimensions: file.dimensions?.size, signal: { chatMessageVideo(account: account, fileReference: fileReference, scale: $0) }))
        default: return (peer, nil)
        }
    }

    private func publish(_ value: Value) {
        guard let screen, case let .record(value) = value else { return }
        if value["emoji"]?.isTruthy == true, let view = screen.platformView { return showEmoji(view: view) }
        guard let title = value["title"]?.asString, let ids = value["ids"]?.asList else { return }
        let pick = LoomPeerPicker.present(window: bestWindow(context, screen), context: context, title: title, source: .contacts(settings: [.contacts, .remote, .excludeBots]), selectedPeerIds: Set(peerIds(ids)), presentation: presentation)
        request.set((pick |> map(idList) |> then(.single(.null)) |> take(1) |> deliverOnMainQueue).start(next: { [weak screen] in _ = screen?.handle("peoplePicked", [$0]) }))
    }

    public func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let engine = context.engine, values: Signal<Value, NoError>
        switch request.fields {
        case .postPreferences:
            let rule: Value = mode == "settings" ? story?.storyItem.privacy.map(StoryAudiences.rule) ?? .null : .null
            values = StoryAudiences.saved(engine) |> take(1) |> map { ["preferences": $0?.record ?? .null, "storyAudience": rule] }
        case .postingAccount: values = account()
        case let .audienceNames(audiences):
            let ids = Set(audiences.values.flatMap { peerIds($0.asList ?? []) })
            guard !ids.isEmpty else { update([:]); return {} }
            values = engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init))) |> map { peers in
                .record(peers.reduce(into: [:]) { names, item in if let peer = item.value { names[String(item.key.toInt64())] = .string(peer._asPeer().compactDisplayTitle) } })
            }
        case let .storyAlbums(peer):
            guard let id = Int64(peer) else { update([:]); return {} }
            let list = PeerStoryListContext(account: context.account, peerId: EnginePeer.Id(id), isArchived: false, folderId: nil)
            values = list.state |> map { [list] state in
                withExtendedLifetime(list) { ["peer": .string(peer), "items": .list(state.availableFolders.map { ["id": .string(String($0.id)), "title": .string($0.title)] })] }
            }
        default: return {}
        }
        return (values |> deliverOnMainQueue).start(next: update).dispose
    }

    public func perform(_ request: LoomActionRequest, call: LoomCall) {
        let engine = context.engine
        switch request.fields {
        case let .savePostPreferences(privacy): if mode != "settings" { StoryAudiences(privacy).save(engine) }
        case let .checkStorySender(peer):
            guard let id = Int64(peer).map(EnginePeer.Id.init) else { return }
            answer("senderChecked", call, engine.messages.checkStoriesUploadAvailability(target: .peer(id)) |> map { availability in
                if case .channelBoostRequired = availability { return [.string(peer), "boost"] }
                return [.string(peer)] + (storyRefusal(availability, count: 0) ?? ["available"])
            }, fallback: [.string(peer), "unavailable"])
        case let .postStory(privacy, caption, entities, period, albums):
            answer("submitted", call, submit(StoryAudiences(privacy), caption: ChatTextRecords.state(caption, .list(entities)), period: period, folders: albums.compactMap { Int64($0.text) }.sorted()), fallback: ["error"])
        case .cancelStoryPost: posting.set(nil)
        default: break
        }
    }

    public func write(_ request: LoomWriteRequest, call: LoomCall) {
        let engine = context.engine
        switch request.fields {
        case let .showSenderBoost(peer):
            guard let id = Int64(peer).map(EnginePeer.Id.init) else { return call.fail("cancelled") }
            call.complete(combineLatest(queue: .mainQueue(), engine.peers.getChannelBoostStatus(peerId: id), engine.peers.getMyBoostStatus()) |> take(1), value: { [weak self] stats, status in
                if let self, let stats, let peer = images?.peer(id), let screen {
                    LoomScreens.present("boosts.overview", context: context, native: ["peer": peer, "boosts": stats, "myStatus": status as Any, "infoOnly": true, "source": BoostChannelSource.story, "theme": theme], window: bestWindow(context, screen))
                }
                return .null
            })
        case .friendsAudience: call.complete(refreshedCloseFriends(), value: idList)
        case .blockedAudience:
            call.complete(currentBlocked() |> beforeNext { [weak self] in self?.hiddenFrom = Set($0) }, value: idList)
        case let .saveAudience(list, ids):
            let ids = peerIds(ids), added = ids.filter { !hiddenFrom.contains($0) }, removed = hiddenFrom.subtracting(ids)
            let saving: Signal<Never, Void>
            if list == "friends" {
                let shown = storedFriends |> take(1) |> ignoreValues |> castError(Void.self)
                saving = engine.privacy.updateCloseFriends(peerIds: ids) |> mapError { _ in } |> afterCompleted { Self.closeFriendsStored.set(.single(())) } |> then(shown)
            } else if added.isEmpty, removed.isEmpty { return call.reply(.null) } else {
                saving = currentBlocked() |> mapToSignal { [blocked] in blocked.updatePeerIds($0.filter { !removed.contains($0) } + added) |> mapError { _ in } }
            }
            call.complete(saving)
        default: call.fail("unsupported")
        }
    }

    private func refreshedCloseFriends() -> Signal<[EnginePeer.Id], UpdatedRemotePeerError> {
        let engine = context.engine, friends = TelegramEngine.EngineData.Item.Contacts.CloseFriends()
        return engine.data.get(friends) |> castError(UpdatedRemotePeerError.self) |> mapToSignal { current -> Signal<[EnginePeer.Id], UpdatedRemotePeerError> in
            let references = current.compactMap { PeerReference($0._asPeer()) }
            guard references.count == current.count else { return .fail(.generic) }
            return combineLatest(references.map { engine.peers.updatedRemotePeer(peer: $0) })
            |> mapToSignal { _ in engine.data.get(friends) |> castError(UpdatedRemotePeerError.self) |> map { $0.map(\.id) } }
        }
    }

    private func currentBlocked() -> Signal<[EnginePeer.Id], Void> {
        let list = BlockedPeersContext(account: context.account, subject: .stories)
        return list.state |> deliverOnMainQueue |> filter { state in
            if !state.isLoadingMore, state.canLoadMore { list.loadMore() }
            return !state.isLoadingMore && !state.canLoadMore
        } |> take(1) |> castError(Void.self) |> mapToSignal { $0.totalCount == $0.peers.count ? .single($0.peers.map(\.peerId)) : .fail(()) }
    }

    private func answer(_ event: String, _ call: LoomCall, _ signal: Signal<[Value], NoError>, fallback: [Value]) {
        let current = MetaDisposable()
        posting.set(current)
        current.set((signal |> then(.single(fallback)) |> take(1) |> deliverOnMainQueue).start(next: { call.send(event, $0) }))
    }

    private func account() -> Signal<Value, NoError> {
        let engine = context.engine, own = context.peerId
        let channels = engine.peers.channelsForStories() |> mapToSignal { peers in
            engine.data.subscribe(EngineDataMap(peers.map { TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: $0.id) })) |> map { counts in peers.map { ($0, counts[$0.id].flatMap { $0 }) } }
        }
        let ownPeer = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: own)), closeFriends = Self.closeFriendsStored.get() |> mapToSignal { [storedFriends] in storedFriends }
        let limits = engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: context.isPremium))
        return combineLatest(queue: .mainQueue(), ownPeer, .single([]) |> then(channels), blocked.state, closeFriends, HiddenChatsContext.context(for: context.account).visibility, limits)
        |> map { [images] ownPeer, channels, blocked, friends, visibility, limits in
            let senders = (ownPeer.map { [($0, nil)] } ?? []) + channels.filter { visibility.isVisible($0.0.id) && $0.0.id != ownPeer?.id }
            images?.update(senders.map { $0.0._asPeer() })
            let hidden = visibility.hiddenPeerIds.filter { !visibility.allowsActivity(from: $0) }
            return ["self": .string(String(own.toInt64())), "senders": .list(senders.map { peer, subscribers in
                        let chat = peer._asPeer(), kind = chat.isUser ? "user" : chat.isGroup || chat.isSupergroup ? "group" : "channel"
                        return .record(storySender(peer).merging(["kind": .string(kind), "subscribers": subscribers.map(Value.int) ?? .null]) { $1 })
                    }), "friends": .list(friends.map { peer in
                        ["id": .string(String(peer.id.toInt64())), "name": visibility.allowsActivity(from: peer.id) ? .string(peer._asPeer().compactDisplayTitle) : .null]
                    }), "hidden": .record(hidden.reduce(into: [:]) { $0[String($1.toInt64())] = true }),
                    "blocked": idList(blocked.peers.map(\.peerId)), "captionLimit": .integer(limits.maxStoryCaptionLength)]
        }
    }

    private func submit(_ audiences: StoryAudiences, caption: ChatTextInputState, period: Int, folders: [Int64]) -> Signal<[Value], NoError> {
        let context = self.context, engine = context.engine, own = context.peerId, audience = audiences.selected
        let poster = audiences.sender ?? own, target: Stories.PendingTarget = poster == own ? .myStories : .peer(poster)
        switch reason {
        case let .settings(story):
            guard story.peerId == nil || story.peerId == own else { return .single(["error"]) }
            let id = story.storyItem.id, opened = newerAudience ?? story.storyItem.privacy
            if let opened, audience.matches(opened) { return .single(["same"]) }
            return engine.messages.getStory(peerId: own, id: id) |> take(1) |> deliverOnMainQueue |> mapToSignal { [weak self] story -> Signal<[Value], NoError> in
                guard let now = story?.privacy else { return .single(["failed"]) }
                guard let laid = audience.laid(over: now, since: opened ?? now) else {
                    self?.newerAudience = now
                    return .single(["changed", StoryAudiences.rule(now)])
                }
                if laid.matches(now) { return .single(["ok"]) }
                return engine.messages.editStoryPrivacy(id: id, privacy: laid) |> map { _ -> [Value] in } |> then(.single(["ok"])) |> `catch` { _ in .single(["failed"]) }
            }
        case .share, .upload:
            guard let media = story.map({ EngineStoryInputMedia.existing(media: $0.storyItem.media._asMedia()) }) ?? uploadMedia() else { return .single(["error"]) }
            let item = story?.storyItem, music = item?.music?._asMedia() as? TelegramMediaFile
            let forward = item.flatMap { item in story?.peerId.map { Stories.PendingForwardInfo(peerId: $0, storyId: item.id, isModified: false) } }
            return engine.messages.checkStoriesUploadAvailability(target: target) |> take(1) |> deliverOnMainQueue |> map { availability in
                if let refusal = storyRefusal(availability, count: 1) { return refusal }
                storyAgentCaption(context: context, target: target, textState: caption) { text in
                    _ = reportRefusal(of: engine.messages.uploadStory(target: target, media: media, mediaAreas: [], text: text, entities: caption.messageTextEntities(), pin: audiences.archive, privacy: audience,
                                                                      isForwardingDisabled: audiences.isForwardingDisabled, period: 24 * 60 * 60, randomId: Int64.random(in: .min ... .max), forwardInfo: forward, folders: [], music: music, price: nil), to: poster, context: context).startStandalone()
                }
                return ["ok"]
            }
        case let .create(submission):
            let count = submission.captions.count
            return engine.messages.checkStoriesUploadAvailability(target: target) |> take(1) |> deliverOnMainQueue |> mapToSignal { [weak self] availability -> Signal<[Value], NoError> in
                if let refusal = storyRefusal(availability, count: count) { return .single(refusal) }
                guard let self else { return .complete() }
                return prepare(submission, caption) |> take(1) |> deliverOnMainQueue |> mapToSignal { media -> Signal<[Value], NoError> in
                    guard let media, media.count == count, !media.isEmpty else { return .single(["preparation"]) }
                    let groupId = Int32.random(in: 2000000 ..< Int32.max)
                    let uploads = media.enumerated().map { index, item in
                        reportRefusal(of: engine.messages.uploadStory(target: target, media: item.0, mediaAreas: item.1, text: item.2, entities: item.3, pin: audiences.archive, privacy: audience,
                                                                      isForwardingDisabled: audiences.isForwardingDisabled, period: period * 3600, randomId: Int64.random(in: .min ... .max), forwardInfo: nil, folders: folders, music: nil,
                                                                      uploadInfo: count > 1 ? StoryUploadInfo(groupingId: groupId, index: Int32(index), total: Int32(count)) : nil, price: nil), to: poster, context: context)
                    }
                    return Signal { subscriber in
                        _ = (combineLatest(uploads) |> take(1) |> deliverOnMainQueue).startStandalone(next: { _ in subscriber.putNext(["ok"]) }, completed: { subscriber.putCompletion() })
                        return EmptyDisposable
                    }
                }
            }
        }
    }

    private func prepare(_ submission: StoryCreationSubmission, _ caption: ChatTextInputState) -> Signal<[(EngineStoryInputMedia, [MediaArea], String, [MessageTextEntity])]?, NoError> {
        let account = context.account
        return submission.render() |> mapToSignal { media -> Signal<[(EngineStoryInputMedia, [MediaArea], String, [MessageTextEntity])]?, NoError> in
            guard let media, media.count == submission.captions.count, !media.isEmpty else { return .single(nil) }
            return combineLatest(media.map { $0.prepareUpload(account: account) }) |> deliverOnMainQueue |> map { inputs in
                let prepared = inputs.compactMap { $0 }
                guard prepared.count == media.count else { return nil }
                return prepared.enumerated().map { index, input in
                    let source = index == 0 ? caption : submission.captions[index].textInputState(), text = source.inputText, existingEntities = source.messageTextEntities()
                    let mentions = mentionEntities(in: text).filter { mention in StoryCaptionMention.isWholeUsername(in: text, range: mention.range) && !existingEntities.contains { $0.range.overlaps(mention.range) } }
                    return (input, media[index].mediaAreas, text, existingEntities + mentions)
                }
            }
        }
    }

    private func uploadMedia() -> EngineStoryInputMedia? {
        switch reason {
        case let .upload(.image(image), _):
            guard let representation = image.representations.last,
                  let resource = representation.resource as? LocalFileReferenceMediaResource,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: resource.localFilePath)) else { return nil }
            return .image(dimensions: representation.dimensions, data: data, stickers: [])
        case let .upload(.file(file), _):
            return .video(dimensions: file.dimensions ?? .init(.zero), duration: file.duration ?? 0, resource: file.resource, firstFrameFile: nil, stickers: [], coverTime: nil)
        default: return nil
        }
    }

    private func showEmoji(view: any LoomPageView) {
        guard let anchor = view.popoverAnchor(id: "emoji"), let popover = emojiPopover ?? StoriesHooks.makeStoryEmojiPopover(context, presentation) else { return }
        emojiPopover = popover
        popover.show(for: anchor) { [weak view] text in
            (view?.firstTextInputResponder().flatMap(ChatInputTextView.owner(of:))?.delegate as? InputEditingSession)?.insertText(text)
        }
    }
}

private func idList(_ ids: [EnginePeer.Id]) -> Value { .list(ids.map { .string(String($0.toInt64())) }) }
private func peerIds(_ values: [Value]) -> [EnginePeer.Id] { values.compactMap { Int64($0.text).map(EnginePeer.Id.init) } }

extension EngineStoryPrivacy {
    func matches(_ other: Self) -> Bool { base == other.base && Set(additionallyIncludePeers) == Set(other.additionallyIncludePeers) }

    func laid(over now: Self, since opened: Self) -> Self? {
        if matches(opened) || matches(now) { return now }
        if now.matches(opened) { return self }
        guard base == opened.base, base == now.base else { return nil }
        return .init(base: base, additionallyIncludePeers: additionallyIncludePeers.laid(over: now.additionallyIncludePeers, since: opened.additionallyIncludePeers))
    }
}

struct StoryAudiences: Codable {
    private struct Saved: Codable { let privacy: Data? }
    private static let storageKey: EngineDataBuffer = {
        let key = EngineDataBuffer(length: 4)
        key.setInt32(0, value: 0)
        return key
    }()
    let sendAsPeerId: Int64?, privacyEveryone: EngineStoryPrivacy, privacyContacts: EngineStoryPrivacy
    let privacyFriends: EngineStoryPrivacy, privacyNobody: EngineStoryPrivacy, selectedPrivacy: EngineStoryPrivacy.Base, disableForwarding: Bool?, archive: Bool
    var isForwardingDisabled: Bool { disableForwarding ?? false }
    var sender: EnginePeer.Id? { sendAsPeerId.map(EnginePeer.Id.init) }
    var selected: EngineStoryPrivacy {
        switch selectedPrivacy {
        case .everyone: return privacyEveryone
        case .contacts: return privacyContacts
        case .closeFriends: return privacyFriends
        case .nobody: return privacyNobody
        }
    }

    static func key(_ base: EngineStoryPrivacy.Base) -> String { base == .closeFriends ? "friends" : base == .nobody ? "selected" : "\(base)" }
    static func rule(_ privacy: EngineStoryPrivacy) -> Value { ["base": .string(key(privacy.base)), "peers": idList(privacy.additionallyIncludePeers)] }

    init(_ fields: LoomRecord) {
        let audiences = fields["audiences"]
        func rule(_ base: EngineStoryPrivacy.Base) -> EngineStoryPrivacy {
            guard case let .record(lists)? = audiences else { return .init(base: base, additionallyIncludePeers: []) }
            return .init(base: base, additionallyIncludePeers: peerIds(lists[Self.key(base)]?.asList ?? []))
        }
        sendAsPeerId = fields["sendAs"].flatMap { Int64($0.text) }
        (privacyEveryone, privacyContacts, privacyFriends, privacyNobody) = (rule(.everyone), rule(.contacts), rule(.closeFriends), rule(.nobody))
        selectedPrivacy = [.contacts, .closeFriends, .nobody].first { Self.key($0) == fields["selected"]?.text } ?? .everyone
        (disableForwarding, archive) = (fields["screenshots"]?.isTruthy != true, fields["pin"]?.isTruthy == true)
    }

    var record: Value {
        let rules = [privacyEveryone, privacyContacts, privacyFriends, privacyNobody]
        return ["sendAs": .string(sendAsPeerId.map(String.init) ?? ""), "selected": .string(Self.key(selectedPrivacy)), "forwardingDisabled": .bool(isForwardingDisabled), "pin": .bool(archive),
                "audiences": .record(rules.reduce(into: [:]) { $0[Self.key($1.base)] = idList($1.additionallyIncludePeers) })]
    }

    static func saved(_ engine: TelegramEngine) -> Signal<StoryAudiences?, NoError> {
        engine.data.get(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.storyPostState, id: storageKey)) |> map { entry in
            entry?.get(Saved.self)?.privacy.flatMap { try? JSONDecoder().decode(StoryAudiences.self, from: $0) }
        }
    }
    func save(_ engine: TelegramEngine) {
        _ = engine.itemCache.put(collectionId: ApplicationSpecificItemCacheCollectionId.storyPostState, id: Self.storageKey, item: Saved(privacy: try? JSONEncoder().encode(self))).startStandalone()
    }
}
