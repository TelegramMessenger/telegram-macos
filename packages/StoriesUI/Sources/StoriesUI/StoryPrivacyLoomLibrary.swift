import AlertsUI
import Cocoa
import ChatUI
import EntertainmentUI
import AvatarUI
import HiddenChats
import InputDataUI
import InputTextView
import InputView
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SelectPeersUI
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

func storyAgentCaption(context: any AccountContextProtocol, target: Stories.PendingTarget, textState: ChatTextInputState, upload: @escaping (String) -> Void) {
    let peerId: PeerId
    switch target {
    case let .peer(id):
        peerId = id
    default:
        peerId = context.peerId
    }
    guard textState.messageTextEntities().isEmpty, !textState.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let rewrite = ChatAgentHooks.shared.transform?(peerId, .story, textState.inputText) else {
        upload(textState.inputText)
        return
    }
    _ = (rewrite |> take(1) |> deliverOnMainQueue).start(next: { text in
        upload(text)
    })
}

enum StoryPrivacyLoomLibrary {
    struct Screen {
        let state: [String: Value]
        let meta: [String: Value]
        let libraries: LoomLibraries
        let images: LoomPeerAvatars
    }

    static func make<Context: AccountContextProtocol>(context: Context, presentation: TelegramPresentationTheme, reason: StoryPrivacyReason, text: String?, initialCaption: Updated_ChatTextInputState?, periodHours: Int) -> Screen {
        let session = Session(context: context, presentation: presentation, reason: reason)
        let libraries = LoomLibraries([LoomTelegramLibraries.storyPrivacy])
        let preview = session.preview()
        let caption = initialCaption?.textInputState()
        let isSettings = session.mode == "settings"
        let images = session.images(preview: preview)
        let state: [String: Value] = [
            "mode": .string(session.mode),
            "period": .int(periodHours),
            "caption": .string(caption?.inputText ?? text ?? ""),
            "entities": LoomRichText.records(caption?.attributes ?? []),
            "otherCaptions": .list(session.otherCaptions.map(Value.string)),
            "previewAuthor": preview.map { .record(peerRecord($0.peer)) } ?? .null,
            "previewImage": .string(preview?.item == nil ? "" : LoomMediaImages.name("storyPrivacy")),
            "repostIcon": .string(session.repostIcon),
            "emojiIcon": .string(session.emojiIcon),
        ]

        libraries.implementSource("storyPrivacy.saved") { _, _, update in
            let disposable = (storyPosterState(engine: context.engine) |> take(1) |> deliverOnMainQueue).start(next: { saved in
                update(session.saved(saved?.privacy))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("storyPrivacy.account") { _, _, update in
            session.watchAccount(avatars: images, update: update)
        }
        libraries.implementSource("storyPrivacy.names") { args, _, update in
            let ids = Set(record(args[0]).values.flatMap { peerIds($0) })
            guard !ids.isEmpty else { update(.record([:])); return {} }
            let data = context.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
            let disposable = (data |> deliverOnMainQueue).start(next: { peers in
                update(.record(peers.reduce(into: [:]) { names, item in
                    if let peer = item.value {
                        names[peerKey(item.key)] = .string(peer._asPeer().compactDisplayTitle)
                    }
                }))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("storyPrivacy.albums") { args, _, update in
            guard let id = peerId(args[0]) else { update(.record([:])); return {} }
            let list = PeerStoryListContext(account: context.account, peerId: id, isArchived: false, folderId: nil)
            let disposable = (list.state |> deliverOnMainQueue).start(next: { state in
                update(.record(["peer": .string(peerKey(id)), "items": .list(state.availableFolders.map {
                    .record(["id": .string(String($0.id)), "title": .string($0.title)])
                })]))
            })
            return { withExtendedLifetime(list) { disposable.dispose() } }
        }
        libraries.implementAction("storyPrivacy.persist") { args, _ in
            guard !isSettings else { return }
            let privacy = decodePrivacy(args[0])
            _ = updateStoryPosterStateInteractively(engine: context.engine) { _ in .init(privacy: privacy) }.startStandalone()
        }
        libraries.implementAction("storyPrivacy.chooseSender") { args, call in
            session.chooseSender(current: args[1].text, call: call, event: args[0].text)
        }
        libraries.implementAction("storyPrivacy.checkSender") { args, call in
            let event = args[0].text
            let key = args[1]
            guard let id = peerId(key) else { call.send(event, [key, .string("unavailable")]); return }
            let availability = context.engine.messages.checkStoriesUploadAvailability(target: .peer(id))
            session.run(availability |> map { availability in
                switch availability {
                case .available: return [key, .string("available")]
                case .channelBoostRequired: return [key, .string("boost")]
                default: return [key, .string("unavailable")]
                }
            }, call: call, event: event, fallback: [key, .string("unavailable")])
        }
        libraries.implementAction("storyPrivacy.openBoost") { args, call in
            guard let id = peerId(args[0]), let peer = images.peer(id) else { return }
            let window = session.window(call)
            let stats = combineLatest(context.engine.peers.getChannelBoostStatus(peerId: id), context.engine.peers.getMyBoostStatus())
            session.boost.set((showModalProgress(signal: stats, for: window) |> take(1) |> deliverOnMainQueue).start(next: { stats, status in
                if let stats {
                    AppActions.perform(.featureShowBoostInfo, context, (window, peer, stats, status, .story, nil))
                }
            }))
        }
        libraries.implementAction("storyPrivacy.pick") { args, call in
            let behavior = SelectContactsBehavior(settings: [.contacts, .remote, .excludeBots], customTheme: { .initialize(presentation) })
            let pick = selectModalPeers(window: session.window(call), context: context, title: args[1].text, behavior: behavior, selectedPeerIds: Set(peerIds(args[2])))
            session.run(pick |> map { [idList($0)] }, call: call, event: args[0].text, fallback: [.null])
        }
        libraries.implementAction("storyPrivacy.loadBlocked") { args, call in
            let blocked = session.blocked
            let load = blocked.state |> deliverOnMainQueue |> filter { state in
                if !state.isLoadingMore, state.canLoadMore { blocked.loadMore() }
                return !state.isLoadingMore && !state.canLoadMore
            } |> take(1) |> map { state -> [Value] in
                guard state.totalCount == state.peers.count else { return [.null, .bool(true)] }
                return [idList(state.peers.map(\.peerId)), .bool(false)]
            }
            session.runProgress(load, call: call, event: args[0].text, fallback: [.null, .bool(false)])
        }
        libraries.implementAction("storyPrivacy.saveList") { args, call in
            let ids = peerIds(args[2])
            let save = args[1].text == "friends"
                ? outcome(context.engine.privacy.updateCloseFriends(peerIds: ids))
                : outcome(session.blocked.updatePeerIds(ids))
            session.runProgress(save, call: call, event: args[0].text, fallback: [.string("cancelled")])
        }
        libraries.implementAction("storyPrivacy.emoji") { args, call in
            session.showEmoji(call: call, id: args[0].text)
        }
        libraries.implementAction("storyPrivacy.submit") { args, call in
            let privacy = decodePrivacy(args[1])
            let caption = LoomRichText.state(args[2].text, args[3])
            let folders = (args[5].asList ?? []).compactMap { Int64($0.text) }.sorted()
            let submit = session.submit(privacy: privacy, caption: caption, period: args[4].asInt ?? 24, folders: folders)
            session.run(submit, call: call, event: args[0].text, fallback: [.string("error")])
        }
        libraries.implementAction("storyPrivacy.cancel") { _, _ in
            session.cancel()
        }

        return Screen(state: state, meta: ["analytics": .string(isSettings ? "stories.privacy" : "stories.post")], libraries: libraries, images: images)
    }

    private static func record(_ value: Value?) -> LoomRecord {
        if case let .record(record)? = value { return record }
        return [:]
    }

    private static func peerKey(_ id: PeerId) -> String {
        String(id.toInt64())
    }

    private static func peerId(_ value: Value?) -> PeerId? {
        value.flatMap { Int64($0.text) }.map { PeerId($0) }
    }

    private static func peerIds(_ value: Value?) -> [PeerId] {
        (value?.asList ?? []).compactMap { peerId($0) }
    }

    private static func idList(_ ids: [PeerId]) -> Value {
        .list(ids.map { .string(peerKey($0)) })
    }

    private static func peerRecord(_ peer: EnginePeer) -> LoomRecord {
        ["id": .string(peerKey(peer.id)), "title": .string(peer._asPeer().displayTitle), "avatar": .string(LoomPeerAvatars.name(peer.id))]
    }

    private static func key(_ base: EngineStoryPrivacy.Base) -> String {
        switch base {
        case .everyone: return "everyone"
        case .contacts: return "contacts"
        case .closeFriends: return "friends"
        case .nobody: return "selected"
        }
    }

    private static func encodePrivacy(_ privacy: StoryPosterResultPrivacy) -> Value {
        .record([
            "sendAs": .string(privacy.sendAsPeerId.map(peerKey) ?? ""),
            "selected": .string(key(privacy.selectedPrivacy)),
            "audiences": .record([
                "everyone": idList(privacy.privacyEveryone.additionallyIncludePeers),
                "contacts": idList(privacy.privacyContacts.additionallyIncludePeers),
                "friends": idList(privacy.privacyFriends.additionallyIncludePeers),
                "selected": idList(privacy.privacyNobody.additionallyIncludePeers),
            ]),
            "screenshots": .bool(!privacy.isForwardingDisabled),
            "pin": .bool(privacy.pin),
        ])
    }

    private static func decodePrivacy(_ value: Value) -> StoryPosterResultPrivacy {
        let fields = record(value)
        let audiences = record(fields["audiences"])
        let base: EngineStoryPrivacy.Base
        switch fields["selected"]?.text {
        case "contacts": base = .contacts
        case "friends": base = .closeFriends
        case "selected": base = .nobody
        default: base = .everyone
        }
        return .init(sendAsPeerId: peerId(fields["sendAs"]),
                     privacyEveryone: .init(base: .everyone, additionallyIncludePeers: peerIds(audiences["everyone"])),
                     privacyContacts: .init(base: .contacts, additionallyIncludePeers: peerIds(audiences["contacts"])),
                     privacyFriends: .init(base: .closeFriends, additionallyIncludePeers: peerIds(audiences["friends"])),
                     privacyNobody: .init(base: .nobody, additionallyIncludePeers: peerIds(audiences["selected"])),
                     selectedPrivacy: base, isForwardingDisabled: fields["screenshots"]?.isTruthy != true, pin: fields["pin"]?.isTruthy == true)
    }

    private static func selectedPrivacy(_ privacy: StoryPosterResultPrivacy) -> EngineStoryPrivacy {
        switch privacy.selectedPrivacy {
        case .everyone: return privacy.privacyEveryone
        case .contacts: return privacy.privacyContacts
        case .closeFriends: return privacy.privacyFriends
        case .nobody: return privacy.privacyNobody
        }
    }

    private static func outcome<E>(_ signal: Signal<Never, E>) -> Signal<[Value], NoError> {
        Signal { subscriber in
            signal.start(error: { _ in
                subscriber.putNext([.string("failed")])
                subscriber.putCompletion()
            }, completed: {
                subscriber.putNext([.string("ok")])
                subscriber.putCompletion()
            })
        }
    }

    private final class Session<Context: AccountContextProtocol> {
        let context: Context
        let presentation: TelegramPresentationTheme
        let reason: StoryPrivacyReason
        let blocked: BlockedPeersContext
        let boost = MetaDisposable()
        private let request = MetaDisposable()
        private var senders: [SendAsPeer] = []
        private var emojiController: ViewController?
        private let emojiPanel = EmojiesPanel()
        private var emojiAnchor: Control?
        private var cancelled = false

        init(context: Context, presentation: TelegramPresentationTheme, reason: StoryPrivacyReason) {
            self.context = context
            self.presentation = presentation
            self.reason = reason
            blocked = BlockedPeersContext(account: context.account, subject: .stories)
        }

        deinit {
            request.dispose()
            boost.dispose()
            emojiAnchor?.removeFromSuperview()
        }

        var mode: String {
            switch reason {
            case .create: return "create"
            case .share: return "share"
            case .upload: return "upload"
            case .settings: return "settings"
            }
        }

        var otherCaptions: [String] {
            guard case let .create(submission) = reason else { return [] }
            return submission.captions.dropFirst().map { $0 ?? "" }
        }

        func window(_ call: LoomCall) -> Window {
            bestWindow(context, (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) })
        }

        func run(_ signal: Signal<[Value], NoError>, call: LoomCall, event: String, fallback: [Value]) {
            guard !cancelled else { return }
            let current = MetaDisposable()
            request.set(current)
            var replied = false
            current.set((signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] result in
                guard self?.cancelled == false else { return }
                replied = true
                call.send(event, result)
            }, completed: { [weak self] in
                guard self?.cancelled == false, !replied else { return }
                call.send(event, fallback)
            }))
        }

        func runProgress(_ signal: Signal<[Value], NoError>, call: LoomCall, event: String, fallback: [Value]) {
            let window = window(call)
            let cancellable = Signal<[Value], NoError> { subscriber in
                var finished = false
                let observed = signal |> afterDisposed {
                    if !finished { subscriber.putCompletion() }
                }
                return showModalProgress(signal: observed, for: window).start(next: { value in
                    finished = true
                    subscriber.putNext(value)
                }, completed: {
                    finished = true
                    subscriber.putCompletion()
                })
            }
            run(cancellable, call: call, event: event, fallback: fallback)
        }

        func cancel() {
            cancelled = true
            request.dispose()
            boost.dispose()
            emojiAnchor?.removeFromSuperview()
            emojiAnchor = nil
            emojiController = nil
        }

        func saved(_ saved: StoryPosterResultPrivacy?) -> Value {
            var privacy = saved ?? .init(sendAsPeerId: context.peerId, privacyEveryone: .init(base: .everyone, additionallyIncludePeers: []),
                                         privacyContacts: .init(base: .contacts, additionallyIncludePeers: []), privacyFriends: .init(base: .closeFriends, additionallyIncludePeers: []),
                                         privacyNobody: .init(base: .nobody, additionallyIncludePeers: []), selectedPrivacy: .everyone, isForwardingDisabled: false, pin: true)
            if case let .settings(story) = reason {
                privacy.sendAsPeerId = nil
                if let rule = story.storyItem.privacy {
                    privacy.selectedPrivacy = rule.base
                    switch rule.base {
                    case .everyone: privacy.privacyEveryone = rule
                    case .contacts: privacy.privacyContacts = rule
                    case .closeFriends: privacy.privacyFriends = rule
                    case .nobody: privacy.privacyNobody = rule
                    }
                }
            }
            return encodePrivacy(privacy)
        }

        func watchAccount(avatars: LoomPeerAvatars, update: @escaping (Value) -> Void) -> () -> Void {
            let account = context.account
            let ownPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
            let channels = context.engine.peers.channelsForStories() |> mapToSignal { [engine = context.engine] peers in
                engine.data.subscribe(EngineDataMap(peers.map(\.id).map(TelegramEngine.EngineData.Item.Peer.ParticipantCount.init)))
                |> map { counts in
                    peers.map { SendAsPeer(peer: $0, subscribers: counts[$0.id]?.flatMap { Int32($0) }, isPremiumRequired: false) }
                }
            }
            let closeFriends = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.CloseFriends())
            let limits = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: context.isPremium))
            let visibility = HiddenChatsContext.context(for: account).visibility
            let disposable = (combineLatest(ownPeer, .single([]) |> then(channels), blocked.state, closeFriends, visibility, limits) |> deliverOnMainQueue).start(next: { [weak self] ownPeer, channels, blocked, friends, visibility, limits in
                guard let self else { return }
                let own = ownPeer.map { [SendAsPeer(peer: $0, subscribers: nil, isPremiumRequired: false)] } ?? []
                self.senders = own + channels.filter { visibility.isVisible($0.peer.id) && $0.peer.id != ownPeer?.id }
                avatars.update(self.senders.map { $0.peer._asPeer() })
                let visibleFriends = friends.filter { visibility.allowsActivity(from: $0.id) }
                let hidden = visibility.hiddenPeerIds.subtracting(visibility.privatePeerIds ?? [])
                update(.record([
                    "self": .string(peerKey(self.context.peerId)),
                    "senders": .list(self.senders.map { .record(peerRecord($0.peer)) }),
                    "friends": idList(friends.map(\.id)),
                    "friendNames": .list(visibleFriends.map { .string($0._asPeer().compactDisplayTitle) }),
                    "hidden": .record(hidden.reduce(into: [:]) { $0[peerKey($1)] = .bool(true) }),
                    "blockedCount": .int(blocked.peers.filter { visibility.allowsActivity(from: $0.peerId) }.count),
                    "captionLimit": .int(Int(limits.maxStoryCaptionLength)),
                ]))
            })
            return { disposable.dispose() }
        }

        func chooseSender(current: String, call: LoomCall, event: String) {
            guard let view = call.origin as? LoomView, !senders.isEmpty else { return }
            var peers = senders
            if let index = peers.firstIndex(where: { peerKey($0.peer.id) == current }), index != 0 {
                peers.insert(peers.remove(at: index), at: 0)
            }
            let header = ContextMenuItem(L.storyPrivacy.contextPostAs)
            header.isEnabled = false
            view.showMenu([header] + peers.enumerated().map { index, peer in
                ContextSendAsMenuItem(peer: peer, context: context, isSelected: index == 0, handler: {
                    call.send(event, [.string(peerKey(peer.peer.id))])
                })
            })
        }

        var repostIcon: String { "storyPrivacy.repost." + presentation.colors.listGrayText.hexString }
        var emojiIcon: String { "storyPrivacy.emoji." + presentation.colors.darkGrayText.hexString }

        func images(preview: (peer: EnginePeer, item: LoomMediaImages.Item?)?) -> LoomPeerAvatars {
            let icons = LoomImagePipeline()
            let iconNames = ["Everyone", "Contacts", "CloseFriends", "SelectedUsers"]
            for name in iconNames {
                let image = NSImage(named: "Icon_StoryEditorPrivacy" + name)?.precomposed(zoom: 30.0 / 36.0)
                icons.register("storyPrivacy.icon." + name) { _, _, _, update in
                    update(image, true)
                    return nil
                }
            }
            let repost = TelegramThemeHooks.shared.image(.iconStoryRepostFrom).precomposed(presentation.colors.listGrayText)
            let emoji = presentation.icons.chatEntertainment
            for (name, image) in [(repostIcon, repost), (emojiIcon, emoji)] {
                icons.register(name) { _, _, _, update in
                    update(image, true)
                    return nil
                }
            }
            let media = LoomMediaImages(fallback: icons)
            if let preview, let item = preview.item {
                media.update(["storyPrivacy": item])
            }
            let avatars = LoomPeerAvatars(account: context.account, fallback: media, placeholderFont: { size in
                size.width == 16 ? .avatar(5) : .avatar(.text)
            })
            if let preview { avatars.update([preview.peer._asPeer()]) }
            return avatars
        }

        func preview() -> (peer: EnginePeer, item: LoomMediaImages.Item?)? {
            let peer: EnginePeer
            let media: Media
            let storyId: Int32?
            switch reason {
            case let .share(story):
                guard let author = story.peer else { return nil }
                peer = author
                guard !story.storyItem.isForwardingDisabled || author.id == context.peerId else { return (peer, nil) }
                media = story.storyItem.media._asMedia()
                storyId = story.storyItem.id
            case let .upload(upload, author):
                peer = author
                media = upload
                storyId = nil
            default:
                return nil
            }
            let account = context.account
            let reference = PeerReference(peer._asPeer())
            if let image = media as? TelegramMediaImage {
                let imageReference: ImageMediaReference = storyId.flatMap { id in reference.map { .story(peer: $0, id: id, media: image) } } ?? .standalone(media: image)
                return (peer, .init(media: image, dimensions: image.representations.first?.dimensions.size, signal: { scale in
                    chatMessagePhoto(account: account, imageReference: imageReference, toRepresentationSize: NSMakeSize(10000, 10000), scale: scale, autoFetchFullSize: true)
                }))
            }
            if let file = media as? TelegramMediaFile, file.isVideo {
                let fileReference: FileMediaReference = storyId.flatMap { id in reference.map { .story(peer: $0, id: id, media: file) } } ?? .standalone(media: file)
                return (peer, .init(media: file, dimensions: file.dimensions?.size, signal: { scale in
                    chatMessageVideo(account: account, fileReference: fileReference, scale: scale)
                }))
            }
            return (peer, nil)
        }

        func submit(privacy: StoryPosterResultPrivacy, caption: ChatTextInputState, period: Int, folders: [Int64]) -> Signal<[Value], NoError> {
            let engine = context.engine
            let target: Stories.PendingTarget = privacy.sendAsPeerId.flatMap { $0 == context.peerId ? nil : .peer($0) } ?? .myStories
            let audience = selectedPrivacy(privacy)
            switch reason {
            case let .settings(story):
                guard story.peerId == nil || story.peerId == context.peerId else { return .single([.string("error")]) }
                return outcome(engine.messages.editStoryPrivacy(id: story.storyItem.id, privacy: audience))
            case let .share(story):
                let forwarded = story.peerId.map { Stories.PendingForwardInfo(peerId: $0, storyId: story.storyItem.id, isModified: false) }
                return repost(target: target, media: .existing(media: story.storyItem.media._asMedia()), privacy: privacy,
                              caption: caption, forwardInfo: forwarded, music: story.storyItem.music?._asMedia() as? TelegramMediaFile)
            case let .upload(media, _):
                guard let input = uploadMedia(media) else { return .single([.string("error")]) }
                return repost(target: target, media: input, privacy: privacy, caption: caption, forwardInfo: nil, music: nil)
            case let .create(submission):
                let account = context.account
                return engine.messages.checkStoriesUploadAvailability(target: target) |> take(1) |> deliverOnMainQueue
                |> mapToSignal { availability -> Signal<[Value], NoError> in
                    switch availability {
                    case let .available(remaining) where remaining >= submission.captions.count:
                        let prepared = submission.render() |> mapToSignal { media -> Signal<([StoryCreationMedia], [EngineStoryInputMedia?])?, NoError> in
                            guard let media, media.count == submission.captions.count, !media.isEmpty else { return .single(nil) }
                            return combineLatest(media.map { $0.prepareUpload(account: account) }) |> map { (media, $0) }
                        }
                        return prepared |> take(1) |> deliverOnMainQueue |> mapToSignal { result -> Signal<[Value], NoError> in
                            guard let (media, preparedMedia) = result, preparedMedia.allSatisfy({ $0 != nil }) else {
                                return .single([.string("preparation")])
                            }
                            let groupId = Int32.random(in: 2000000 ..< Int32.max)
                            let uploads = preparedMedia.compactMap { $0 }.enumerated().map { index, input in
                                let uploadInfo = media.count > 1 ? StoryUploadInfo(groupingId: groupId, index: Int32(index), total: Int32(media.count)) : nil
                                let text = index == 0 ? caption.inputText : (media[index].caption ?? "")
                                let existingEntities = index == 0 ? caption.messageTextEntities() : []
                                let mentions = generateTextEntities(text, enabledTypes: [.mention]).filter { mention in
                                    StoryCaptionMention.isWholeUsername(in: text, range: mention.range)
                                        && !existingEntities.contains { $0.range.overlaps(mention.range) }
                                }
                                return engine.messages.uploadStory(target: target, media: input, mediaAreas: media[index].mediaAreas, text: text,
                                                                   entities: existingEntities + mentions, pin: privacy.pin, privacy: audience,
                                                                   isForwardingDisabled: privacy.isForwardingDisabled, period: period * 3600,
                                                                   randomId: arc4random64(), forwardInfo: nil, folders: folders, music: nil, uploadInfo: uploadInfo)
                            }
                            return Signal { subscriber in
                                _ = (combineLatest(uploads) |> take(1) |> deliverOnMainQueue).startStandalone(next: { _ in
                                    subscriber.putNext([.string("ok")])
                                }, completed: {
                                    subscriber.putCompletion()
                                })
                                return EmptyDisposable
                            }
                        }
                    case .premiumRequired: return .single([.string("premium")])
                    case .weeklyLimit: return .single([.string("weekly")])
                    case .monthlyLimit: return .single([.string("monthly")])
                    case let .available(remaining) where remaining > 0: return .single([.string("remaining"), .int(Int(remaining))])
                    case .expiringLimit, .available: return .single([.string("active")])
                    case .channelBoostRequired, .unknownLimit: return .single([.string("error")])
                    }
                }
            }
        }

        private func repost(target: Stories.PendingTarget, media: EngineStoryInputMedia, privacy: StoryPosterResultPrivacy, caption: ChatTextInputState, forwardInfo: Stories.PendingForwardInfo?, music: TelegramMediaFile?) -> Signal<[Value], NoError> {
            let context = self.context
            let audience = selectedPrivacy(privacy)
            return context.engine.messages.checkStoriesUploadAvailability(target: target) |> take(1) |> deliverOnMainQueue
            |> map { availability in
                switch availability {
                case .available:
                    storyAgentCaption(context: context, target: target, textState: caption) { text in
                        _ = context.engine.messages.uploadStory(target: target, media: media, mediaAreas: [], text: text, entities: caption.messageTextEntities(),
                                                                 pin: privacy.pin, privacy: audience, isForwardingDisabled: privacy.isForwardingDisabled,
                                                                 period: 24 * 60 * 60, randomId: arc4random64(), forwardInfo: forwardInfo, folders: [], music: music).startStandalone()
                    }
                    return [.string("ok")]
                case .premiumRequired:
                    return [.string("premium")]
                default:
                    return [.string("error")]
                }
            }
        }

        private func uploadMedia(_ media: Media) -> EngineStoryInputMedia? {
            if let image = media as? TelegramMediaImage, let representation = image.representations.last,
               let resource = representation.resource as? LocalFileReferenceMediaResource,
               let data = try? Data(contentsOf: URL(fileURLWithPath: resource.localFilePath)) {
                return .image(dimensions: representation.dimensions, data: data, stickers: [])
            }
            if let file = media as? TelegramMediaFile {
                return .video(dimensions: file.dimensions ?? .init(.zero), duration: file.duration ?? 0,
                              resource: file.resource, firstFrameFile: nil, stickers: [], coverTime: nil)
            }
            return nil
        }

        func showEmoji(call: LoomCall, id: String) {
            guard let view = call.origin as? LoomView, let element = view.element(id: id) else { return }
            let anchor = emojiAnchor ?? Control(frame: .zero)
            if anchor.superview !== view {
                anchor.userInteractionEnabled = false
                view.addSubview(anchor)
                emojiAnchor = anchor
            }
            anchor.frame = view.rect(of: element)
            guard let emoji = emojiController ?? EmojiesController(context, panel: emojiPanel, presentation: presentation, glassSurface: true) else { return }
            emojiController = emoji
            let interaction = EntertainmentInteractions(.emoji, peerId: context.peerId)
            let insert: (NSAttributedString) -> Void = { [weak view] text in
                var parent = (view?.firstTextInputResponder() as? NSView)?.superview
                while let candidate = parent {
                    if let input = candidate as? UITextView {
                        input.insertText(text)
                        return
                    }
                    parent = candidate.superview
                }
            }
            interaction.sendEmoji = { text, _ in insert(.init(string: text)) }
            interaction.sendAnimatedEmoji = { sticker, _, _, _, _ in
                let file = sticker.file._parse()
                insert(.makeAnimated(file, text: (file.customEmojiText ?? file.stickerText ?? clown).fixed))
            }
            emojiPanel.update(with: interaction, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
            showPopover(for: anchor, with: emoji)
        }
    }
}
