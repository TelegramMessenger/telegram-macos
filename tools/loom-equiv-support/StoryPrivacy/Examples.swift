import LoomCore
import StoryPrivacyFixture

func storyPrivacyExamples() -> [ScreenExample] {
    let names = FixtureDomain.strings
    func example(_ name: String, mode: String, stored: Bool, rule: String? = nil, peers: [String] = [],
                 hidden: Set<Int64> = [], unlocked: Set<Int64>? = nil, captions: [String?] = [], sendAs: Int64? = nil) -> ScreenExample {
        let model = StoryPrivacyExample(mode: mode, stored: stored, rule: rule, names: peers, hidden: hidden,
                                       unlocked: unlocked, captions: captions, sendAs: sendAs)
        var state = model.opening
        state["expanded"] = .bool(mode == "settings" || mode == "create")
        return ScreenExample(name: name, state: state, functions: ["storyPrivacy.albums": .record([:])],
                             events: ["appear": [], "primary": [], "editAudience": ["friends"], "close": []],
                             observedSlots: ["ready", "header", "button", "privacy", "audiences", "albumPeer", "pending"]) { _ in model.libraries() }
    }
    return [
        example("create-default-empty", mode: "create", stored: false),
        example("create-edited-first-caption", mode: "create", stored: false, peers: [names[3]], captions: [names[2], nil, "🙂"]),
        example("create-later-caption-too-long", mode: "create", stored: true, peers: names, captions: [nil, "🙂🙂🙂x"]),
        example("settings-without-rule", mode: "settings", stored: true, peers: [names[2]], hidden: [1]),
        example("share-selected-long-and-rtl", mode: "share", stored: true, peers: [names[2], names[3]]),
        example("upload-default", mode: "upload", stored: false),
        example("stored-channel", mode: "create", stored: true, peers: names, sendAs: 81),
        example("unavailable-sender", mode: "create", stored: true, peers: names, sendAs: 999),
        example("edited-rule-without-preferences", mode: "settings", stored: false, rule: "contacts", peers: names),
    ] + ["everyone", "contacts", "closeFriends", "nobody"].map {
        example("settings-rule-" + $0, mode: "settings", stored: true, rule: $0, peers: names,
                hidden: [1, 2], unlocked: [2])
    }
}
