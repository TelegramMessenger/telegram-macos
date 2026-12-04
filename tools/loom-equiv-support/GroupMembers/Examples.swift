import GroupMembersFixture
import LoomCore
import LoomTelegram

func groupMembersExamples() -> [ScreenExample] {
    let names = ["Owner", FixtureDomain.strings[2], FixtureDomain.strings[3], "Member", "Bot", ""]
    func example(_ name: String, kind: String, members: [String], count: Int32? = nil, hidden: Bool? = nil,
                 admin: Bool = false, editing: Bool = false, highlight: Bool = true, plain: Bool = false) -> ScreenExample {
        ScreenExample(name: name, events: ["tag": ["2"], "viewportChanged": [0, kind == "basic" ? 1_560 : 104, 0], "loadMore": ["list"]],
                      observedSlots: ["visible", "expanded", "menuPeer"]) { _ in
            let library = LoomTelegramLibraries.registry()
            let project = groupMemberProjection(names: members, kind: kind, count: count, hidden: hidden, admin: admin,
                                                editing: editing, highlight: highlight, remove: editing, plain: plain)
            library.implementSource("groupMembers.state") { _, _, update in
                update(project())
                return {}
            }
            return library
        }
    }
    return [
        example("unknown-empty", kind: "unknown", members: []),
        example("one-owner", kind: "basic", members: ["Owner"]),
        example("basic-editing", kind: "basic", members: names, editing: true),
        example("basic-presence-and-64-bit-id-ties", kind: "basic", members: (1...15).map { "Member \($0)" }),
        example("channel-unknown-count-and-visibility", kind: "channel", members: names),
        example("channel-at-threshold", kind: "channel", members: names, count: 100, hidden: false, admin: true),
        example("expand-past-fiftieth-member", kind: "channel", members: (1...51).map { "Member \($0)" }, count: 101),
        example("channel-hidden", kind: "channel", members: names, count: 101, hidden: true, plain: true),
        example("channel-hidden-admin", kind: "channel", members: names, count: 101, hidden: true, admin: true, editing: true),
        example("channel-unknown-visibility", kind: "channel", members: names, count: 101, highlight: false),
    ]
}
