import TelegramMediaImages
import Foundation
import TelegramCore
import TelegramTheme
import InAppSettings
import PlatformServices

public extension AutomaticMediaDownloadSettings {
    
    func isDownloable(_ message: EngineRawMessage, index: Int? = nil) -> Bool {
        
        if !automaticDownload {
            return false
        }
        if LockdownContentPolicy.restrictsAutomaticMedia, !(message.anyMedia is TelegramMediaImage && LockdownContentPolicy.trusts(message)) {
            return false
        }
        
        
        func ability(_ category: AutomaticMediaDownloadCategoryPeers, _ peer: EngineRawPeer) -> Bool {
            if peer.isGroup || peer.isSupergroup {
                return category.groupChats
            } else if peer.isChannel {
                return category.channels
            } else {
                return category.privateChats
            }
        }
        
        func checkFile(_ media: TelegramMediaFile, _ peer: EngineRawPeer, _ categories: AutomaticMediaDownloadCategories) -> Bool {
            if media.fileId.namespace == Namespaces.Media.LocalFile { return false }
            let size = Int64(media.size ?? 0)
            
            let dangerExts = "action app bin command csh osx workflow terminal url caction mpkg pkg xhtm webarchive"
            
            let savedExtension = savedFileExtension(media)
            if dangerExts.components(separatedBy: " ").contains(savedExtension) || PlatformDownloadName.isRiskyForSystem(savedExtension) {
                return false
            }
            
            switch true {
            case media.isVideo:
                return ability(categories.video, peer) && size <= (categories.video.fileSize ?? INT32_MAX)
            case media.isVoice:
                return size <= 1 * 1024 * 1024
            default:
                return ability(categories.files, peer) && size <= (categories.files.fileSize ?? INT32_MAX)
            }
        }
        
        if let peer = coreMessageMainPeer(message) {
            if let _ = message.anyMedia as? TelegramMediaImage {
                return ability(categories.photo, peer)
            } else if let media = message.anyMedia as? TelegramMediaFile {
                return checkFile(media, peer, categories)
            } else if let media = message.anyMedia as? TelegramMediaWebpage {
                switch media.content {
                case let .Loaded(content):
                    if content.type == "telegram_background" {
                         return ability(categories.photo, peer)
                    }
                    return content.file.map { checkFile($0, peer, categories) } ?? (content.image != nil && ability(categories.photo, peer))
                default:
                    break
                }
            } else if let media = message.anyMedia as? TelegramMediaGame {
                return media.file.map { checkFile($0, peer, categories) } ?? (media.image != nil && ability(categories.photo, peer))
            } else if let media = message.anyMedia as? TelegramMediaPaidContent, let index = index {
                switch media.extendedMedia[index] {
                case let .full(media):
                    if let file = media as? TelegramMediaFile {
                        return checkFile(file, peer, categories)
                    } else if let _ = media as? TelegramMediaImage {
                        return ability(categories.photo, peer)
                    }
                default:
                    return false
                }
                
            }
        }
        
        return false
    }
}
