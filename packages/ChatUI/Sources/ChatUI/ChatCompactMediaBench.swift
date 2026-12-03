#if LOOM_BENCH
import Cocoa
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import CoreText

enum ChatCompactMediaBench {
    static let corpus = ProcessInfo.processInfo.environment["SCREENLAB_MEDIA_CORPUS"]
    static let reactions = ProcessInfo.processInfo.environment["SCREENLAB_MEDIA_REACTIONS"] == "1"

    static func attributes(_ index: Int32) -> [MessageAttribute] {
        guard reactions, let value = ChatBubbleCorpus.reactions(index, family: .reactions) else { return [] }
        return [value]
    }

    private static func family(_ index: Int32) -> String? {
        guard let corpus else { return nil }
        if corpus == "extended" || corpus == "open-media" || corpus == "group-mixed" {
            let members: [String]
            switch corpus {
            case "extended": members = ["caption-photo", "caption-video", "album", "music", "round", "caption-album"]
            case "group-mixed": members = ["file", "voice", "caption-photo", "video", "album", "music", "round", "caption-album"]
            default: members = ["caption-photo", "caption-video", "music", "round"]
            }
            return members[Int((index - 1) / 12) % members.count]
        }
        return corpus
    }

    static func groupingKey(_ index: Int32) -> Int64? {
        guard let kind = family(index), kind == "album" || kind == "caption-album" else { return nil }
        return ChatLoomDrawnVisualCorpus.groupingKey(index, family: .album)
    }

    static func outgoing(_ index: Int32) -> Bool? {
        groupingKey(index).map { $0.isMultiple(of: 2) }
    }

    static func text(_ index: Int32) -> String {
        let kind = family(index)
        if kind == "caption-album", ![4, 11].contains(ChatBubbleCorpus.position(index)) { return "" }
        guard kind == "caption-photo" || kind == "caption-video" || kind == "caption-album" else { return "" }
        switch index % 4 {
        case 0: return "Caption \(index)"
        case 1: return "A longer caption \(index) that wraps onto several lines with enough text to test the timestamp placement at a narrow width."
        case 2: return "Two lines \(index)\nunder the media"
        default: return "هذه رسالة مع تعليق طويل"
        }
    }

    static func media(_ index: Int32) -> [Media]? {
        guard let corpus = family(index) else { return nil }
        let family: ChatBubbleCorpus.Family
        switch corpus {
        case "album", "caption-album":
            return ChatLoomDrawnVisualCorpus.media(1 + (index - 1) % 48, family: .album)
        case "file": return ChatBubbleCorpus.audioMedia(index, family: .file)
        case "voice": return ChatBubbleCorpus.audioMedia(index, family: .voice)
        case "music": return ChatBubbleCorpus.audioMedia(index, family: .music)
        case "round": return ChatBubbleCorpus.audioMedia(index, family: .round)
        case "photo", "caption-photo": family = .photo
        case "video", "caption-video": family = .video
        case "gif": family = .gif
        default: family = [.photo, .video, .gif][Int(index % 3)]
        }
        if index % 5 == 0 { return [] }
        let seed = 1 + (index - 1) % 48
        switch family {
        case .photo: return [ChatLoomDrawnVisualCorpus.photo(seed, family: family)]
        case .video: return [ChatLoomDrawnVisualCorpus.video(seed, family: family)]
        case .gif: return [ChatLoomDrawnVisualCorpus.video(seed, family: family, gif: true)]
        default: return nil
        }
    }
}
#endif
