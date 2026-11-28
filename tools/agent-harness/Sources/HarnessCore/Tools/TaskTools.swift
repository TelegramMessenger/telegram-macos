import Foundation

extension ToolCatalog {
    static let agentParameter: [String: Any] = ["type": "string", "description": "Optional custom agent (name or id) that runs each check in its own role, see list_agents."]

    static let taskParallelTools = ["ask_agent", "ask_agents", "delegate_to_agent", "list_agents", "list_groups", "list_background_tasks", "list_automations", "list_hooks", "list_timers", "mission_list", "mission_get"]

    public static let tasks = ToolService(id: "tasks", instructions: "Background agent sessions that work on a task while the user keeps chatting, automations (watches and schedules), and custom agents that you and the user can talk to; reports are posted to the user's chat.", unavailable: "background tasks are not available in this mode", timeout: 330, parallelTools: taskParallelTools, tools: [
        tool("start_background_task", "Start work in a separate agent session that runs in the background, so the user can keep chatting with you meanwhile. Use it when the user asks for something to be done in the background, or for long jobs (research, building or deploying a project, monitoring). The session has the same tools but none of this conversation, so the prompt must contain everything needed: goal, context, constraints, paths. Its report is posted to the user's chat when it finishes.",
             ["title": ["type": "string", "description": "Short name shown to the user, e.g. \"Weather bot deploy\"."], "prompt": ["type": "string", "description": "Complete, self-contained instructions for the background session."]], required: ["title", "prompt"]),
        tool("list_background_tasks", "Background tasks with their status (running, finished, failed), running time and report.", [:]),
        tool("watch_chat", "Watch a Telegram chat for the user: every few minutes Dictator reads new messages there and asks a separate agent session whether they matter by the user's instructions; only important ones are posted to the user's chat. Use it for requests like \"look at Design Team and tell me if something important comes up\". Use these automations instead of cron jobs, sleep loops or your own schedulers.",
             ["chat": ["type": "string", "description": "The chat to watch: @username, title or id, as for read_messages."], "title": ["type": "string", "description": "Optional short name shown to the user; defaults to the chat."], "instructions": ["type": "string", "description": "What counts as important, in the user's words, e.g. \"anything about the release or messages mentioning me\"."], "every_minutes": ["type": "integer", "description": "How often to check, 1 to 1440. Default 5."], "agent": agentParameter], required: ["chat"]),
        tool("schedule_task", "Run a prompt later or on a repeat (a reminder, a daily digest, a recurring check) in its own agent session; its answer is posted to the user's chat. Give at, in_minutes, or every_minutes (with at or in_minutes for the first run). For checks, the session can answer NOTHING to stay quiet. Use this instead of cron, at or sleep in the VM.",
             ["title": ["type": "string", "description": "Short name shown to the user, e.g. \"Morning digest\"."], "prompt": ["type": "string", "description": "Complete, self-contained instructions for each run."], "at": ["type": "string", "description": "First run as ISO 8601 with time zone, e.g. 2026-10-28T09:00:00+01:00."], "in_minutes": ["type": "integer", "description": "First run this many minutes from now."], "every_minutes": ["type": "integer", "description": "Repeat interval in minutes; 1440 is daily. Whole days keep the same local time across clock changes. Omit for a one-off."], "agent": agentParameter], required: ["title", "prompt"]),
        tool("set_timer", "Set a timer or a short reminder: after seconds, Dictator posts message to the user's chat at the exact time, counted from when the user sent their message (only your first 30 seconds of thinking count, so later in a long turn it counts from the call). Nothing runs when it rings, so it is on time to the second. Use it for \"timer for 10 seconds\", \"remind me in 5 minutes to call Anna\" (up to 24 hours); use schedule_task only when work has to be done at that time. Never sleep or poll to wait.",
             ["seconds": ["type": "integer", "description": "1 to 86400."], "message": ["type": "string", "description": "The text posted when it rings, in the user's language, e.g. \"⏰ 10 seconds are up\"."]], required: ["seconds", "message"]),
        tool("list_timers", "Timers that haven't rung yet in this chat, with seconds left.", [:]),
        tool("cancel_timer", "Cancel a timer by id.", ["id": ["type": "integer", "description": "The timer id from set_timer or list_timers."]], required: ["id"]),
        tool("list_automations", "Watched chats and scheduled jobs for this user, with their next run, last result and whether they are paused.", [:]),
        tool("remove_automation", "Delete a watch or scheduled job by id.", ["id": ["type": "integer", "description": "The automation id from list_automations."]], required: ["id"]),
        tool("pause_automation", "Pause or resume a watch or scheduled job.", ["id": ["type": "integer", "description": "The automation id."], "paused": ["type": "boolean", "description": "true to pause, false to resume."]], required: ["id", "paused"]),
        tool("create_agent", "Create a custom agent: a named specialist with its own instructions and its own memory (like a bot persona). The user can chat with it from the assistant sidebar, you can ask it things with ask_agent, and watches or schedules can run as it.",
             ["name": ["type": "string", "description": "Short unique name, e.g. \"Translator\" or \"Release manager\"."], "instructions": ["type": "string", "description": "Its role, tone, knowledge and rules, written as instructions to it."], "speed": ["type": "string", "enum": ["auto", "fast", "deep"], "description": "fast: a quick, cheap model for simple jobs; deep: the main model thinking harder; auto (default): picked per message."]], required: ["name", "instructions"]),
        tool("list_agents", "Custom agents the user has, with their instructions.", [:]),
        tool("ask_agent", "Send a message to a custom agent and get its answer right away. Its memory is the same one the user talks to in its chat, so it knows what the user told it there (call notes, research, decisions). Any agent can ask any other agent; include the context it needs. Use it for quick questions; for whole jobs use delegate_to_agent, and to ask several agents at once use ask_agents.",
             ["agent": ["type": "string", "description": "The agent's name or id."], "message": ["type": "string", "description": "What to ask or tell it."], "from": ["type": "string", "description": "Who is asking: your agent name if you are a custom agent. Default: the user's main assistant."]], required: ["agent", "message"]),
        tool("ask_agents", "Ask several custom agents at once and get all their answers together; they work in parallel, so this is much faster than asking one by one. Up to 5 questions.",
             ["questions": ["type": "array", "items": ["type": "object", "properties": ["agent": ["type": "string", "description": "The agent's name or id."], "message": ["type": "string", "description": "What to ask it, with the context it needs."]], "required": ["agent", "message"]], "description": "One entry per agent."], "from": ["type": "string", "description": "Your agent name if you are a custom agent."]], required: ["questions"]),
        tool("delegate_to_agent", "Hand a whole job to a custom agent: it works on it in the background in its own role while you and the user keep going, and its result comes back to this chat when it is done (you get a turn to use it, then reply to the user). Use it for work that takes more than a minute (research, drafting, monitoring a booking, calling around); for quick questions use ask_agent. Several jobs can run at once.",
             ["agent": ["type": "string", "description": "The agent's name or id."], "task": ["type": "string", "description": "Complete, self-contained instructions: goal, context, constraints and what to report back. It has none of this conversation."], "title": ["type": "string", "description": "Short name shown to the user."], "wake": ["type": "boolean", "description": "true (default): you get a turn when it finishes to continue the work; false: its report is just posted to the user's chat."], "from": ["type": "string", "description": "Your agent name if you are a custom agent."]], required: ["agent", "task"]),
        tool("mission_create", "Start a mission: a long-running real-world job that you see through over hours or days, like getting quotes from hotels, booking or changing a reservation, assigning work to people and checking on it, or buying something. It keeps the contacts, their state, offers and follow-ups, survives restarts, and wakes you when a follow-up is due. Use it whenever a job means messaging people and waiting for answers.",
             ["title": ["type": "string", "description": "Short name shown to the user, e.g. \"Lisbon hotel, 12-15 May\"."], "goal": ["type": "string", "description": "What done looks like, with every detail you know: dates, people, budget, must-haves."], "kind": ["type": "string", "enum": Missions.kinds], "autonomy": ["type": "string", "enum": ["draft", "send"], "description": "draft (default): show every message to the user before sending; send: the user lets you message contacts on your own within the rules. Payments and bookings always need the user."], "rules": ["type": "string", "description": "The user's limits: max price, tone, language, who not to contact, quiet hours."], "budget": ["type": "string"], "deadline": ["type": "string", "description": "ISO 8601 with time zone."], "agent": agentParameter], required: ["title", "goal"]),
        tool("mission_list", "Missions with their status, contacts by state and next follow-up.", ["status": ["type": "string", "enum": ["open", "all"] + Mission.Status.allCases.map(\.rawValue), "description": "open (default) or all."]]),
        tool("mission_get", "A mission in full: goal, rules, contacts with status, offers and follow-ups, recent log and the safety rules to follow.", ["id": ["type": "integer"]], required: ["id"]),
        tool("mission_update", "Change a mission: status (done when the goal is reached and verified, needs_user when you are waiting on the user, cancelled), goal, rules, budget, autonomy or deadline, or add a note to its log (what you did, what was decided).",
             ["id": ["type": "integer"], "status": ["type": "string", "enum": Mission.Status.allCases.map(\.rawValue)], "note": ["type": "string"], "goal": ["type": "string"], "rules": ["type": "string"], "budget": ["type": "string"], "autonomy": ["type": "string", "enum": ["draft", "send"]], "deadline": ["type": "string", "description": "ISO 8601 with time zone."]], required: ["id"]),
        tool("mission_contact", "Add or update a contact in a mission (a hotel, a host, a seller, an employee), found by name. Record each message you send with contacted, set when to follow up if they don't answer, and save offers and their status as they come in.",
             ["id": ["type": "integer", "description": "The mission id."], "name": ["type": "string"], "channel": ["type": "string", "description": "telegram, email, phone, website or other."], "address": ["type": "string", "description": "@username, chat id, email, phone or URL."], "status": ["type": "string", "enum": Missions.contactStatuses], "note": ["type": "string"], "offer": ["type": "string", "description": "Their offer in short: price, dates, conditions, deadline to accept."], "contacted": ["type": "boolean", "description": "true when you just sent them a message."], "follow_up_minutes": ["type": "integer", "description": "Wake me to follow up after this many minutes without an answer; 0 cancels. Typical: 1440 for businesses, 120 for staff."], "follow_up": ["type": "string", "description": "What to do at the follow-up."]], required: ["id", "name"]),
        tool("update_agent", "Rename a custom agent or change its instructions or speed.", ["agent": ["type": "string", "description": "The agent's name or id."], "name": ["type": "string"], "instructions": ["type": "string"], "speed": ["type": "string", "enum": ["auto", "fast", "deep"], "description": "fast: a quick, cheap model for simple jobs; deep: the main model thinking harder; auto (default): picked per message."]], required: ["agent"]),
        tool("remove_agent", "Delete a custom agent.", ["agent": ["type": "string", "description": "The agent's name or id."]], required: ["agent"]),
        tool("create_hook", "Wire a custom agent or instructions into the Telegram app itself, so they run by themselves whenever the user does something there, outside this chat. Events: " + AppHook.Event.allCases.map { "\($0.rawValue): \($0.summary)" }.joined(separator: "; ") + ". For before_send, every message the user sends (in all chats, or only the chats listed) is rewritten before it goes out, e.g. fix grammar and typos, translate work chats to English, soften the tone; the message box glows while it runs, and the user's own text is sent if it fails or takes too long. before_edit does the same when the user edits a message, before_caption for the caption of photos, videos and files, and before_story_post for a story caption. message_received runs you (or the agent) a few seconds after new messages arrive in the chats listed, or in any one-to-one chat when chats is left out, and posts your short note to this chat unless you answer NOTHING; use it for things like \"tell me right away when my landlord writes\", \"when someone asks about the meeting, reply with the Zoom link\" or \"save every receipt someone sends me\". It runs list group chats explicitly. mention_received is the same for messages that mention the user or reply to them, and covers every group when chats is left out (\"tell me when someone needs me in the work groups\"). message_sent, chat_opened and link_opened run you after the user sends messages, opens a chat or opens a web link (in every chat unless chats are listed), e.g. \"keep a reading list of the links I open\" or \"when I open the team chat, tell me what I missed\". call_ended runs you after a call ends (\"after a call with a client, remind me to send a follow-up\"). voice_received runs you on voice messages and round videos, in one-to-one chats unless chats are listed (\"summarize long voice notes for me\"). gift_received runs you when the user gets a gift (\"draft a thank-you for gifts\"). member_joined runs you when people join a group (\"welcome new members of my group\"). download_finished runs you when a file finishes downloading (\"move downloaded invoices to my Invoices folder\"). Use it whenever the user wants their messages changed automatically (\"always fix my grammar\", \"make my messages to my boss polite\"); a hook for both sending and editing is two hooks. Prefer a custom agent the user made for the job; otherwise give the instructions directly. To put a custom agent into a Telegram chat or group (\"add Oleg here\"), use add_agent_to_chat, not create_hook.",
             ["event": ["type": "string", "enum": AppHook.Event.allCases.map(\.rawValue), "description": "When it runs."], "instructions": ["type": "string", "description": "What to do with the message, e.g. \"Fix grammar, spelling and punctuation; change nothing else.\" Optional when agent is given."], "agent": ["type": "string", "description": "A custom agent (name or id, see list_agents) whose role and instructions it runs with."], "chats": ["type": "array", "items": ["type": "string"], "description": "Numeric chat ids (from list_chats or chat_info) it is limited to. Leave out for every chat."], "title": ["type": "string", "description": "Short name shown to the user, e.g. \"Grammar\"."]], required: ["event"]),
        tool("add_agent_to_chat", "Add a custom agent to a Telegram chat or group, so it is in that chat: its avatar joins the header of the assistant chat for that Telegram chat, it answers there when a message starts with its name (\"Oleg, …\"), and it tells the user when someone in the chat mentions or replies to them. Use it for \"add <agent> here\", \"добавь сюда агента X\", \"put the translator in the work group\"; never watch_chat, schedule_task or create_hook for that. The agent must already exist (list_agents); if it does not, ask the user whether to create it first, never create one silently. In an assistant chat that belongs to a Telegram chat, here is the chat id from its context line.",
             ["agent": ["type": "string", "description": "The custom agent's name or id."], "chat": ["type": "string", "description": "The Telegram chat's numeric id (from the context line, list_chats or chat_info)."]], required: ["agent", "chat"]),
        tool("remove_agent_from_chat", "Take a custom agent out of a Telegram chat it was added to with add_agent_to_chat (the user can also send \"/kick <name>\"). The agent itself stays.",
             ["agent": ["type": "string", "description": "The custom agent's name or id."], "chat": ["type": "string", "description": "The Telegram chat's numeric id."]], required: ["agent", "chat"]),
        tool("list_hooks", "Hooks that run in the Telegram app: event, instructions, agent, chats, whether paused, and how often they ran.", [:]),
        tool("pause_hook", "Pause or resume a hook.", ["id": ["type": "integer", "description": "The hook id."], "paused": ["type": "boolean", "description": "true to pause, false to resume."]], required: ["id", "paused"]),
        tool("remove_hook", "Delete a hook.", ["id": ["type": "integer", "description": "The hook id."]], required: ["id"]),
        tool("update_hook", "Change a hook's title, instructions or the chats it covers.", ["id": ["type": "integer", "description": "The hook id."], "title": ["type": "string"], "instructions": ["type": "string"], "chats": ["type": "array", "items": ["type": "string"], "description": "Numeric chat ids it is limited to; an empty list for every chat."]], required: ["id"]),
        tool("update_automation", "Change a watch or scheduled job: its title, prompt, how often it runs, its next run, or the chat a watch reads.", ["id": ["type": "integer", "description": "The automation id from list_automations."], "title": ["type": "string"], "prompt": ["type": "string", "description": "New instructions for each run."], "every_minutes": ["type": "integer", "description": "How often it runs; for a watch 1 to 1440, for a job 0 makes it a one-off."], "at": ["type": "string", "description": "Next run as ISO 8601 with time zone."], "chat": ["type": "string", "description": "The chat a watch reads, as for watch_chat."]], required: ["id"]),
        tool("create_group", "Create an agent group: a chat in the assistant sidebar where several custom agents answer the user's message at once, each from its own role. The first agent leads and writes the summary when summaries are on.", ["name": ["type": "string", "description": "Short unique name, e.g. \"Trip planners\"."], "members": ["type": "array", "items": ["type": "string"], "description": "Up to \(AgentGroups.maximumMembers) agents (names or ids), the lead first."], "discuss": ["type": "boolean", "description": "true: after the first answers, members see each other's and may add or disagree once. Costs more."], "summary": ["type": "boolean", "description": "true: the lead combines the answers into one reply. Costs more."]], required: ["name", "members"]),
        tool("list_groups", "Agent groups with their members, lead and settings.", [:]),
        tool("update_group", "Rename an agent group, change its members (the lead first) or turn its discussion and summary rounds on or off.", ["group": ["type": "string", "description": "The group's name or id."], "name": ["type": "string"], "members": ["type": "array", "items": ["type": "string"], "description": "The full new member list as strings (names, or ids like \"3\"), the lead first; up to \(AgentGroups.maximumMembers) agents."], "discuss": ["type": "boolean"], "summary": ["type": "boolean"]], required: ["group"]),
        tool("remove_group", "Delete an agent group. Its agents stay.", ["group": ["type": "string", "description": "The group's name or id."]], required: ["group"])
    ] + loopTools)
}

final class TaskToolHandler: ToolHandler {
    static let maximumAskDepth = 3
    static let maximumFanOut = 5
    static let maximumOpenAsks = 12

    private let tasks: BackgroundTasks?
    private let automations: Automations?
    let agents: CustomAgents?
    private let missions: Missions?
    private let timers: ChatTimers?
    private let appHooks: AppHooks?
    let groups: AgentGroups?
    var loops: ChatLoops?
    private let account: (String) -> String?
    private let lock = NSLock()
    private var chains: [String: [Int]] = [:]
    private var depths: [String: Int] = [:]
    let calling: (String) -> ActiveCaller

    init(tasks: BackgroundTasks?, automations: Automations?, agents: CustomAgents?, missions: Missions? = nil, timers: ChatTimers? = nil, appHooks: AppHooks? = nil, groups: AgentGroups? = nil, account: @escaping (String) -> String?, callingSession: ((String) -> String?)? = nil, calling: ((String) -> ActiveCaller)? = nil) {
        self.tasks = tasks
        self.groups = groups
        self.appHooks = appHooks
        self.timers = timers
        self.missions = missions
        self.automations = automations
        self.agents = agents
        self.account = account
        self.calling = calling ?? callingSession.map { session in { ActiveCaller(session: session($0)) } } ?? { [weak tasks] tool in tasks?.callingCaller(tool: tool) ?? ActiveCaller() }
    }

    func callingSession(_ tool: String) -> String? {
        return calling(tool).session
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        let arguments = ToolArguments(body)
        switch tool {
        case "start_background_task":
            guard let tasks else { return .fail(ToolCatalog.tasks.unavailable) }
            return .from(tasks.start(title: arguments.string("title"), prompt: arguments.string("prompt"))) { task in
                ["id": task.id, "status": "started", "message": "Running in its own session. The report will be posted to the user's chat when it is done; tell the user it started."]
            }
        case "list_background_tasks":
            guard let tasks else { return .fail(ToolCatalog.tasks.unavailable) }
            return .ok(["tasks": tasks.all.reversed().map(\.json)])
        case "mission_create", "mission_list", "mission_get", "mission_update", "mission_contact":
            return mission(tool, arguments)
        case "set_timer", "list_timers", "cancel_timer":
            return timer(tool, arguments)
        case "watch_chat", "schedule_task", "list_automations", "remove_automation", "pause_automation", "update_automation":
            return automation(tool, arguments)
        case "create_group", "list_groups", "update_group", "remove_group":
            return group(tool, arguments)
        case "create_agent", "list_agents", "ask_agent", "ask_agents", "delegate_to_agent", "update_agent", "remove_agent":
            return agent(tool, arguments)
        case "create_hook", "list_hooks", "pause_hook", "remove_hook", "update_hook", "add_agent_to_chat", "remove_agent_from_chat":
            return appHook(tool, arguments)
        case ChatLoops.nextTool:
            guard let loops else { return .fail("loops are not available in this mode") }
            return .from(loops.next(session: callingSession(tool), delay: arguments.int("delay_seconds"), reason: arguments.optionalString("reason"), stop: arguments.bool("stop") ?? false, quiet: arguments.bool("quiet") ?? false)) { $0 }
        default:
            return .fail("unknown tasks action")
        }
    }

    private func timer(_ tool: String, _ arguments: ToolArguments) -> ToolReply {
        guard let timers else {
            return .fail("timers are not available in this mode")
        }
        let chat = account(tool)
        switch tool {
        case "set_timer":
            return .from(timers.set(seconds: arguments.int("seconds"), message: arguments.string("message"), chat: chat)) { timer in
                ["timer": timer.json, "message": timer.ringsAtOnce ? "The time had already passed since the user's message, so it rings right now; tell the user in one short line." : "Set. It rings on its own at rings_at; confirm in one short line and don't wait for it."]
            }
        case "list_timers":
            return .ok(["timers": timers.list(chat: chat).map(\.json)])
        default:
            let cancelled = arguments.int("id").map { timers.cancel(id: $0, chat: chat) } ?? false
            return cancelled ? .ok(["cancelled": true]) : .fail("no pending timer with that id in this chat")
        }
    }

    private func agent(_ tool: String, _ arguments: ToolArguments) -> ToolReply {
        guard let agents else {
            return .fail("custom agents are not available in this mode")
        }
        switch tool {
        case "create_agent":
            let evaluation = callingSession(tool).flatMap { EvalChats.contains($0) ? $0 : nil }
            return .from(agents.create(name: arguments.string("name"), instructions: arguments.string("instructions"), speed: arguments.optionalString("speed"), scratchFor: evaluation)) { agent in
                ["agent": agent.json, "message": "Created. It shows in the user's assistant sidebar, where they can chat with it directly. Use ask_agent to talk to it."]
            }
        case "list_agents":
            let evaluation = callingSession(tool).map(EvalChats.contains) ?? false
            return .ok(["agents": (evaluation ? agents.all : agents.visible).map(\.json)])
        case "ask_agents":
            return askMany(arguments)
        default:
            break
        }
        guard let agent = agents.find(arguments["agent"]) else {
            return .fail("no such agent; call list_agents")
        }
        switch tool {
        case "ask_agent":
            return ask(agent, arguments)
        case "delegate_to_agent":
            return delegate(agent, arguments)
        case "update_agent":
            return .from(agents.update(id: agent.id, name: arguments.optionalString("name"), instructions: arguments.optionalString("instructions"), speed: arguments.optionalString("speed"))) { agent in
                ["agent": agent.json, "message": "Updated."]
            }
        default:
            let removal = agents.remove(id: agent.id, automations: automations, appHooks: appHooks, groups: groups)
            return .ok(["removed": agent.name, "automations": removal?.automations ?? 0, "hooks": removal?.hooks ?? 0, "groups": removal?.groups ?? [], "left_groups": removal?.left ?? []])
        }
    }

    private struct Caller {
        let session: String?
        let agent: CustomAgent?
        let chain: [Int]
        var automatic = false
        var sessionAgent: CustomAgent?
        var called = Date()
        var answering: Set<Int> = []
        var depth = 0
        var ambiguous = false

        var description: String {
            let who = agent.map { "Your fellow agent \"\($0.name)\"" } ?? BackgroundTasks.mainAssistant
            guard automatic else {
                return who
            }
            return (agent == nil ? "An automatic run" : who + ", in an automatic run") + TaskToolHandler.automaticRun
        }

        var isKnown: Bool {
            return session != nil
        }
    }

    private func caller(_ tool: String, _ arguments: ToolArguments) -> Caller {
        let called = Date()
        let found = calling(tool)
        let session = found.session
        var agent = session.flatMap { agents?.agent(forSession: $0) }
        if agent == nil, let session, let id = tasks?.delegatedAgent(runKey: session) {
            agent = agents?.find(id)
        }
        let sessionAgent = agent
        let from = arguments.trimmed("from")
        if agent == nil, !from.isEmpty {
            agent = agents?.find(from)
        }
        lock.lock()
        var (chain, answering, floor) = TaskToolHandler.chain(of: session, agent: agent?.id, open: chains, depths: depths)
        lock.unlock()
        if let agent, !chain.contains(agent.id) {
            chain.append(agent.id)
        }
        let origin = session.map { tasks?.originSession($0) ?? $0 }
        return Caller(session: session, agent: agent, chain: chain, automatic: origin.map(AppHooks.capsWrites) ?? false, sessionAgent: sessionAgent, called: called, answering: answering, depth: max(chain.count, floor), ambiguous: found.ambiguous)
    }

    static let automaticRun = " started by a hook or an automation, which may pass on text written by someone other than the user,"

    static func chain(of session: String?, agent: Int?, open: [String: [Int]], depths: [String: Int] = [:]) -> (chain: [Int], answering: Set<Int>, floor: Int) {
        if let session {
            return (open[session] ?? [], [], depths[session] ?? 0)
        }
        func deepest(_ chains: [[Int]]) -> [Int] {
            return chains.max { left, right in
                return left.count != right.count ? left.count < right.count : right.lexicographicallyPrecedes(left)
            } ?? []
        }
        func recorded(_ keys: Dictionary<String, [Int]>.Keys) -> Int {
            return keys.compactMap { depths[$0] }.max() ?? 0
        }
        let answering = Set(open.values.joined())
        guard let agent else {
            return (deepest(Array(open.values)), answering, recorded(open.keys))
        }
        let own = open.filter { $0.value.last == agent }
        guard own.isEmpty else {
            return (deepest(Array(own.values)), answering, recorded(own.keys))
        }
        return ([], answering, max(deepest(Array(open.values)).count, recorded(open.keys)))
    }

    private func refusal(asking agent: CustomAgent, by caller: Caller) -> String? {
        if caller.ambiguous {
            return BackgroundTasks.ambiguousCaller
        }
        if caller.agent?.id == agent.id {
            return "an agent can't ask itself"
        }
        if caller.chain.contains(agent.id) || caller.answering.contains(agent.id) {
            return "\(agent.name) is already answering a question in this chain; answer without it to avoid a loop"
        }
        if caller.depth >= TaskToolHandler.maximumAskDepth {
            return "agents are already \(TaskToolHandler.maximumAskDepth) levels deep in questions; answer with what you have"
        }
        return nil
    }

    static func tooManyOpenAsks(_ open: Int) -> String {
        return "\(open) questions between agents are already waiting for an answer; answer with what you have"
    }

    private func answer(_ agent: CustomAgent, message: String, caller: Caller, tool: String, of count: Int = 1) -> Result<String, HarnessFailure> {
        guard let agents else {
            return .failure(HarnessFailure("custom agents are not available in this mode"))
        }
        lock.lock()
        guard chains.count < TaskToolHandler.maximumOpenAsks else {
            let open = chains.count
            lock.unlock()
            return .failure(HarnessFailure(TaskToolHandler.tooManyOpenAsks(open)))
        }
        let taken = chains[agent.chatKey] != nil
        let session = agents.session(for: agent, busy: taken)
        let busy = session != agent.chatKey
        let key = chains[session] == nil ? session : "\(session)-\(UUID().uuidString.prefix(6))"
        chains[key] = caller.chain + [agent.id]
        if caller.depth > caller.chain.count {
            depths[key] = caller.depth + 1
        }
        lock.unlock()
        let progress = AgentAskProgress(tool: tool, agent: agent.name, title: count > 1 ? CoreL10n.tr("task.askAgents", count) : nil, prefixed: count > 1) //TODOLANG
        progress.begin()
        defer {
            progress.end()
            lock.lock()
            chains[key] = nil
            depths[key] = nil
            lock.unlock()
        }
        return agents.ask(agent, message: message, from: caller.description, busy: busy, session: key, sender: caller.sessionAgent, callerChat: callerChat(caller), callerSession: caller.session, calledAt: caller.called, announces: caller.isKnown, onProgress: { progress.note($0) })
    }

    private func callerChat(_ caller: Caller) -> String? {
        return caller.session.map { session in
            let origin = tasks?.originSession(session) ?? session
            return tasks?.deliveryChat(forSession: origin) ?? origin
        }
    }

    private func ask(_ agent: CustomAgent, _ arguments: ToolArguments) -> ToolReply {
        let caller = caller("ask_agent", arguments)
        if let refusal = refusal(asking: agent, by: caller) {
            return .fail(refusal)
        }
        return .from(answer(agent, message: arguments.string("message"), caller: caller, tool: "ask_agent")) { reply in
            ["agent": agent.name, "reply": reply]
        }
    }

    private func askMany(_ arguments: ToolArguments) -> ToolReply {
        guard let agents else {
            return .fail("custom agents are not available in this mode")
        }
        let questions = (arguments["questions"] as? [[String: Any]]) ?? []
        guard !questions.isEmpty else {
            return .fail("questions is required: [{agent, message}]")
        }
        guard questions.count <= TaskToolHandler.maximumFanOut else {
            return .fail("ask at most \(TaskToolHandler.maximumFanOut) agents at once")
        }
        let caller = caller("ask_agents", arguments)
        if caller.ambiguous {
            return .fail(BackgroundTasks.ambiguousCaller)
        }
        var answers = [[String: Any]](repeating: [:], count: questions.count)
        let answersLock = NSLock()
        DispatchQueue.concurrentPerform(iterations: questions.count) { index in
            let question = questions[index]
            let message = (question["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var entry: [String: Any] = ["agent": question["agent"] ?? ""]
            if let agent = agents.find(question["agent"]) {
                entry["agent"] = agent.name
                if let refusal = refusal(asking: agent, by: caller) {
                    entry["error"] = refusal
                } else {
                    switch answer(agent, message: message, caller: caller, tool: "ask_agents", of: questions.count) {
                    case let .success(reply):
                        entry["reply"] = reply
                    case let .failure(failure):
                        entry["error"] = failure.message
                    }
                }
            } else {
                entry["error"] = "no such agent; call list_agents"
            }
            answersLock.lock()
            answers[index] = entry
            answersLock.unlock()
        }
        return .ok(["answers": answers])
    }

    static func headline(_ text: String, limit: Int = 50) -> String {
        let line = text.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard line.count > limit else {
            return line
        }
        let cut = line.prefix(limit)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    private func delegate(_ agent: CustomAgent, _ arguments: ToolArguments) -> ToolReply {
        guard let tasks else {
            return .fail(ToolCatalog.tasks.unavailable)
        }
        let caller = caller("delegate_to_agent", arguments)
        if caller.ambiguous {
            return .fail(BackgroundTasks.ambiguousCaller)
        }
        if caller.agent?.id == agent.id {
            return .fail("an agent can't delegate to itself; do the work yourself")
        }
        let task = arguments.string("task")
        let title = arguments.trimmed("title").isEmpty ? "\(agent.name): \(TaskToolHandler.headline(task))" : arguments.trimmed("title")
        let wake = (arguments["wake"] as? Bool) ?? true
        let started = tasks.start(title: title, prompt: task, chat: caller.session, delegation: BackgroundTasks.Delegation(agent: agent, caller: caller.description, wake: wake))
        if case let .success(job) = started {
            agents?.announce(agent, sender: caller.sessionAgent, callerChat: job.chat, message: job.prompt, .asked)
        }
        return .from(started) { started in
            ["id": started.id, "agent": agent.name, "status": "started", "message": wake ? "\(agent.name) is working on it in the background. You will get a turn with its result when it finishes; tell the user it started and don't wait or poll." : "\(agent.name) is working on it; its report will be posted to the user's chat."]
        }
    }

    private func mission(_ tool: String, _ arguments: ToolArguments) -> ToolReply {
        guard let missions else {
            return .fail("missions are not available in this mode")
        }
        func date(_ key: String) -> Result<Date?, HarnessFailure> {
            let raw = arguments.trimmed(key)
            guard !raw.isEmpty else {
                return .success(nil)
            }
            guard let parsed = ISO8601DateFormatter().date(from: raw) else {
                return .failure(HarnessFailure("\(key) must be ISO 8601 with a time zone, like 2026-05-12T14:00:00+01:00"))
            }
            return .success(parsed)
        }
        func number(_ key: String) -> Int? {
            return (arguments[key] as? NSNumber)?.intValue ?? Int(arguments.trimmed(key))
        }
        switch tool {
        case "mission_create":
            var agent: Int?
            if let reference = arguments["agent"], !((reference as? String)?.isEmpty ?? false) {
                guard let found = agents?.find(reference) else {
                    return .fail("no such agent; call list_agents")
                }
                agent = found.id
            }
            let deadline: Date?
            switch date("deadline") {
            case let .success(value):
                deadline = value
            case let .failure(failure):
                return .fail(failure.message)
            }
            let chat = tasks?.reportChat(tool: tool) ?? account(tool)
            return .from(missions.create(title: arguments.string("title"), goal: arguments.string("goal"), kind: arguments.optionalString("kind"), chat: chat, agent: agent, autonomy: arguments.optionalString("autonomy"), rules: arguments.optionalString("rules"), budget: arguments.optionalString("budget"), deadline: deadline)) { mission in
                ["mission": mission.json, "message": "Mission #\(mission.id) started. Add each contact with mission_contact as you reach out, with follow_up_minutes so you are woken if they don't answer."]
            }
        case "mission_list":
            let filter = arguments.trimmed("status").lowercased()
            let all = missions.all.reversed().filter { mission in
                switch filter {
                case "", "open": return mission.status.isOpen
                case "all": return true
                default: return mission.status.rawValue == filter
                }
            }
            return .ok(["missions": all.map(\.summary)])
        default:
            break
        }
        guard let id = number("id") else {
            return .fail("id is required; call mission_list")
        }
        switch tool {
        case "mission_get":
            guard let mission = missions.mission(id) else {
                return .fail("no such mission; call mission_list")
            }
            return .ok(["mission": mission.json])
        case "mission_update":
            let deadline: Date?
            switch date("deadline") {
            case let .success(value):
                deadline = value
            case let .failure(failure):
                return .fail(failure.message)
            }
            return .from(missions.update(id, status: arguments.optionalString("status"), note: arguments.optionalString("note"), goal: arguments.optionalString("goal"), rules: arguments.optionalString("rules"), budget: arguments.optionalString("budget"), autonomy: arguments.optionalString("autonomy"), deadline: deadline)) { mission in
                ["mission": mission.summary, "message": mission.status.isOpen ? "Saved; no need to read it back." : "Saved and closed; its follow-ups are cancelled. No need to read it back."]
            }
        default:
            let change = Missions.ContactChange(name: arguments.string("name"), channel: arguments.optionalString("channel"), address: arguments.optionalString("address"), status: arguments.optionalString("status"), note: arguments.optionalString("note"), offer: arguments.optionalString("offer"), contacted: (arguments["contacted"] as? Bool) ?? false, followUpMinutes: number("follow_up_minutes"), followUp: arguments.optionalString("follow_up"))
            return .from(missions.contact(id, change)) { mission in
                ["contact": mission.contacts.first { $0.name.caseInsensitiveCompare(change.name.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame }?.json ?? [:], "mission": mission.summary, "message": "Saved; no need to read it back."]
            }
        }
    }

    private func automation(_ tool: String, _ arguments: ToolArguments) -> ToolReply {
        guard let automations else {
            return .fail("automations are not available in this mode")
        }
        let reportTo = account(tool)
        var agent: Int?
        if let reference = arguments["agent"], !((reference as? String)?.isEmpty ?? false) {
            guard let found = agents?.find(reference) else {
                return .fail("no such agent; call list_agents")
            }
            agent = found.id
        } else if tool == "watch_chat" || tool == "schedule_task" {
            agent = ownAgent(tool, reportTo: reportTo)
        }
        let respond: (Result<Automation, HarnessFailure>, String) -> ToolReply = { result, message in
            .from(result) { ["automation": $0.json, "message": message] }
        }
        switch tool {
        case "watch_chat":
            return respond(automations.watch(chat: arguments.string("chat"), title: arguments.optionalString("title"), instructions: arguments.string("instructions"), everyMinutes: arguments.int("every_minutes"), reportTo: reportTo, agent: agent), "Watching. New messages are checked against the instructions and only important ones are reported to the user's chat. The user can pause or delete it in the assistant's sidebar.")
        case "schedule_task":
            let at = arguments.optionalString("at").flatMap { ISO8601DateFormatter().date(from: $0) }
            if arguments["at"] != nil && at == nil {
                return .fail("at must be an ISO 8601 date with a time zone, e.g. 2026-10-28T09:00:00+01:00")
            }
            return respond(automations.schedule(title: arguments.string("title"), prompt: arguments.string("prompt"), at: at, inMinutes: arguments.int("in_minutes"), everyMinutes: arguments.int("every_minutes"), reportTo: reportTo, agent: agent), "Scheduled. The result is posted to the user's chat when it runs.")
        case "list_automations":
            let mine = automations.all.filter { TaskToolHandler.sameAccount($0.reportTo, reportTo) }
            return .ok(["automations": mine.map(\.json), "now": ISO8601DateFormatter().string(from: Date())])
        default:
            break
        }
        guard let id = arguments.int("id"), automations.all.contains(where: { $0.id == id && TaskToolHandler.sameAccount($0.reportTo, reportTo) }) else {
            return .fail("no automation with that id; call list_automations")
        }
        switch tool {
        case "update_automation":
            let at = arguments.optionalString("at").flatMap { ISO8601DateFormatter().date(from: $0) }
            if arguments["at"] != nil && at == nil {
                return .fail("at must be an ISO 8601 date with a time zone, e.g. 2026-10-28T09:00:00+01:00")
            }
            return respond(automations.update(id: id, title: arguments.optionalString("title"), instructions: arguments.optionalString("prompt") ?? arguments.optionalString("instructions"), everyMinutes: arguments.int("every_minutes"), at: at, chat: arguments.optionalString("chat")), "Updated.")
        case "remove_automation":
            let removed = arguments.int("id").map { automations.remove(id: $0) } ?? false
            return removed ? .ok(["removed": true]) : .fail("no automation with that id")
        default:
            let paused = arguments.bool("paused") ?? true
            let done = arguments.int("id").map { automations.setPaused(id: $0, paused) } ?? false
            return done ? .ok(["paused": paused]) : .fail("no automation with that id")
        }
    }
}

extension TaskToolHandler {
    func appHook(_ tool: String, _ arguments: ToolArguments) -> ToolReply {
        guard let appHooks else {
            return .fail("hooks are not available in this mode")
        }
        switch tool {
        case "create_hook":
            var agentId: Int?
            let reportTo = account(tool)
            if let reference = arguments.optionalString("agent"), !reference.trimmingCharacters(in: .whitespaces).isEmpty {
                guard let agent = agents?.find(reference) else {
                    return .fail("there is no custom agent \(reference); see list_agents")
                }
                agentId = agent.id
            } else {
                agentId = ownAgent(tool, reportTo: reportTo)
            }
            let chats = (arguments["chats"] as? [Any])?.map { "\($0)" }
            return .from(appHooks.create(event: arguments.string("event"), instructions: arguments.optionalString("instructions") ?? "", title: arguments.optionalString("title"), agent: agentId, chats: chats, reportTo: reportTo)) { hook in
                ["hook": hook.json, "message": "Done. It runs in the Telegram app from now on. The user can ask you to pause or remove it."]
            }
        case "list_hooks":
            let caller = account(tool)
            return .ok(["hooks": appHooks.all.filter { TaskToolHandler.sameAccount($0.reportTo, caller) }.map(appHooks.status)])
        case "add_agent_to_chat", "remove_agent_from_chat":
            return chatAgent(tool, arguments, appHooks)
        case "pause_hook", "remove_hook", "update_hook":
            let caller = account(tool)
            if let id = arguments.int("id"), let hook = appHooks.all.first(where: { $0.id == id }), !TaskToolHandler.sameAccount(hook.reportTo, caller) {
                return .fail("no hook #\(id)")
            }
            return changeHook(tool, arguments, appHooks)
        default:
            return .fail("unknown tasks action")
        }
    }

    func chatAgent(_ tool: String, _ arguments: ToolArguments, _ appHooks: AppHooks) -> ToolReply {
        let reference = arguments.optionalString("agent")?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !reference.isEmpty else {
            return .fail("agent is required: the custom agent's name or id")
        }
        guard let agent = agents?.find(reference) else {
            return .fail("there is no custom agent \(reference) (see list_agents). Ask the user whether to create it with create_agent; don't create it without asking.")
        }
        guard let chat = arguments["chat"].map({ ($0 as? NSNumber)?.stringValue ?? "\($0)" }), !chat.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .fail("chat is required: the Telegram chat's numeric id")
        }
        let caller = account(tool)
        if tool == "remove_agent_from_chat" {
            let changed = appHooks.removeFromChat(agent: agent.id, chat: chat, account: caller)
            return changed > 0 ? .ok(["removed": true, "agent": agent.name, "message": "\(agent.name) is out of that chat now. The agent itself stays."]) : .fail("\(agent.name) isn't in that chat")
        }
        return .from(appHooks.addToChat(agent: agent.id, chat: chat, reportTo: caller)) { result in
            let message = result.added ? "Added. \(agent.name) is in that chat now: its avatar shows in the header of the assistant chat for it, it answers there when a message starts with \"\(agent.name), …\", and it tells the user when someone in the chat mentions or replies to them. \"/kick \(agent.name)\" takes it out. Tell the user in one or two lines." : "\(agent.name) is already in that chat; nothing changed."
            return ["hook": result.hook.json, "agent": agent.name, "added": result.added, "message": message]
        }
    }

    static func sameAccount(_ owner: String?, _ caller: String?) -> Bool {
        guard let owner, let caller else {
            return true
        }
        return Automations.account(owner) == Automations.account(caller)
    }

    func changeHook(_ tool: String, _ arguments: ToolArguments, _ appHooks: AppHooks) -> ToolReply {
        switch tool {
        case "pause_hook":
            guard let id = arguments.int("id") else {
                return .fail("id is required")
            }
            return .from(appHooks.pause(id: id, paused: arguments.bool("paused") ?? true)) { hook in
                ["hook": hook.json]
            }
        case "remove_hook":
            guard let id = arguments.int("id") else {
                return .fail("id is required")
            }
            return appHooks.remove(id: id) ? .ok(["removed": id]) : .fail("no hook #\(id)")
        case "update_hook":
            guard let id = arguments.int("id") else {
                return .fail("id is required")
            }
            var chats: [String]??
            if let raw = arguments["chats"] {
                if raw is NSNull || (raw as? String)?.trimmingCharacters(in: .whitespaces).lowercased() == "all" {
                    chats = .some(nil)
                } else if let list = raw as? [Any] {
                    chats = .some(list.isEmpty ? nil : list.map { ($0 as? NSNumber)?.stringValue ?? "\($0)" })
                } else {
                    return .fail("chats must list numeric chat ids, or be an empty list for every chat")
                }
            }
            return .from(appHooks.update(id: id, title: arguments.optionalString("title"), instructions: arguments.optionalString("instructions"), chats: chats)) { hook in
                ["hook": hook.json, "message": "Updated."]
            }
        default:
            return .fail("unknown tasks action")
        }
    }
}

extension TaskToolHandler {
    func ownAgent(_ tool: String, reportTo: String?) -> Int? {
        guard let session = callingSession(tool), let agent = agents?.agent(forSession: session) else {
            return nil
        }
        if let chat = CustomAgents.groupChat(forSession: session), chat != reportTo {
            return nil
        }
        return agent.id
    }

    func groupJSON(_ group: AgentGroup) -> [String: Any] {
        let all = agents?.all ?? []
        return group.json.merging(["member_names": group.members.compactMap { id in all.first { $0.id == id }?.name }]) { $1 }
    }

    func group(_ tool: String, _ arguments: ToolArguments) -> ToolReply {
        guard let groups, let agents else {
            return .fail("agent groups are not available in this mode")
        }
        var members: [Int]?
        switch AgentGroups.memberIds(arguments["members"], agents: agents) {
        case let .success(value)?:
            members = value
        case let .failure(failure)?:
            return .fail(failure.message)
        case nil:
            members = nil
        }
        switch tool {
        case "list_groups":
            return .ok(["groups": groups.all.map(groupJSON)])
        case "create_group":
            return .from(groups.create(name: arguments.string("name"), members: members ?? [], discuss: arguments.bool("discuss"), summary: arguments.bool("summary"))) { group in
                ["group": self.groupJSON(group), "message": "Created. It shows in the user's assistant sidebar as a group chat where its agents answer at once."]
            }
        default:
            break
        }
        guard let group = groups.find(arguments["group"]) else {
            return .fail("no such group; call list_groups")
        }
        if tool == "remove_group" {
            groups.remove(id: group.id)
            return .ok(["removed": group.name])
        }
        return .from(groups.update(id: group.id, name: arguments.optionalString("name"), members: members, discuss: arguments.bool("discuss"), summary: arguments.bool("summary"))) { group in
            ["group": self.groupJSON(group), "message": "Updated."]
        }
    }
}
