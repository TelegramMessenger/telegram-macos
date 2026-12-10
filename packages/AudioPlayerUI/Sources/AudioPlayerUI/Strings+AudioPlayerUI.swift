import Foundation
import Localization

enum L {
    enum audio {
        static var playlistAlertAddedToProfile: String { Localization.translate(key: "Audio.Playlist.Alert.AddedToProfile", hash: 0x73099c41bf398b48) }
        static var playlistAlertRemovedFromProfile: String { Localization.translate(key: "Audio.Playlist.Alert.RemovedFromProfile", hash: 0xc7341735939c1759) }
        static var playlistAlertSavedSuccess: String { Localization.translate(key: "Audio.Playlist.Alert.SavedSuccess", hash: 0x22c5b5ebe14f352e) }
        static var playlistButtonAddToProfile: String { Localization.translate(key: "Audio.Playlist.Button.AddToProfile", hash: 0x9eba79bb39e6f059) }
        static var playlistContextRemoveFromProfile: String { Localization.translate(key: "Audio.Playlist.Context.RemoveFromProfile", hash: 0x8031a33426c68880) }
        static var playlistContextSaveTo: String { Localization.translate(key: "Audio.Playlist.Context.SaveTo", hash: 0xcf9e47d4cbcb94d0) }
        static var playlistContextSaveToProfile: String { Localization.translate(key: "Audio.Playlist.Context.SaveToProfile", hash: 0x1991a2282f026102) }
        static var playlistContextSaveToSavedMessages: String { Localization.translate(key: "Audio.Playlist.Context.SaveToSavedMessages", hash: 0x7f54e86a23772cee) }
        static var playlistEmpty: String { Localization.translate(key: "Audio.Playlist.Empty", hash: 0x45dd8f1300b1fce7) }
        static var playlistProfileNotice: String { Localization.translate(key: "Audio.Playlist.ProfileNotice", hash: 0x50f162df4eb33865) }
        static var playlistSeparatorChat: String { Localization.translate(key: "Audio.Playlist.Separator.Chat", hash: 0x5a14de2b3d0efe88) }
        static func playlistSeparatorUser(_ p1: String) -> String { Localization.translate(key: "Audio.Playlist.Separator.User", hash: 0xfdd1e2af128e233a, [p1]) }
        static var playlistSeparatorYour: String { Localization.translate(key: "Audio.Playlist.Separator.Your", hash: 0x88fc13236e5da056) }
        static func profilePlayerPlaylist(_ p1: String) -> String { Localization.translate(key: "Audio.ProfilePlayer.Playlist", hash: 0xb5c23c5f2a44a6a7, [p1]) }
        static var profilePlayerYourPlaylist: String { Localization.translate(key: "Audio.ProfilePlayer.YourPlaylist", hash: 0x6d0b5167f67f0db7) }
    }

    enum dateSelector {
        static var scheduleRepeat: String { Localization.translate(key: "DateSelector.Schedule.Repeat", hash: 0xce3bb8feeec90de2) }
        static var scheduleRepeatNever: String { Localization.translate(key: "DateSelector.Schedule.Repeat.Never", hash: 0x06d3134c4d13df39) }
    }

    enum playbackSpeed {
        static var setToDefault: String { Localization.translate(key: "PlaybackSpeed.SetToDefault", hash: 0x90cdf0d6ef1c2ad2) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func weeks(_ p1: Int) -> String { Localization.translate(key: "Timer.Weeks_other", pluralHashes: .init(zeroHolder: 0x49245a0568a97151, zero: 0x497b5dfff7c8aa50, one: 0x1fdf7b0e78d2817b, two: 0xe157b51c829b016f, few: 0x7d0da76277328b93, many: 0x7b03888db4dcbcc5, other: 0x7be20bc51259c6bc), [p1]) }
        static func years(_ p1: Int) -> String { Localization.translate(key: "Timer.Years_other", pluralHashes: .init(zeroHolder: 0x6e7a3fc1aa83d539, zero: 0x321cf298a8cdf2d2, one: 0x7ac6aeed3111aaaf, two: 0x3d94a802ceea1597, few: 0xebb0f0d4e89d9d7e, many: 0x5ebadda502c67554, other: 0xfc0b1d8b6ded4095), [p1]) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonMuted: String { Localization.translate(key: "VoiceOver.Common.Muted", hash: 0x457fce1c11392ee8) }
        static var commonNext: String { Localization.translate(key: "VoiceOver.Common.Next", hash: 0x8cf8e5905ed1a643) }
        static var commonPause: String { Localization.translate(key: "VoiceOver.Common.Pause", hash: 0x7d79834c965487b8) }
        static var commonPlay: String { Localization.translate(key: "VoiceOver.Common.Play", hash: 0x18fafe915ff1e13a) }
        static var commonPlaybackOrder: String { Localization.translate(key: "VoiceOver.Common.PlaybackOrder", hash: 0xbc02b287bdd17b01) }
        static var commonPlaybackPosition: String { Localization.translate(key: "VoiceOver.Common.PlaybackPosition", hash: 0x8e12d421c098b79d) }
        static var commonPlaybackSpeed: String { Localization.translate(key: "VoiceOver.Common.PlaybackSpeed", hash: 0xe94260492efadd16) }
        static var commonPlaylist: String { Localization.translate(key: "VoiceOver.Common.Playlist", hash: 0x22fe7aa6bd6cd112) }
        static var commonPrevious: String { Localization.translate(key: "VoiceOver.Common.Previous", hash: 0x918e25905fd8ba9d) }
        static var commonRepeatAll: String { Localization.translate(key: "VoiceOver.Common.RepeatAll", hash: 0x3feac31810a8b0e6) }
        static var commonRepeatOne: String { Localization.translate(key: "VoiceOver.Common.RepeatOne", hash: 0x6395f66c082aa0f2) }
        static var commonReversed: String { Localization.translate(key: "VoiceOver.Common.Reversed", hash: 0x71b37bc83eae4ede) }
        static var commonShuffle: String { Localization.translate(key: "VoiceOver.Common.Shuffle", hash: 0x5e0fde3ddb687693) }
        static var commonVolume: String { Localization.translate(key: "VoiceOver.Common.Volume", hash: 0x36955108677e1f2b) }
    }
}
