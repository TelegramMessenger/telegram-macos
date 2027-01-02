import TelegramMediaImages
import Foundation
import TelegramCore
import TelegramRust
import TelegramTheme
import InAppSettings
import PlatformServices

private func categoryFlags(_ category: AutomaticMediaDownloadCategoryPeers) -> UInt8 {
    (category.privateChats ? 1 : 0) | (category.groupChats ? 2 : 0) | (category.channels ? 4 : 0)
}

public extension AutomaticMediaDownloadSettings {
    func isDownloable(_ message: EngineRawMessage, index: Int? = nil) -> Bool {
        guard let peer = coreMessageMainPeer(message) else { return false }
        let file: TelegramMediaFile?
        let isPhoto: Bool
        if message.anyMedia is TelegramMediaImage {
            (file, isPhoto) = (nil, true)
        } else if let media = message.anyMedia as? TelegramMediaFile {
            (file, isPhoto) = (media, false)
        } else if let media = message.anyMedia as? TelegramMediaWebpage, case let .Loaded(content) = media.content {
            (file, isPhoto) = content.type == "telegram_background" ? (nil, true) : (content.file, content.file == nil && content.image != nil)
        } else if let media = message.anyMedia as? TelegramMediaGame {
            (file, isPhoto) = (media.file, media.file == nil && media.image != nil)
        } else if let media = message.anyMedia as? TelegramMediaPaidContent, let index, case let .full(full) = media.extendedMedia[index] {
            (file, isPhoto) = (full as? TelegramMediaFile, full is TelegramMediaImage)
        } else {
            return false
        }
        let restricts = LockdownContentPolicy.restrictsAutomaticMedia
        let trusts = restricts && (message.anyMedia is TelegramMediaImage && LockdownContentPolicy.trusts(message))
        let peerKind: UInt8 = (peer.isGroup || peer.isSupergroup) ? 1 : (peer.isChannel ? 2 : 0)
        let mediaKind: UInt8 = isPhoto ? 1 : (file?.isVideo == true ? 2 : (file?.isVoice == true ? 3 : (file != nil ? 4 : 0)))
        let isLocal = file?.fileId.namespace == Namespaces.Media.LocalFile
        let isDanger = file.map { (savedFileVerdict($0).flags & 4) != 0 } ?? false
        let flags: UInt8 = (automaticDownload ? 1 : 0) | (restricts ? 2 : 0) | (trusts ? 4 : 0) | (isLocal ? 8 : 0) | (isDanger ? 16 : 0)
        var input: [UInt8] = [
            flags,
            peerKind,
            mediaKind,
            categoryFlags(categories.photo),
            categoryFlags(categories.video),
            categoryFlags(categories.files),
        ]
        input.append(littleEndian: Int64(file?.size ?? 0))
        input.append(littleEndian: Int64(categories.video.fileSize ?? INT32_MAX))
        input.append(littleEndian: Int64(categories.files.fileSize ?? INT32_MAX))
        return telegram_export_text_name(12, input, input.count).bytes?.first == 1
    }
}
