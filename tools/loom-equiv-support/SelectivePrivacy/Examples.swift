import LoomCore
import SelectivePrivacyFixture

func selectivePrivacyExamples() -> [ScreenExample] {
    func example(
        _ name: String, _ kind: SelectivePrivacySettingsKind, mode: PrivacyMode = .contacts,
        premium: Bool = true, p2p: PrivacyMode? = nil, allow: [Int] = [], deny: [Int] = [],
        callAllow: [Int] = [], callDeny: [Int] = [], premiumUsers: Bool = false, bots: Bool = false,
        discovery: Bool? = nil, readTime: Bool? = true, disallowGifts: Bool = false,
        hasBirthday: Bool = true, photo: Bool = false, avatar: Bool = false, uploading: Bool = false,
        events: [String: [Value]] = [:]
    ) -> ScreenExample {
        ScreenExample(name: name, events: events.merging(["removed": []]) { current, _ in current }) { _ in
            selectivePrivacyFixture(kind, premium: premium, mode: mode, p2p: p2p, allow: allow, deny: deny,
                                    callAllow: callAllow, callDeny: callDeny, names: FixtureDomain.strings,
                                    premiumUsers: premiumUsers, bots: bots, discovery: discovery, readTime: readTime,
                                    disallowGifts: disallowGifts, hasBirthday: hasBirthday, photo: photo, avatar: avatar,
                                    uploading: uploading)
        }
    }
    return [
        ScreenExample(name: "loading", functions: ["selectivePrivacy.state": .null], events: ["removed": []]),
        example("last seen without premium", .presence, mode: .everybody, premium: false, readTime: false),
        example("last seen without global settings", .presence, mode: .nobody, allow: [1], readTime: nil),
        example("groups premium only", .groupInvitations, premiumUsers: true),
        example("groups premium and people", .groupInvitations, allow: [1, 1, 2, 17], deny: [5], premiumUsers: true),
        example("calls with four different totals", .voiceCalls, p2p: .contacts, allow: [1], deny: [2, 3],
                callAllow: Array(repeating: 1, count: 128), callDeny: [21]),
        example("calls without peer to peer", .voiceCalls, mode: .everybody),
        example("public photo without exceptions", .profilePhoto, mode: .everybody, photo: true, avatar: true),
        example("public photo with zero member exception", .profilePhoto, mode: .everybody, deny: [0],
                photo: true, avatar: true, events: ["photo": ["file"], "removePhoto": []]),
        example("public photo uploading without an avatar", .profilePhoto, mode: .nobody, photo: true, uploading: true,
                events: ["photo": ["customize"]]),
        example("forwards", .forwards, deny: [1]),
        example("phone discovery unknown", .phoneNumber, mode: .nobody),
        example("phone discovery contacts", .phoneNumber, mode: .nobody, discovery: false),
        example("voice messages locked", .voiceMessages, mode: .everybody, premium: false,
                events: ["learnPremium": [], "link": [""]]),
        example("voice messages premium", .voiceMessages, allow: [2], deny: [1]),
        example("bio", .bio),
        example("birthday missing", .birthday, hasBirthday: false, events: ["link": [""]]),
        example("saved music", .savedMusic, allow: [1, 1], deny: [1]),
        example("gifts locked", .gifts, premium: false, bots: true),
        example("gifts nobody with both categories", .gifts, mode: .nobody, premiumUsers: true, bots: true, disallowGifts: true),
        example("gifts populated with both categories", .gifts, allow: [1], premiumUsers: true, bots: true),
        example("gifts populated with bots only", .gifts, allow: [2], bots: true),
    ]
}
