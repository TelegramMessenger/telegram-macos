import ForumSettingsFixture
import LoomCore

func forumSettingsExamples() -> [ScreenExample] {
    func example(_ name: String, peer: EnginePeer?, awaiting: Bool = false, pending: Value = .null) -> ScreenExample {
        ScreenExample(name: name, state: ["pending": pending], events: [
            "toggle": ["toggle"], "chooseMode": ["tabs"], "saved": [],
        ], observedSlots: ["pending"], makeLibrary: { _ in
            forumSettingsFixture(peer: peer, awaiting: awaiting)
        })
    }

    let modeFlags: [(String, ForumChannelFlags)] = [
        ("list", []), ("tabs", .displayForumAsTabs), ("sidebar", .displayForumAsSidebar),
        ("both-flags", [.displayForumAsTabs, .displayForumAsSidebar]),
    ]
    let channels = modeFlags.flatMap { name, flags in
        FixtureDomain.booleans.map { enabled in
            example("\(enabled ? "enabled" : "disabled")-\(name)",
                    peer: .channel(flags: enabled ? flags.union(.isForum) : flags))
        }
    }
    return channels + [
        example("awaiting-peer", peer: nil, awaiting: true),
        example("missing-peer", peer: nil),
        example("legacy-group", peer: .legacyGroup),
        example("user-peer", peer: .user),
        example("unknown-channel-flag", peer: .channel(flags: [.isForum, .unknown])),
        example("pending-enable", peer: .legacyGroup, pending: .record(["isForum": true, "mode": "tabs"])),
        example("pending-disable", peer: .channel(flags: [.isForum, .displayForumAsTabs]),
                pending: .record(["isForum": false, "mode": "tabs"])),
        example("pending-unknown-mode", peer: .channel(flags: .isForum),
                pending: .record(["isForum": true, "mode": "unknown"])),
    ]
}
