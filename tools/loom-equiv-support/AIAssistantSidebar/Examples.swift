import AIAssistantSidebarFixture
import Foundation
import LoomCore
import LoomTelegram

func sidebarExamples() -> [ScreenExample] {
    let names = FixtureDomain.strings
    func example(_ name: String, _ input: SidebarInput, state: [String: Value] = [:], events: [String: [Value]] = [:]) -> ScreenExample {
        var slots = state
        slots["query"] = .string(input.query)
        return ScreenExample(name: name, state: slots, functions: ["assistantTab.presentation": .null, "assistantTab.onStage": false, "assistantSidebar.animating": ["agent:2": true, "group:5": true]], events: events, nestedTapImages: [""], presentationFunctions: ["assistantSidebar.symbol"], observedSlots: ["order"]) { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.assistantSidebar])
            libraries.implementSource("assistantSidebar.state") { _, _, update in
                update(sidebarValue(input))
                return {}
            }
            libraries.implement("assistantSidebar.symbol") { args in
                .record(["image": .string(args.map(\.text).joined(separator: ":")), "w": .double((args[1].asDouble ?? 0) * 0.75), "h": args[1]])
            }
            return libraries
        }
    }

    var input = SidebarInput()
    var cases = [example("empty", input)]
    input.current = 7
    input.conversations = [.init(id: 7, title: names[2], created: 0, updated: 9)]
    input.blank = [7]
    cases.append(example("fresh-blank-current", input))
    input.query = "missing"
    cases.append(example("search-empty", input, state: ["inTab": false]))
    input.query = "   "
    cases.append(example("whitespace-one", input, state: ["tabChrome": true]))
    input.query = ""
    input.projects = [names[3], "Empty"]
    input.conversations += [
        .init(id: 0, title: "Main", pinned: true, created: 0, updated: 20),
        .init(id: 3, title: "Pinned", pinned: true, created: 0, updated: 2, unread: 101, peer: 55),
        .init(id: 4, title: names[1], project: names[3], created: 0, updated: 11, peer: 55),
        .init(id: 5, title: names[3], pinned: true, created: 0, updated: 14, unread: 1, peer: 55, group: 10, preview: names[2]),
        .init(id: 6, title: "Group", created: 0, updated: 14, group: 11),
        .init(id: 9, title: "Read", created: 0, updated: 40, chatList: true),
        .init(id: 10, title: "Unread", created: 0, updated: 10, unread: 2),
        .init(id: 11, title: "Tie", created: 0, updated: 10, unread: 1),
        .init(id: 12, title: "Temporary", created: 0, updated: 15, temporary: true),
        .init(id: 13, title: "Agent", created: 0, updated: 10, agent: 2, unread: 3, chatList: true),
        .init(id: 14, title: "Agent again", created: 0, updated: 10, agent: 2, unread: 97),
        .init(id: 15, title: "Skipped", created: 0, updated: 12, unread: -1),
    ]
    input.blank = [7, 11]
    input.busy = [3, 4, 5, 6, 10]
    input.peers = [55]
    input.groupPeers = [5: 77]
    input.agentPeers = [2: 88]
    let agent = LocalAgentCustomAgent(id: 2, name: names[3], instructions: "")
    input.agents = [agent, .init(id: 3, name: "", instructions: "")]
    input.animated = [agent.avatar.emoji, LocalAgentAvatar.default(for: 10, group: true).emoji]
    input.groupsSupported = true
    input.current = 13
    cases.append(example("mixed-ordered", input, state: ["limit": 2]))
    input.query = "   "
    cases.append(example("search-all", input, state: ["inTab": false, "limit": 3]))

    var many = SidebarInput()
    many.conversations = (1...128).map { i in
        .init(id: Int32(i), title: "Chat \(i)", created: 1, updated: Int32(i / 3), unread: i.isMultiple(of: 7) ? 1 : 0)
    }
    cases.append(example("128-recents-collapsed", many, state: ["collapsed": ["section:recents"]]))
    cases.append(example("128-recents-expanded", many, state: ["expanded": ["recents"]]))

    var routines = SidebarInput()
    let statuses: [LocalAgentTask.Status] = [.running, .finished, .failed, .stopped]
    routines.tasks = statuses.enumerated().map { i, status in
        .init(id: i, title: names[i], status: status, seconds: [59, 60, 0, -1][i], chat: "", result: nil)
    }
    routines.automations = [0, 1, 60, 120, 1440, 2880, -1, 0].enumerated().map { i, minutes in
        .init(id: i, kind: i == 0 ? .watch : .schedule, title: names[i % names.count], instructions: "", everyMinutes: minutes, paused: i == 0, nextRun: i == 6 ? FixtureDomain.yearBoundary[0] : nil, lastResult: nil, chatKey: "")
    }
    cases.append(example("automation-intervals-and-task-states", routines, state: ["hovered": "tasks:1"]))
    let events = ["before_send", "chat_opened", "member_joined", "message_received", "voice_received", "unknown_event"]
    let chats: [[Int64]?] = [nil, [42], [42, 99], [99, 42], [42, 43], [42, 42, 43]]
    routines.hooks = events.enumerated().map { i, event in
        .init(id: i, event: event, title: i == 0 ? names[2] : "", instructions: "", chats: chats[i], paused: i == 2, runs: 0, agent: nil)
    }
    routines.titles = [42: names[3], 43: ""]
    let hook = LocalAgentRoutine.hook(routines.hooks[0])
    let automation = LocalAgentRoutine.automation(routines.automations[0])
    let group = LocalAgentGroup(id: 9, name: names[3], members: [2])
    let other = LocalAgentGroup(id: 10, name: "", members: [2, 3])
    routines.tasks = []
    routines.automations = []
    cases.append(example("hook-titles-and-chat-resolution", routines, events: ["removalInfo": [2, removalValue(names[2], [hook, automation, hook], [group, other])]]))
    cases.append(example("removal-single-group", SidebarInput(), events: ["removalInfo": [2, removalValue(names[3], [], [group])]]))
    cases.append(example("removal-empty", SidebarInput(), events: ["removalInfo": [2, removalValue("", [], [])]]))
    let headers = ["pinned", "agents", "groups"]
    for (name, dy, start, visible, end): (String, CGFloat, CGFloat?, [String], CGFloat?) in [
        ("before-first", -49, nil, headers, 122),
        ("at-first-midpoint", -39, nil, headers, 122),
        ("before-neighbor", 12, nil, headers, 122),
        ("at-last-midpoint", 54, 46, headers, 122),
        ("no-end", 108, nil, headers, nil),
        ("missing-header", -10, 18, ["agents", "groups"], 78),
        ("no-headers", 20, nil, [], 0),
    ] {
        cases.append(example("drag-" + name, SidebarInput(), events: sidebarDrag("agents", dy: dy, startY: start, headers: visible, endY: end)))
    }
    return cases
}
