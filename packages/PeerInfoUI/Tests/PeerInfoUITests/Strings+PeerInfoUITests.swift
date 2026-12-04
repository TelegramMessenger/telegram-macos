import Foundation
import Localization

enum L {
    enum chat {
        static var contextEdit1: String { Localization.translate(key: "Chat.Context.Edit1", hash: 0xc17017102527d99a) }
    }

    enum chatList {
        static func archiveStoryCount(_ p1: Int) -> String { Localization.translate(key: "ChatList.ArchiveStory.Count_other", pluralHashes: .init(zeroHolder: 0xe46d64d65e554156, zero: 0x408a009cdc397ed4, one: 0xf775a54575a3e18f, two: 0x9a5f9216690b150c, few: 0x88a8b87f4e47d442, many: 0x021dbfbb9347b460, other: 0xeaaa08f0c3324ab8), [p1]) }
    }

    enum peerInfo {
        static func businessHoursCurrentOpenInMinutes(_ p1: Int) -> String { Localization.translate(key: "PeerInfo.Business.Hours.Current.OpenInMinutes_other", pluralHashes: .init(zeroHolder: 0xe060c374af328c84, zero: 0x7268e4c0092ad4b5, one: 0x14a2cd5547a3dbd3, two: 0x0e899fd803096fe0, few: 0xf11fd1b0a35dbc7d, many: 0xad94a3ecb01019ce, other: 0xa5eccc3f11e4b1de), [p1]) }
    }

    enum peerMedia {
        static var polls: String { Localization.translate(key: "PeerMedia.Polls", hash: 0xf3df3a3295a85c63) }
        static var stories: String { Localization.translate(key: "PeerMedia.Stories", hash: 0xd6d0cdf23e2dceee) }
    }

    enum sharedMedia {
        static func archiveStoryCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.ArchiveStoryCount_other", pluralHashes: .init(zeroHolder: 0x8080689798a67c0f, zero: 0x4296ef7b0d1d4b13, one: 0x1c1786209246297f, two: 0x42479f43d63090c0, few: 0xe615c0c5ee7bd165, many: 0x01fccc5463d1fa84, other: 0xd5d15636bef65795), [p1]) }
        static func botPreviewCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.BotPreviewCount_other", pluralHashes: .init(zeroHolder: 0xd3197423b8f166e5, zero: 0xf30ac2c2f6f2e941, one: 0x10b14cecca3f4416, two: 0x1f912c94eeae688f, few: 0x9c943c025c4e0191, many: 0xdcb49377823eee06, other: 0x679d36edf4af5b64), [p1]) }
        static func fileCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.FileCount_other", pluralHashes: .init(zeroHolder: 0xe8ad6ba06fcce2a1, zero: 0xf9b5337f0c201441, one: 0xee16ae8387caab17, two: 0xf0108c571ab7bbbf, few: 0x9ae4c63a90f4fba3, many: 0x87f40e595f55891e, other: 0xb2b773b6468e95f4), [p1]) }
        static func mediaCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.MediaCount_other", pluralHashes: .init(zeroHolder: 0x229910fcd7c5345b, zero: 0x67a21fa32cd7890b, one: 0x1aa18d44f09195c0, two: 0x1c6a0694ed38cc30, few: 0x18e683dea6f6b819, many: 0xd45f9fd5d4683355, other: 0xd85957f4d2ddc153), [p1]) }
        static func storyCount(_ p1: Int) -> String { Localization.translate(key: "SharedMedia.StoryCount_other", pluralHashes: .init(zeroHolder: 0xcfcda821bfdecb4b, zero: 0x0f5a9173fd2a8dd9, one: 0x821d2ee999860e10, two: 0xce5f0d6cebe3b334, few: 0xa32d6844a9367fc7, many: 0xb0347a383f194e23, other: 0x87888151f86d55c0), [p1]) }
    }

    enum storyMedia {
        static var albumContextMenuAddFolder: String { Localization.translate(key: "StoryMedia.Album.ContextMenu.AddFolder", hash: 0x623de69ced687a82) }
        static var contextArchive: String { Localization.translate(key: "StoryMedia.Context.Archive", hash: 0x7e0d94593bef5fcd) }
        static var titleMyStories: String { Localization.translate(key: "StoryMedia.Title.MyStories", hash: 0xa11ee7fa68b09450) }
    }
}
