import Foundation
import Postbox
import TelegramCore
import LoomCore

struct NewsPostFile {
    enum Kind: String {
        case document
        case music
        case voice
    }

    let message: Message
    let file: TelegramMediaFile
    let kind: Kind
    let name: String
    let subtitle: String
    let badge: String

    static let rowHeight: CGFloat = 44
    static let rowGap: CGFloat = 4
    static let lineHeight: CGFloat = 20

    static func blockHeight(_ count: Int) -> CGFloat {
        count > 0 ? CGFloat(count) * rowHeight + CGFloat(count - 1) * rowGap : 0
    }

    static func shows(_ file: TelegramMediaFile) -> Bool {
        !file.isVideo && !file.isAnimated && !file.isInstantVideo && !file.isSticker && !file.isAnimatedSticker && !file.isVideoSticker
    }

    static let limit = 10

    static func items(_ post: NewsPost) -> [NewsPostFile] {
        let files = (post.albumMessages.isEmpty ? [post.message] : post.albumMessages).flatMap { message -> [NewsPostFile] in
            guard !message.containsSecretMedia else { return [] }
            return message.media.compactMap { media in
                guard let file = media as? TelegramMediaFile, shows(file) else { return nil }
                return NewsPostFile(message: message, file: file)
            }
        }
        return Array(files.prefix(limit))
    }

    init(message: Message, file: TelegramMediaFile) {
        self.message = message
        self.file = file
        let size = file.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        var audio: (isVoice: Bool, duration: Int, title: String?, performer: String?)?
        for attribute in file.attributes {
            if case let .Audio(isVoice, duration, title, performer, _) = attribute {
                audio = (isVoice, duration, title, performer)
            }
        }
        let fileName = file.fileName.flatMap { $0.isEmpty ? nil : $0 }
        let ext = fileName.map { ($0 as NSString).pathExtension.uppercased() } ?? ""
        if let audio, audio.isVoice {
            kind = .voice
            name = L.news.fileVoiceMessage
            subtitle = NewsPostFile.duration(audio.duration) + (size.map { " · " + $0 } ?? "")
            badge = ""
        } else if let audio, file.isMusic || audio.title != nil || audio.performer != nil {
            kind = .music
            name = audio.title.flatMap { $0.isEmpty ? nil : $0 } ?? fileName ?? L.news.fileDefault
            let performer = audio.performer.flatMap { $0.isEmpty ? nil : $0 }
            subtitle = [performer, audio.duration > 0 ? NewsPostFile.duration(audio.duration) : nil].compactMap { $0 }.joined(separator: " · ")
            badge = ""
        } else {
            kind = .document
            name = fileName ?? L.news.fileDefault
            subtitle = size ?? ""
            badge = ext.count <= 4 ? ext : String(ext.prefix(4))
        }
    }

    static func duration(_ seconds: Int) -> String {
        let total = max(0, seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static let thumbSide: CGFloat = 40

    func thumbnail(account: Account) -> (name: String, spec: NewsRowImages.Spec)? {
        guard kind == .document, !file.previewRepresentations.isEmpty else { return nil }
        let poster = TelegramMediaImage(imageId: file.fileId, representations: file.previewRepresentations, immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
        let size = CGSize(width: NewsPostFile.thumbSide, height: NewsPostFile.thumbSide)
        return (NewsRowImages.name(message: message, media: poster, size: size), NewsRowImages.Spec(account: account, message: message, media: poster, square: size))
    }

    func value(id: Int, thumb: String = "") -> Value {
        .record(LoomRecord([
            "id": .int(id),
            "kind": .string(kind.rawValue),
            "name": .string(name),
            "sub": .string(subtitle),
            "badge": .string(badge),
            "thumb": .string(thumb),
            "progress": .double(-1),
        ]))
    }
}
