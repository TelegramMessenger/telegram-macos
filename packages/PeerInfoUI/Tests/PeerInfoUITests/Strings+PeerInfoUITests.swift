import Foundation
import Localization

enum L {
    enum chat {
        static var contextEdit1: String { Localization.translate(key: "Chat.Context.Edit1", hash: 0xc17017102527d99a) }
    }

    enum peerMedia {
        static var stories: String { Localization.translate(key: "PeerMedia.Stories", hash: 0xd6d0cdf23e2dceee) }
    }

    enum storyMedia {
        static var albumContextMenuAddFolder: String { Localization.translate(key: "StoryMedia.Album.ContextMenu.AddFolder", hash: 0x623de69ced687a82) }
        static var contextArchive: String { Localization.translate(key: "StoryMedia.Context.Archive", hash: 0x7e0d94593bef5fcd) }
    }
}
