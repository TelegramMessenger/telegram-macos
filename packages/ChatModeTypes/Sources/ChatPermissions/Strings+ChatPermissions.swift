import Foundation
import Localization

enum L {
    enum channel {
        static var persmissionDeniedSendFileDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendFile.DefaultRestrictedText", hash: 0x742cae2c85a84a06) }
        static var persmissionDeniedSendFileForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendFile.Forever", hash: 0xb3646eaf795a272a) }
        static func persmissionDeniedSendFileUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendFile.Until", hash: 0xefaa4e067a0a2466, [p1]) }
        static var persmissionDeniedSendGifsDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendGifs.DefaultRestrictedText", hash: 0xbf9341f11f310370) }
        static var persmissionDeniedSendGifsForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendGifs.Forever", hash: 0x713dbf8497c2722e) }
        static func persmissionDeniedSendGifsUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendGifs.Until", hash: 0xa1921688df52620e, [p1]) }
        static var persmissionDeniedSendInlineDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendInline.DefaultRestrictedText", hash: 0x8d9daa57331f3907) }
        static var persmissionDeniedSendInlineForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendInline.Forever", hash: 0xb30211a73faa4cc6) }
        static func persmissionDeniedSendInlineUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendInline.Until", hash: 0xde490dbba31708dd, [p1]) }
        static var persmissionDeniedSendInstantVideoDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendInstantVideo.DefaultRestrictedText", hash: 0x23122ad1a9f6aebc) }
        static var persmissionDeniedSendInstantVideoForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendInstantVideo.Forever", hash: 0x6334dec9bcbdcd67) }
        static func persmissionDeniedSendInstantVideoUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendInstantVideo.Until", hash: 0xc0e76e4e66281787, [p1]) }
        static var persmissionDeniedSendMediaDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendMedia.DefaultRestrictedText", hash: 0x4eac4fe6ccc9cd36) }
        static var persmissionDeniedSendMediaForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendMedia.Forever", hash: 0x990f27ba7af5dee1) }
        static func persmissionDeniedSendMediaUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendMedia.Until", hash: 0xf7a5d82f1cb45ce2, [p1]) }
        static var persmissionDeniedSendMessagesDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendMessages.DefaultRestrictedText", hash: 0xd951f065210d0b8e) }
        static var persmissionDeniedSendMessagesForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendMessages.Forever", hash: 0x70e54d4cfc260de8) }
        static func persmissionDeniedSendMessagesUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendMessages.Until", hash: 0x8d98e02ba0e0a4c7, [p1]) }
        static var persmissionDeniedSendMusicDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendMusic.DefaultRestrictedText", hash: 0x461270ba9440ba34) }
        static var persmissionDeniedSendMusicForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendMusic.Forever", hash: 0x71fffa6e6f75e73a) }
        static func persmissionDeniedSendMusicUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendMusic.Until", hash: 0x982f0d66ea2e6ac3, [p1]) }
        static var persmissionDeniedSendPhotoDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendPhoto.DefaultRestrictedText", hash: 0xdf43d20fdf206227) }
        static var persmissionDeniedSendPhotoForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendPhoto.Forever", hash: 0x31fa7173e42bbaab) }
        static func persmissionDeniedSendPhotoUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendPhoto.Until", hash: 0xb9196a4f01f82ec4, [p1]) }
        static var persmissionDeniedSendPollDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendPoll.DefaultRestrictedText", hash: 0xceac9a6f35f8eb48) }
        static var persmissionDeniedSendPollForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendPoll.Forever", hash: 0x53a374d9cb63ae98) }
        static func persmissionDeniedSendPollUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendPoll.Until", hash: 0x94e6579b9a532e82, [p1]) }
        static var persmissionDeniedSendStickersDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendStickers.DefaultRestrictedText", hash: 0x2775cda39123d6d1) }
        static var persmissionDeniedSendStickersForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendStickers.Forever", hash: 0x00f1758a76ca539f) }
        static func persmissionDeniedSendStickersUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendStickers.Until", hash: 0x37f7c97bcda1d0fb, [p1]) }
        static var persmissionDeniedSendVideoDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendVideo.DefaultRestrictedText", hash: 0x7263a7583c28ba5a) }
        static var persmissionDeniedSendVideoForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendVideo.Forever", hash: 0x8b08533f5a43ae67) }
        static func persmissionDeniedSendVideoUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendVideo.Until", hash: 0x347e2558804ec3e5, [p1]) }
        static var persmissionDeniedSendVoiceDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendVoice.DefaultRestrictedText", hash: 0x428b32df6955d1c5) }
        static var persmissionDeniedSendVoiceForever: String { Localization.translate(key: "Channel.Persmission.Denied.SendVoice.Forever", hash: 0x7d620c73aa90a781) }
        static func persmissionDeniedSendVoiceUntil(_ p1: String) -> String { Localization.translate(key: "Channel.Persmission.Denied.SendVoice.Until", hash: 0xf7500cfc2883bde7, [p1]) }
    }

    enum chat {
        static var gigagroupHelp: String { Localization.translate(key: "Chat.Gigagroup.Help", hash: 0xca2092b74d2b3295) }
    }
}
