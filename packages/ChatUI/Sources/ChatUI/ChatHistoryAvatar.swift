import Cocoa
import TGUIKit
import ChatHistoryModel

enum ChatHistoryAvatar {
    static func makePhotoView(_ item: any ChatFloatingAvatarRow) -> ChatAvatarView {
        let avatar = ChatAvatarView(frame: NSMakeSize(36, 36).bounds)
        avatar.setFrameSize(36,36)
        
        if let peer = item.peer {
            avatar.setPeer(item: item, peer: peer, storyStats: item.entry.additionalData.authorStoryStats, message: item.message)
        }
        return avatar
    }
}

