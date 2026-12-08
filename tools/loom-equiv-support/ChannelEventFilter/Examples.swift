import ChannelEventFilterFixture
import LoomCore

func channelEventFilterExamples() -> [ScreenExample] {
    let owner = FilterAdmin(201, "Owner", creator: true)
    let long = FilterAdmin(9_007_199_254_740_993, FixtureDomain.strings[2])
    let rtl = FilterAdmin(71, FixtureDomain.strings[3])
    let unnamed = FilterAdmin(101, " ")
    let admins = [owner, long, rtl, unnamed]
    let expanded: Value = ["members", "settings", "messages", "admins"]
    let observed: Set<String> = ["events", "excludedAdmins", "expanded"]

    func example(_ name: String, channel: Bool = false, admins: [FilterAdmin] = [], bot: FilterBot = .unconfigured,
                 state: [String: Value] = [:], ready: Bool = true) -> ScreenExample {
        ScreenExample(name: name, state: state, functions: ready ? [:] : ["recentActions.admins": ["ready": false]],
                      events: ["primary": [], "toggleGroup": ["unknown"], "toggleAdmin": ["unknown"]], observedSlots: observed, makeLibrary: { _ in
            filterLibrary(channel: channel, admins: admins, bot: bot)
        })
    }

    return [
        example("loading", ready: false),
        example("empty-group", state: ["expanded": expanded, "events": []]),
        example("only-owner", channel: true, admins: [owner], state: ["expanded": ["admins"]]),
        example("bot-only", admins: [], bot: .user(FilterAdmin(80, "Anti-spam bot")), state: ["expanded": expanded]),
        example("pending-bot", admins: admins, bot: .pending, state: ["expanded": expanded]),
        example("missing-bot", admins: admins, bot: .missing, state: ["expanded": expanded]),
        example("non-user-bot", admins: admins, bot: .otherPeer, state: ["expanded": expanded]),
        example("bot-added-first", channel: true, admins: admins, bot: .user(FilterAdmin(80, "Anti-spam bot")), state: ["expanded": expanded]),
        example("bot-replaces-admin", admins: admins, bot: .user(FilterAdmin(rtl.id, "Anti-spam bot")), state: [
            "expanded": expanded, "events": ["newAdmins", "invites", "unknown"], "excludedAdmins": ["71", "unknown"],
        ]),
        example("bot-replaces-creator", channel: true, admins: admins, bot: .user(FilterAdmin(owner.id, "Anti-spam bot")),
                state: ["expanded": expanded, "excludedAdmins": ["201", "9007199254740993", "71", "101"]]),
    ]
}
