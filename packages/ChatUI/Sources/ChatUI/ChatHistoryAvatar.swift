import LoomCore
import Postbox

enum ChatHistoryAvatar {
    static func makeLoomAvatar(_ item: any ChatFloatingAvatarRow, peer: Peer, videoEnabled: Bool, document: Document) -> ChatLoomAvatar {
        let avatar = ChatLoomAvatar(document, placement: .floating)
        avatar.view.setFrameSize(ChatFloatingAvatarNode.size)
        avatar.update(item, peer: peer, videoEnabled: videoEnabled)
        return avatar
    }
}
