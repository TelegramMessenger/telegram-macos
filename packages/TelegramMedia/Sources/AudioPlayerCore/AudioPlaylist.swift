import Foundation
import FoundationUtils
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils

enum APPlaylistSource {
    case chat(EngineChatLocationInput, isScheduled: Bool, EngineMessage.Index?, [EngineRawMessage], voice: Bool)
    case profile(EnginePeer, ProfileSavedMusicContext, TelegramMediaFile?)
    case single(APSingleWrapper)

    var kind: APPlayback.Kind {
        switch self {
        case let .chat(_, _, _, _, voice): return voice ? .voice : .music
        case .profile: return .profile
        case .single: return .single
        }
    }

    static func queues(_ file: TelegramMediaFile, voice: Bool) -> Bool {
        voice ? file.isVoice || file.isInstantVideo : file.isMusicFile
    }

    struct Snapshot {
        let items: [APSongItem]
        let preferred: Int?
        let profile: ProfileSavedMusicContext.State?
        let updated: Bool
    }

    func snapshots(account: Account, filter: ((EngineRawMessage) -> Bool)?, moved: Signal<EngineMessage.Index, NoError>, original: EngineMessage.Index? = nil) -> Signal<Snapshot, NoError> {
        typealias Entries = ([APEntry], ProfileSavedMusicContext.State?)
        let input: Signal<Entries, NoError>
        let matches: (APEntry) -> Bool
        switch self {
        case .single: return .complete()
        case let .profile(peer, context, selected):
            let reference = PeerReference(peer)
            matches = { entry in selected.map { entry.isEqual(to: $0) } ?? false }
            input = context.state |> map { state in
                let files = state.files.isEmpty && state.count == nil ? selected.map { [$0] } ?? [] : state.files
                let entries = files.enumerated().map { index, file -> APEntry in
                    let ref: FileMediaReference = reference.map { .savedMusic(peer: $0, media: file) } ?? .standalone(media: file)
                    return .savedMusic(ref, Int32(index))
                }
                return (entries, state)
            }
        case let .chat(location, isScheduled, index, messages, voice):
            matches = { $0.index == index }
            if !messages.isEmpty {
                input = .single((messages.map(APEntry.song), nil))
                break
            }
            func view(_ anchor: EngineMessageHistoryAnchorIndex, count: Int, keeping id: EngineMessage.Id? = nil) -> Signal<EngineRawMessageHistoryView, NoError> {
                account.viewTracker.aroundMessageHistoryViewForLocation(location, index: anchor, anchorIndex: anchor, count: count, fixedCombinedReadStates: nil, tag: .tag(voice ? .voiceOrInstantVideo : .music), orderStatistics: [], additionalData: [], keepingMessageIdsUnderHoles: id.map { [$0] } ?? []) |> map { $0.0 }
            }
            let anchors = .single(original ?? index) |> then(moved |> map(Optional.init)) |> distinctUntilChanged
            let history = isScheduled ? account.viewTracker.scheduledMessagesViewForLocation(location, additionalData: []) |> map { $0.0.entries } : anchors |> mapToSignal { index in
                view(index.map(EngineMessageHistoryAnchorIndex.message) ?? .upperBound, count: 100, keeping: index?.id) |> mapToSignal { near in
                    guard (near.earlierId == nil) != (near.laterId == nil), let first = near.entries.first?.index, let last = near.entries.last?.index else { return .single(near.entries) }
                    return view(near.laterId == nil ? .lowerBound : .upperBound, count: 10) |> map { far in
                        far.entries.filter { $0.index < first } + near.entries + far.entries.filter { $0.index > last }
                    }
                }
            }
            input = (original == nil ? history |> delay(0.1, queue: .mainQueue()) : history) |> map { found in
                let messages = found.map(\.message).filter { filter?($0) ?? true }
                let entries = (voice ? messages : expandSharedMusicMessages(messages)).compactMap { message -> APEntry? in
                    guard let file = message.anyMedia as? TelegramMediaFile, Self.queues(file, voice: voice),
                          message.id.peerId.isSecretChat || !message.attributes.contains(where: { $0 is AutoclearTimeoutMessageAttribute }) else { return nil }
                    return .song(message)
                }
                return (entries, nil)
            }
        }

        var previous: [APEntry]?
        var items: [APSongItem] = []
        return input |> deliverOn(prepareQueue) |> map { entries, profile in
            let (removed, inserted, updated) = entryChanges(previous, right: entries, id: \.stableId, reversed: true) { APSongItem($0, account) }
            previous = entries
            for index in removed.reversed() { items.remove(at: index) }
            for (index, item) in inserted { items.insert(item, at: index) }
            for (index, item) in updated { items[index] = item }
            let preferred = entries.lastIndex(where: matches).map { entries.count - $0 - 1 }
            return Snapshot(items: items, preferred: preferred, profile: profile, updated: !updated.isEmpty)
        } |> deliverOnMainQueue
    }
}

public class APChatController: APController {
    public let chatLocationInput: EngineChatLocationInput
    public let messages: [EngineRawMessage]

    public init(context: any AccountContextProtocol, chatLocationInput: EngineChatLocationInput, isScheduled: Bool, index: EngineMessage.Index?, baseRate: Double = 1, volume: Float = 1, messages: [EngineRawMessage] = [], voice: Bool = false) {
        self.chatLocationInput = chatLocationInput
        self.messages = messages
        super.init(context: context, source: .chat(chatLocationInput, isScheduled: isScheduled, index, messages, voice: voice), streamable: !voice, baseRate: baseRate, volume: volume)
    }
}

public final class APChatMusicController: APChatController {}

public final class APSingleResourceController: APController {
    public let wrapper: APSingleWrapper

    public init(context: any AccountContextProtocol, wrapper: APSingleWrapper, streamable: Bool, baseRate: Double = 1, volume: Float = 1) {
        self.wrapper = wrapper
        super.init(context: context, source: .single(wrapper), streamable: streamable, baseRate: baseRate, volume: volume)
    }
}

public final class APProfileSavedController: APController {
    public let profileMusicContext: ProfileSavedMusicContext
    public let peer: EnginePeer

    public init(context: any AccountContextProtocol, peer: EnginePeer, profileMusicContext: ProfileSavedMusicContext, selectedFile: TelegramMediaFile? = nil, baseRate: Double = 1, volume: Float = 1) {
        self.peer = peer
        self.profileMusicContext = profileMusicContext
        super.init(context: context, source: .profile(peer, profileMusicContext, selectedFile), streamable: true, baseRate: baseRate, volume: volume)
    }
}
