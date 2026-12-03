import AudioPlayerCore
import ChatUI
import Cocoa
import FilePanels
import HiddenChats
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramUtils

enum SendAudioLoomLibrary {
    private enum Section: String {
        case saved, shared, search
    }

    private final class Tracks {
        var sections: [Section: [String: Message]] = [:]

        func records(_ messages: [Message], section: Section) -> [Value] {
            var tracks: [String: Message] = [:]
            let records: [Value] = messages.compactMap { message in
                guard let file = message.media.first as? TelegramMediaFile else { return nil }
                let id = "\(section.rawValue)_\(message.id.namespace)_\(message.id.id)_\(message.id.peerId.toInt64())"
                guard tracks[id] == nil else { return nil }
                tracks[id] = message
                let (title, performer) = file.musicText
                let artwork = peerMediaMusicArtworkResource(file).map { "send-audio-artwork:\(id):\($0.id.stringRepresentation)" } ?? ""
                let subtitle: String
                if performer.isEmpty {
                    subtitle = file.size.map { String.prettySized(with: $0) } ?? ""
                } else {
                    subtitle = file.duration.map { timerText(Int($0)) + " • " + performer } ?? performer
                }
                return .record([
                    "id": .string(id),
                    "title": .string(title),
                    "subtitle": .string(subtitle),
                    "resource": .string(file.resource.id.stringRepresentation),
                    "artwork": .string(artwork)
                ])
            }
            sections[section] = tracks
            return records
        }

        func message(_ id: String) -> Message? {
            guard let section = id.split(separator: "_", maxSplits: 1).first.flatMap({ Section(rawValue: String($0)) }) else { return nil }
            return sections[section]?[id]
        }
    }

    private final class LocalMessages {
        private var ids: [MediaId: Int32] = [:]

        func message(_ file: TelegramMediaFile, peerId: PeerId, tags: MessageTags) -> Message {
            let id = ids[file.fileId] ?? Int32(ids.count + 1)
            ids[file.fileId] = id
            let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: id)
            return Message(stableId: UInt32(id), stableVersion: 0, id: messageId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: tags, globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [file], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
    }

    static func make(context: any AccountContextProtocol, chatInteraction: ChatInteraction, audioPlayer: Signal<APController?, NoError>, fixture: SendAudioFixture? = nil) -> (libraries: LoomLibraries, media: LoomNativeControlFactory, images: LoomImagePipeline, onResult: (Value) -> Void) {
        let libraries = LoomLibraries([LoomTelegramLibraries.sendAudio])
        let tracks = Tracks()
        let localMessages = LocalMessages()
        let savedLoadMore = ValuePipe<Void>()
        let sharedLoadMore = ValuePipe<Void>()
        let searchLoadMore = ValuePipe<Void>()

        libraries.implementSource("sendAudio.browse") { _, _, update in
            func publish(saved: [Message], shared: [Message], loaded: Bool) {
                update(.record([
                    "saved": .list(tracks.records(saved, section: .saved)),
                    "shared": .list(tracks.records(shared, section: .shared)),
                    "loaded": .bool(loaded)
                ]))
            }
            if let fixture {
                publish(saved: fixture.saved, shared: fixture.shared, loaded: fixture.loaded)
                return {}
            }
            let savedMusic = ProfileSavedMusicContext(account: context.account, peerId: context.account.peerId)
            let shared = visibleMessages(context: context, query: "", loadMore: sharedLoadMore.signal())
            let loadMore = savedLoadMore.signal().start(next: { savedMusic.loadMore() })
            let disposable = (combineLatest(savedMusic.state, shared) |> deliverOnMainQueue).start(next: { saved, shared in
                let loaded: Bool
                switch saved.dataState {
                case .loading: loaded = false
                case .ready: loaded = shared != nil
                }
                let messages = saved.files.map { localMessages.message($0, peerId: context.account.peerId, tags: []) }
                publish(saved: messages, shared: shared ?? [], loaded: loaded)
            })
            return {
                disposable.dispose()
                loadMore.dispose()
            }
        }

        libraries.implementSource("sendAudio.search") { args, _, update in
            let query = args.first?.text ?? ""
            func publish(_ messages: [Message]?, query: String) {
                update(.record(["query": .string(query), "tracks": messages.map { .list(tracks.records($0, section: .search)) } ?? .null]))
            }
            tracks.sections[.search] = nil
            publish(nil, query: query)
            guard !query.isEmpty else { return {} }
            if let fixture {
                publish(fixture.results, query: query)
                return {}
            }
            let local = visibleMessages(context: context, query: query, loadMore: searchLoadMore.signal())
            let bot = botMusic(context: context, query: query, loadMore: searchLoadMore.signal())
            let disposable = (combineLatest(local, bot) |> deliverOnMainQueue).start(next: { local, bot in
                guard var results = local else { return }
                var ids = Set(results.map(\.id))
                for file in bot {
                    let message = localMessages.message(file, peerId: context.account.peerId, tags: [.music])
                    if ids.insert(message.id).inserted {
                        results.append(message)
                    }
                }
                publish(results, query: query)
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("sendAudio.playback") { _, _, update in
            let observer = SendAudioPlaybackObserver(update: update)
            let disposable = (audioPlayer |> deliverOnMainQueue).start(next: { observer.attach($0) })
            return {
                disposable.dispose()
                observer.attach(nil)
            }
        }
        libraries.implementAction("sendAudio.loadMore") { args, _ in
            if args.first?.isTruthy == true {
                searchLoadMore.putNext(())
            } else {
                savedLoadMore.putNext(())
                sharedLoadMore.putNext(())
            }
        }
        libraries.implementAction("sendAudio.preview") { args, _ in
            guard let id = args.first?.asString, let file = tracks.message(id)?.media.first as? TelegramMediaFile else { return }
            let hooks = PeerMediaUIHooks.shared
            if let player = hooks.getAudioPlayer(context), player.currentSong?.resource.id == file.resource.id {
                _ = player.playOrPause()
            } else {
                let (title, performer) = file.musicText
                let wrapper = APSingleWrapper(resource: file.resource, name: title, performer: performer, duration: file.duration, id: file.fileId, file: file)
                let player = APSingleResourceController(context: context, wrapper: wrapper, streamable: true)
                hooks.showInlineAudioPlayer(player, context)
                player.start()
            }
        }
        libraries.implementAction("sendAudio.pickFiles") { _, call in
            filePanel(with: ["mp3", "m4a", "aac", "flac", "ogg", "wav", "opus"], allowMultiple: true, for: context.window) { paths in
                if let paths, !paths.isEmpty {
                    call.send("filesSelected", [.list(paths.map(Value.string))])
                }
            }
        }

        let images = LoomImagePipeline()
        let prefix = "send-audio-artwork:"
        LoomMessageImages.register(images, prefix: prefix) { name, scale in
            let key = name.dropFirst(prefix.count).split(separator: ":", maxSplits: 1)
            guard let id = key.first, let message = tracks.message(String(id)),
                  let file = message.media.first as? TelegramMediaFile,
                  let resource = peerMediaMusicArtworkResource(file) else { return .single(nil) }
            let reference = peerMediaMusicArtworkReference(file, message: message, resource: resource)
            return .single(LoomMessageImages.file(account: context.account, reference: reference, scale: scale))
        }

        let media: LoomNativeControlFactory = { element, _ in
            guard element.style.image.hasPrefix("send-audio-bars:") else { return nil }
            return SendAudioPlaybackBars()
        }

        let onResult: (Value) -> Void = { result in
            guard case let .record(fields) = result else { return }
            if let paths = fields["paths"]?.asList {
                chatInteraction.showPreviewSender(paths.map { URL(fileURLWithPath: $0.text) }, true, nil)
            } else if let id = fields["track"]?.asString, let file = tracks.message(id)?.media.first as? TelegramMediaFile {
                chatInteraction.sendMedias([file], ChatTextInputState(), false, nil, false, nil, false, nil, false)
            }
        }
        return (libraries, media, images, onResult)
    }

    private static func visibleMessages(context: any AccountContextProtocol, query: String, loadMore: Signal<Void, NoError>) -> Signal<[Message]?, NoError> {
        let messages = peerMediaSearchMessages(loadMore: loadMore, request: { state in
            context.engine.messages.searchMessages(location: .general(scope: .everywhere, groupId: nil, tags: [.music], minDate: nil, maxDate: nil, folderId: nil, communityId: nil), query: query, state: state)
        })
        return combineLatest(messages, HiddenChatsContext.context(for: context.account).visibility) |> map { messages, visibility in
            messages?.filter { $0.media.first is TelegramMediaFile && visibility.isVisible($0) }
        }
    }

    private static func botMusic(context: any AccountContextProtocol, query: String, loadMore: Signal<Void, NoError>) -> Signal<[TelegramMediaFile], NoError> {
        guard query.count >= 3, let bot = context.appConfiguration.data?["music_search_username"] as? String, !bot.isEmpty else {
            return .single([])
        }
        return context.engine.peers.resolvePeerByName(name: bot, referrer: nil)
        |> mapToSignal { result -> Signal<[ChatContextResult], NoError> in
            guard case let .result(peer) = result else { return .complete() }
            guard let peer else { return .single([]) }
            return sendAudioBotSearchResults(loadMore: loadMore, request: { offset in
                context.engine.messages.requestChatContextResults(botId: peer.id, peerId: context.account.peerId, query: query, offset: offset)
                |> map { $0?.results }
                |> `catch` { _ -> Signal<ChatContextResultCollection?, NoError> in .single(nil) }
            })
        }
        |> map { results in
            results.compactMap { result in
                guard case let .internalReference(reference) = result else { return nil }
                return reference.file
            }
        }
    }
}

struct SendAudioFixture {
    var saved: [Message] = []
    var shared: [Message] = []
    var loaded = true
    var results: [Message]?
}

private final class SendAudioPlaybackObserver: NSObject, APDelegate {
    private weak var player: APController?
    private let update: (Value) -> Void
    private var last: Value?

    init(update: @escaping (Value) -> Void) {
        self.update = update
    }

    func attach(_ player: APController?) {
        if self.player !== player {
            self.player?.remove(listener: self)
            self.player = player
            player?.add(listener: self)
        }
        publish()
    }

    private func publish() {
        let value: Value
        if let song = player?.currentSong, song.state != .stoped {
            let playing: Bool
            if case .playing = song.state { playing = true } else { playing = false }
            value = .record(["resource": .string(song.resource.id.stringRepresentation), "playing": .bool(playing)])
        } else {
            value = .null
        }
        guard value != last else { return }
        last = value
        update(value)
    }

    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func songDidStartPlaying(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { publish() }
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) {}
    func audioDidCompleteQueue(for controller: APController, animated: Bool) { publish() }
}

private final class SendAudioPlaybackBars: LoomNativeControl {
    private let bars = PeerMediaPlayerAnimationView()
    var view: NSView { bars }

    init() {
        bars.isEventLess = true
        for case let bar as View in bars.subviews { bar.isEventLess = true }
        bars.layer?.cornerRadius = 20
        bars.layer?.masksToBounds = true
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        bars.isPlaying = element.style.image == "send-audio-bars:playing"
    }
}
