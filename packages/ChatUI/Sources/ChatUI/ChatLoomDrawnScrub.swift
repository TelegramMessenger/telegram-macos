import Cocoa
import AudioPlayerCore
import ChatModeTypes
import InstantPageRendering
import Postbox
import TelegramContext
import TelegramCore

enum ChatLoomDrawnScrub {
    static let prefix = "scrub:"
    private static let voiceKind = "voice"

    static func isScrubbable(_ id: String) -> Bool {
        id.hasPrefix(prefix)
    }

    static func voice(_ slot: String) -> String {
        prefix + voiceKind + ":" + slot
    }

    private static func kind(_ id: String) -> String? {
        guard isScrubbable(id) else { return nil }
        return id.dropFirst(prefix.count).split(separator: ":").first.map(String.init)
    }

    static func fraction(_ local: CGPoint, in frame: CGRect) -> CGFloat {
        guard frame.width > 0 else { return 0 }
        return min(max(local.x - frame.minX, 0), frame.width) / frame.width
    }

    static func seek(_ id: String, item: any ChatHistoryMessageRow, fraction: CGFloat) -> Bool {
        switch kind(id) {
        case voiceKind?:
            guard let parent = item.message, let controller = ChatMediaUIHooks.shared.getAudioPlayer(item.context),
                  let song = controller.currentSong else { return false }
            let richPrefix = voice("rt")
            var resource: MediaResourceId?
            if id.hasPrefix(richPrefix) {
                guard let index = Int(id.dropFirst(richPrefix.count)), let host = item as? any ChatLoomRichDocumentHost,
                      let file = host.richDocumentLayout.allMedias().first(where: { $0.index == index })?.media as? TelegramMediaFile else { return false }
                resource = file.resource.id
            }
            guard ChatLoomDrawnRichPlayback.matches(song, stableId: parent.chatStableId, resource: resource) else { return false }
            var paused = false
            if case .playing = song.state {
                _ = controller.pause()
                paused = true
            }
            controller.set(trackProgress: Float(fraction))
            return paused
        default:
            return false
        }
    }

    static func end(_ id: String, context: any AccountContextProtocol, resume: Bool) {
        switch kind(id) {
        case voiceKind?:
            if resume {
                _ = ChatMediaUIHooks.shared.getAudioPlayer(context)?.play()
            }
        default:
            break
        }
    }
}
