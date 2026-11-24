import Foundation
import Localization

enum L {
    enum chat {
        static var emptyChat: String { Localization.translate(key: "Chat.EmptyChat", hash: 0x90f1381972297b95) }
        static var listGIF: String { Localization.translate(key: "Chat.List.GIF", hash: 0x9dc0a6b38d860c86) }
        static var sensitiveContent: String { Localization.translate(key: "Chat.SensitiveContent", hash: 0xc57f895fe65595d8) }
        static var sensitiveContentConfirm: String { Localization.translate(key: "Chat.SensitiveContent.Confirm", hash: 0x1164ed2be26bc52f) }
        static var sensitiveContentConfirmOk: String { Localization.translate(key: "Chat.SensitiveContent.Confirm.Ok", hash: 0x1394715fc7b34a15) }
        static var sensitiveContentConfirmThird: String { Localization.translate(key: "Chat.SensitiveContent.Confirm.Third", hash: 0xe7fbe748f5ebf373) }
    }

    enum context {
        static var saveMedia: String { Localization.translate(key: "Context.SaveMedia", hash: 0x3e434fa51199b719) }
        static var showInFinder: String { Localization.translate(key: "Context.ShowInFinder", hash: 0xf8f2476b0ac9f9f4) }
    }

    enum gallery {
        static var contextAlertDownloaded: String { Localization.translate(key: "Gallery.Context.Alert.Downloaded", hash: 0x00caf6f94ac61382) }
        static var contextAlertDownloading: String { Localization.translate(key: "Gallery.Context.Alert.Downloading", hash: 0x8a48ddcb1faa4a16) }
        static var contextOriginal: String { Localization.translate(key: "Gallery.Context.Original", hash: 0xc767a68e0c8e3a71) }
        static var contextSaveVideo: String { Localization.translate(key: "Gallery.Context.SaveVideo", hash: 0x3145665bd386b256) }
    }

    enum media {
        static var unknownFileName: String { Localization.translate(key: "Media.UnknownFileName", hash: 0x05ce1c3d1774042e) }
    }

    enum mediaCell {
        static var unsupported: String { Localization.translate(key: "MediaCell.Unsupported", hash: 0x4e557f7d3a92fa26) }
    }

    enum message {
        static var contextDelete: String { Localization.translate(key: "Message.Context.Delete", hash: 0x98a7312a9c7af11b) }
        static var contextForward: String { Localization.translate(key: "Message.Context.Forward", hash: 0x75663717db532b6e) }
        static var contextGoto: String { Localization.translate(key: "Message.Context.Goto", hash: 0xd4b5e288c6ced27d) }
        static var contextSelect: String { Localization.translate(key: "Message.Context.Select", hash: 0xb5ea8fb04be1be8d) }
    }

    enum messages {
        static var fileStateSave: String { Localization.translate(key: "Messages.File.State.Save", hash: 0xb96de063b8dc0ee6) }
    }

    enum peer {
        static var mediaSharedFilesEmptyList1: String { Localization.translate(key: "Peer.Media.SharedFilesEmptyList1", hash: 0x49276a01f2f58b7b) }
        static var mediaSharedLinksEmptyList: String { Localization.translate(key: "Peer.Media.SharedLinksEmptyList", hash: 0xe83925cb6c1452e5) }
        static var mediaSharedMediaEmptyList: String { Localization.translate(key: "Peer.Media.SharedMediaEmptyList", hash: 0xb76a2d267bdb9f73) }
        static var mediaSharedMusicEmptyList: String { Localization.translate(key: "Peer.Media.SharedMusicEmptyList", hash: 0xb7a20313ca6c6899) }
        static var mediaSharedVoiceEmptyList: String { Localization.translate(key: "Peer.Media.SharedVoiceEmptyList", hash: 0xc6a594c1bd1ed62e) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum sendAudio {
        static var savedMusic: String { Localization.translate(key: "SendAudio.SavedMusic", hash: 0xac43a1590ae8ebce) }
        static var selectFromFiles: String { Localization.translate(key: "SendAudio.SelectFromFiles", hash: 0x290bd917e8f1d1fe) }
        static var send: String { Localization.translate(key: "SendAudio.Send", hash: 0x6d6516eb39538fd2) }
        static var sharedAudio: String { Localization.translate(key: "SendAudio.SharedAudio", hash: 0xe445e247f7e164ae) }
        static var title: String { Localization.translate(key: "SendAudio.Title", hash: 0xadc59a14ad6d9236) }
    }

    enum text {
        static var contextCopyLink: String { Localization.translate(key: "Text.Context.Copy.Link", hash: 0x0c06cd57bf649da8) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static var commonVideo: String { Localization.translate(key: "VoiceOver.Common.Video", hash: 0x8cfd3c0833120ebe) }
    }
}
