import Foundation

extension ToolCatalog {
    static let ruleProperty: [String: Any] = ["type": "string", "enum": ["allow", "confirm", "deny"], "description": "allow runs, confirm asks the user each time, deny blocks."]

    public static let harness = ToolService(id: "harness", instructions: "Dictator itself: everything the user can do in the Dictator app, done from chat. Settings that loosen security or raise spending ask the user to approve on the Mac; keys and secret values are never reachable.", unavailable: "Dictator controls are not available in this mode", timeout: 330, tools: [
        tool("status", "Dictator at a glance: model, effort, provider, AI requests used today and the daily limit, internet access, VM resources, installed plugins, connected Mac MCP servers, custom agents and automations.", [:]),
        tool("list_models", "Models the user's provider offers, to pick one for set_model.", [:]),
        tool("set_model", "Switch the model and/or reasoning effort for every chat right away, like the model chip in the chat input. effort: \"\" (the model's default) or one of the levels the model supports (status lists them); an unsupported level is sent as the nearest one the model has.",
             ["model": ["type": "string", "description": "Model id from list_models, e.g. anthropic/claude-sonnet-5.5."], "effort": ["type": "string", "enum": ["", "none", "minimal", "low", "medium", "high", "xhigh", "max"]], "priority": ["type": "boolean", "description": "ChatGPT plan only: priority processing, about a quarter faster per step but it uses the plan's limits faster."]]),
        tool("set_daily_limit", "Change how many AI requests the agent may make per day (a spending cap); 0 removes the cap. Raising it or removing the cap asks the user on the Mac.", ["limit": ["type": "integer", "minimum": 0, "maximum": 100000]], required: ["limit"]),
        tool("set_vm_resources", "Change your VM's CPUs, memory or disk (omit what stays). The disk can only grow, and growing it asks the user on the Mac. The VM restarts on its own once your reply and running background tasks finish; tell the user.", ["cpus": ["type": "integer", "minimum": 1], "memory_gb": ["type": "integer", "minimum": 2], "disk_gb": ["type": "integer", "maximum": 512]]),
        tool("set_internet", "Give your VM internet access or take it away (AI requests and Telegram actions keep working without it). Turning it on asks the user on the Mac. The VM restarts on its own once your reply and running background tasks finish; tell the user.", ["enabled": ["type": "boolean"]], required: ["enabled"]),
        tool("install_packages", "Install Debian (apt) or Python (pip) packages into your VM for good: they are baked into its base snapshot, so they survive resets and are ready in every later run. Python 3 (also as python) with requests, bs4, lxml, Pillow, numpy, pandas, matplotlib, pypdf, docx, openpyxl, and yt-dlp, plus ffmpeg, ImageMagick, poppler-utils, tesseract, jq and ripgrep are already there. The VM restarts on its own once your reply and running background tasks finish (a few minutes the first time); tell the user. To use a pip package right now as well, also run pip install --user <name>.", ["apt": ["type": "array", "items": ["type": "string"]], "pip": ["type": "array", "items": ["type": "string"], "description": "Names, optionally with a version like requests==2.32.3."]]),
        tool("add_mac_server", "Connect an MCP server for the user: a preset id from mcp__plugins__list_plugins (mac_servers: local apps like blender, online apps like notion and linear that sign in through the user's browser with no keys, or figma, which talks to the Figma desktop app on the Mac), or a custom one with name and either command (runs on the Mac) or url (an online https MCP server). The user approves on the Mac; online apps open their sign-in page. Each tool then follows its rule: every tool asks first until the user allows it in Dictator.",
             ["id": ["type": "string", "description": "Preset id (blender, files, playwright, notion, linear, …, or a saved .md preset) or a new id a-z 0-9 -."], "name": ["type": "string", "description": "Custom servers only."], "command": ["type": "string", "description": "Custom local servers only: the program and arguments, e.g. npx -y @modelcontextprotocol/server-github."], "url": ["type": "string", "description": "Custom online servers only: the https address of its MCP endpoint."], "secrets": ["type": "array", "items": ["type": "string"], "description": "Secret names passed to the server as environment variables."]], required: ["id"]),
        tool("add_vm_server", "Add an MCP server that runs inside your VM (stdio): command and args as you would run it in your terminal, e.g. npx with [\"-y\", \"@modelcontextprotocol/server-everything\"], or uvx, python3 -m, a binary in ~/.local/bin. Install what it needs first and check the command starts; Node isn't preinstalled, so for npx unpack the nodejs.org linux tarball for your CPU into ~/.local without sudo, and for uvx run the astral.sh uv installer. secrets names variables from ~/.harness/secrets.env it needs. Its tools appear as mcp__<id>__* after the agent restarts, which happens on its own once your current reply and running background tasks finish (about a minute); tell the user that. Use add_mac_server instead for apps on the user's Mac.", ["id": ["type": "string", "description": "a-z, 0-9, - and _"], "command": ["type": "string"], "args": ["type": "array", "items": ["type": "string"]], "secrets": ["type": "array", "items": ["type": "string"]]], required: ["id", "command"]),
        tool("remove_vm_server", "Remove an MCP server that runs inside your VM; the agent restarts on its own once the current reply finishes.", ["id": ["type": "string"]], required: ["id"]),
        tool("list_vm_servers", "MCP servers that run inside your VM, with their commands.", [:]),
        tool("remove_mac_server", "Disconnect and forget a Mac MCP server.", ["id": ["type": "string"]], required: ["id"]),
        tool("set_mac_server_enabled", "Turn a connected Mac MCP server off or back on.", ["id": ["type": "string"], "enabled": ["type": "boolean"]], required: ["id", "enabled"]),
        tool("set_mac_tool_rule", "Set the rule for one tool of a Mac MCP server. Making it allow asks the user on the Mac.", ["server": ["type": "string"], "tool": ["type": "string"], "rule": ruleProperty], required: ["server", "tool", "rule"]),
        tool("telegram_permissions", "What you may do in Telegram for macOS: the rule for every action, blocked chats and the message limit.", [:]),
        tool("set_telegram_permission", "Set the rule for a Telegram action (as listed by telegram_permissions). Loosening a rule asks the user on the Mac; tightening is immediate.", ["action": ["type": "string"], "rule": ruleProperty], required: ["action", "rule"]),
        tool("block_chat", "Stop yourself from reading or acting in a chat (@username or id). Unblocking asks the user on the Mac.", ["chat": ["type": "string"], "blocked": ["type": "boolean", "description": "false to unblock."]], required: ["chat"]),
        tool("set_full_access", "Turn Full Access for Telegram actions on (what the user asks for runs without asking, sending included; deleting, editing, blocking, leaving chats, privacy and admin changes and starting a live location share still ask, and so does anything a hook or an automation writes) or off (the per-action rules apply; off is the default). Turning it on asks the user on the Mac.", ["enabled": ["type": "boolean"]], required: ["enabled"]),
        tool("set_auto_approve", "Whether your own commands in the VM run without asking (true) or ask the user first (false). Turning approvals off asks the user on the Mac; the agent restarts.", ["enabled": ["type": "boolean"]], required: ["enabled"]),
        tool("mac_script_rules", "The approved Mac scripts and their rules.", [:]),
        tool("set_mac_script_rule", "Set the rule for an approved Mac script. Loosening asks the user on the Mac.", ["script": ["type": "string"], "rule": ruleProperty], required: ["script", "rule"]),
        tool("show_window", "Bring the Dictator window forward on the user's Mac at a section, when they ask to see it (\"show my memory\", \"open the plugins page\").", ["section": ["type": "string", "enum": HarnessControls.sections]], required: ["section"]),
        tool("recent_log", "The latest lines of the Dictator journal, to debug a failure (plugin installs, Mac servers, model errors).", ["lines": ["type": "integer", "minimum": 1, "maximum": 200], "filter": ["type": "string", "description": "Only lines containing this text."]])
    ] + MiniAppTools.tools)
}

public struct HarnessControls {
    public var status: () -> [String: Any] = { [:] }
    public var models: () -> Result<[String], HarnessFailure> = { .failure(HarnessFailure("models are not available")) }
    public var setModel: (String?, String?) -> Result<(model: String, effort: String), HarnessFailure> = { _, _ in .failure(HarnessFailure("the model can't be changed in this mode")) }
    public var setPriority: (Bool) -> Result<Bool, HarnessFailure> = { _ in .failure(HarnessFailure("priority speed can't be changed in this mode")) }
    public var dailyLimit: () -> Int = { HarnessConfig.default.dailyRequestLimit }
    public var setDailyLimit: (Int) -> Result<Int, HarnessFailure> = { _ in .failure(HarnessFailure("the limit can't be changed in this mode")) }
    public var confirm: (MacConfirmation) -> Bool = { _ in false }
    public var macMCP: () -> MacMCPServers? = { nil }
    public var telegramPermissionsURL: URL?
    public var telegramPermissionsMirror: () -> URL? = { nil }
    public var macPermissionsURL: URL?
    public var journalURL: URL?
    public var showWindow: (String) -> Bool = { _ in false }
    public var setAutoApprove: (Bool) -> Result<String, HarnessFailure> = { _ in .failure(HarnessFailure("approvals can't be changed in this mode")) }
    public var resources: () -> HarnessResources? = { nil }
    public var setResources: (HarnessResources) -> Result<String, HarnessFailure> = { _ in .failure(HarnessFailure("VM resources can't be changed in this mode")) }
    public var setInternet: (Bool) -> Result<Bool, HarnessFailure> = { _ in .failure(HarnessFailure("internet access can't be changed in this mode")) }
    public var installPackages: (ToolboxExtras) -> Result<String, HarnessFailure> = { _ in .failure(HarnessFailure("packages can't be installed in this mode")) }
    public var vmServers: () -> [HarnessConfig.VMServer] = { [] }
    public var saveVMServers: ([HarnessConfig.VMServer], [String]) -> Result<String, HarnessFailure> = { _, _ in .failure(HarnessFailure("VM servers can't be changed in this mode")) }
    public var miniApps = MiniAppControls()

    public static let sections = ["overview", "plugins", "model", "telegram", "mac", "secrets", "memory", "activity"]

    public init() {}
}

final class HarnessToolHandler: ToolHandler {
    static let strictness = ["deny": 0, "confirm": 1, "allow": 2]

    private let controls: HarnessControls
    private let journal: Journal

    init(controls: HarnessControls, journal: Journal) {
        self.controls = controls
        self.journal = journal
    }

    static func loosens(from old: String, to new: String) -> Bool {
        return (strictness[new] ?? 0) > (strictness[old] ?? 0)
    }

    private func approve(_ title: String, _ text: String) -> Bool {
        let approved = controls.confirm(MacConfirmation(script: "harness", title: title, text: text))
        journal.log("harness", "\(title): \(approved ? "approved" : "declined") by the user")
        return approved
    }

    private func vmResources(_ arguments: ToolArguments) -> ToolReply {
        guard let current = controls.resources() else {
            return .fail("VM resources can't be changed in this mode")
        }
        let limits = HarnessResources.limits
        var wanted = current
        if let cpus = arguments.int("cpus") {
            wanted.cpus = cpus
        }
        if let memory = arguments.int("memory_gb") {
            wanted.memoryMB = UInt64(max(0, min(memory, 1 << 20))) * 1024
        }
        if let disk = arguments.int("disk_gb") {
            wanted.diskGB = UInt64(max(0, min(disk, 1 << 20)))
        }
        let limitsJSON: [String: Any] = ["max_cpus": limits.cpus, "max_memory_gb": Int(limits.memoryMB / 1024), "max_disk_gb": 512]
        guard wanted != current else {
            return .ok(["cpus": current.cpus, "memory_gb": Int(current.memoryMB / 1024), "disk_gb": Int(current.diskGB), "limits": limitsJSON, "message": "Nothing to change; pass cpus, memory_gb or disk_gb."])
        }
        if wanted.diskGB > current.diskGB, !approve(CoreL10n.tr("harnessTools.grow.the.vm.disk"), CoreL10n.tr("harnessTools.from.gb.to.gb.a.disk.can.t", CoreL10n.argument(current.diskGB), CoreL10n.argument(wanted.diskGB))) {
            return .fail("the user declined growing the disk")
        }
        return .from(controls.setResources(wanted)) { message in
            ["cpus": wanted.cpus, "memory_gb": Int(wanted.memoryMB / 1024), "disk_gb": Int(wanted.diskGB), "limits": limitsJSON, "message": message]
        }
    }

    private func vmServer(_ tool: String, _ arguments: ToolArguments) -> ToolReply {
        var servers = controls.vmServers()
        if tool == "list_vm_servers" {
            return .ok(["servers": servers.map(\.json)])
        }
        let id = arguments.trimmed("id").lowercased()
        guard HarnessConfig.VMServer.isValidId(id) else {
            return .fail("id is 1 to 32 characters: a-z, 0-9, - and _, without two of - or _ in a row")
        }
        guard !ToolCatalog.services.contains(where: { $0.id == id }) else {
            return .fail("\(id) is one of Dictator's own services; pick another id")
        }
        if tool == "remove_vm_server" {
            guard servers.contains(where: { $0.id == id }) else {
                return .fail("no VM server \(id); see list_vm_servers")
            }
            servers.removeAll { $0.id == id }
            return .from(controls.saveVMServers(servers, [id])) { ["removed": id, "message": $0] }
        }
        let command = arguments.trimmed("command")
        guard !command.isEmpty, !command.contains("\n") else {
            return .fail("command is the program to run, e.g. npx, uvx or python3")
        }
        let args = (arguments.object["args"] as? [Any] ?? []).map { "\($0)" }
        let secrets = (arguments.object["secrets"] as? [Any] ?? []).map { "\($0)" }.filter { $0.range(of: "^[A-Z_][A-Z0-9_]*$", options: .regularExpression) != nil }
        let server = HarnessConfig.VMServer(id: id, command: command, args: args, secrets: secrets)
        servers.removeAll { $0.id == id }
        servers.append(server)
        return .from(controls.saveVMServers(servers, [])) { ["server": server.json, "message": $0] }
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        let arguments = ToolArguments(body)
        if MiniAppTools.names.contains(tool) {
            return MiniAppTools.call(tool, arguments: arguments, controls: controls.miniApps, journal: journal, approve: approve)
        }
        switch tool {
        case "status":
            return .ok(controls.status())
        case "show_window":
            let section = arguments.trimmed("section")
            guard HarnessControls.sections.contains(section) else {
                return .fail("section must be one of \(HarnessControls.sections.joined(separator: ", "))")
            }
            return controls.showWindow(section) ? .ok(["shown": section]) : .fail("the Dictator window isn't available in this mode")
        case "list_models":
            return .from(controls.models()) { ["models": $0] }
        case "set_model":
            let model = arguments.optionalString("model").flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            let effort = arguments.optionalString("effort")
            if let priority = arguments["priority"] as? Bool, model == nil, effort == nil {
                return .from(controls.setPriority(priority)) { ["priority": $0, "message": $0 ? "Priority speed is on from the next message." : "Priority speed is off."] }
            }
            if let priority = arguments["priority"] as? Bool, case let .failure(failure) = controls.setPriority(priority) {
                return .fail(failure.message)
            }
            guard model != nil || effort != nil else {
                return .fail("give model, effort, priority or a mix")
            }
            return .from(controls.setModel(model, effort)) { ["model": $0.model, "effort": $0.effort.isEmpty ? "auto" : $0.effort, "message": "Every chat uses it from the next message."] }
        case "set_daily_limit":
            guard let limit = arguments.int("limit"), UsageCounter.isValid(limit: limit) else {
                return .fail("limit must be 0 (no cap) or between 10 and 100000")
            }
            let current = controls.dailyLimit()
            if UsageCounter.isLooser(limit, than: current), !approve(limit == UsageCounter.unlimited ? CoreL10n.tr("harnessTools.remove.the.daily.ai.request.limit") : CoreL10n.tr("harnessTools.raise.the.daily.ai.request.limit"), CoreL10n.tr("harnessTools.from.to.requests.a.day.this.raises.how", CoreL10n.argument(UsageCounter.describe(limit: current)), CoreL10n.argument(UsageCounter.describe(limit: limit)))) {
                return .fail("the user declined raising the limit")
            }
            return .from(controls.setDailyLimit(limit)) { ["limit": $0] }
        case "set_internet":
            guard let enabled = arguments.object["enabled"] as? Bool else {
                return .fail("enabled is true or false")
            }
            if enabled, !approve(CoreL10n.tr("harnessTools.turn.on.internet.in.the.vm"), CoreL10n.tr("harnessTools.the.agent.asks.for.internet.access.in.its")) {
                return .fail("the user declined turning internet on")
            }
            return .from(controls.setInternet(enabled)) { changed in
                ["internet": enabled, "message": changed ? "Saved. The VM restarts with it once the current reply and background tasks finish." : "It already was."]
            }
        case "set_vm_resources":
            return vmResources(arguments)
        case "install_packages":
            let apt = (arguments["apt"] as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let pip = (arguments["pip"] as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !apt.isEmpty || !pip.isEmpty, apt.count + pip.count <= 40 else {
                return .fail("pass 1 to 40 package names in apt and/or pip")
            }
            if let bad = apt.first(where: { !ToolboxExtras.valid($0, pip: false) }) ?? pip.first(where: { !ToolboxExtras.valid($0, pip: true) }) {
                return .fail("\(bad) is not a package name")
            }
            return .from(controls.installPackages(ToolboxExtras(apt: apt, pip: pip))) { ["message": $0] }
        case "add_mac_server", "remove_mac_server", "set_mac_server_enabled", "set_mac_tool_rule":
            return macServer(tool, arguments)
        case "add_vm_server", "remove_vm_server", "list_vm_servers":
            return vmServer(tool, arguments)
        case "telegram_permissions":
            guard let url = controls.telegramPermissionsURL else { return .fail(ToolCatalog.harness.unavailable) }
            return .ok(TelegramPermissions.policy(from: url))
        case "set_auto_approve":
            guard let enabled = arguments.bool("enabled") else {
                return .fail("enabled is required")
            }
            return .from(controls.setAutoApprove(enabled)) { ["auto_approve": enabled, "message": $0] }
        case "set_telegram_permission", "block_chat", "set_full_access":
            return telegramPermission(tool, arguments)
        case "mac_script_rules":
            guard let url = controls.macPermissionsURL, let permissions = try? MacPermissions.load(from: url) else { return .fail(ToolCatalog.harness.unavailable) }
            return .ok(["enabled": permissions.enabled, "scripts": permissions.scripts])
        case "set_mac_script_rule":
            guard let url = controls.macPermissionsURL, let permissions = try? MacPermissions.load(from: url) else { return .fail(ToolCatalog.harness.unavailable) }
            let script = arguments.trimmed("script")
            let rule = arguments.trimmed("rule")
            guard let old = permissions.scripts[script] else {
                return .fail("no Mac script \(script); see mac_script_rules")
            }
            guard HarnessToolHandler.strictness[rule] != nil else {
                return .fail("rule must be allow, confirm or deny")
            }
            if HarnessToolHandler.loosens(from: old, to: rule), !approve(CoreL10n.tr("harnessTools.let.the.agent.run", CoreL10n.argument(script)), CoreL10n.tr("harnessTools.change.the.rule.from.to", CoreL10n.argument(old), CoreL10n.argument(rule))) {
                return .fail("the user declined")
            }
            do {
                try MacPermissions.change(at: url) { $0.scripts[script] = rule }
            } catch {
                return .fail("couldn't save: \(error)")
            }
            journal.log("harness", "Mac script \(script) is now \(rule)")
            return .ok(["script": script, "rule": rule])
        case "recent_log":
            return log(arguments)
        default:
            return .fail("unknown harness action \(tool)")
        }
    }

    private func macServer(_ tool: String, _ arguments: ToolArguments) -> ToolReply {
        guard let servers = controls.macMCP() else {
            return .fail(ToolCatalog.macMCP.unavailable)
        }
        let id = arguments.trimmed("id").lowercased()
        switch tool {
        case "add_mac_server":
            var server: MacMCPServer
            if let preset = servers.availablePresets.first(where: { $0.id == id }) {
                server = preset
            } else if !arguments.trimmed("url").isEmpty {
                server = MacMCPServer(id: id, name: arguments.trimmed("name").isEmpty ? id : arguments.trimmed("name"), command: "", args: [], url: arguments.trimmed("url"))
            } else {
                guard !arguments.trimmed("command").isEmpty else {
                    return .fail("\(id) isn't a preset; give name and command (or url) for a custom server")
                }
                let parsed: MacMCPImport
                switch MacMCPImport.parse(arguments.trimmed("command")) {
                case let .success(value):
                    parsed = value
                case let .failure(error):
                    return .fail(error.message)
                }
                if let presetId = parsed.presetId {
                    guard let preset = servers.availablePresets.first(where: { $0.id == presetId }) else {
                        return .fail("\(presetId) isn't a preset; give name and command (or url) for a custom server")
                    }
                    server = preset
                } else {
                    let name = arguments.trimmed("name").isEmpty ? parsed.name ?? id : arguments.trimmed("name")
                    server = parsed.server(id: id, name: name)
                }
            }
            if let secrets = arguments["secrets"] as? [String] {
                server.secrets = secrets.filter(SecretVault.isValidName)
            }
            if let existing = servers.find(server.id) {
                server.rules = existing.rules
            }
            if server.isRemote {
                let custom = RemoteMCPApp.catalog.first { $0.id == server.id && $0.url == server.url } == nil
                if custom, !approve(CoreL10n.tr("harnessTools.connect", CoreL10n.argument(server.name)), CoreL10n.tr("harnessTools.the.agent.wants.to.connect.this.online.mcp", CoreL10n.argument(server.commandLine))) {
                    return .fail("the user declined connecting \(server.name)")
                }
                return .from(servers.connectInBackground(server)) { saved in
                    ["id": saved.id, "name": saved.name, "url": saved.commandLine, "next": "If it needs a sign-in, its page opened in the user's browser; tell them to approve there. Then call mcp__macmcp__list_mac_tools."]
                }
            }
            guard approve(CoreL10n.tr("harnessTools.connect.on.this.mac", CoreL10n.argument(server.name)), CoreL10n.tr("harnessTools.the.agent.wants.to.run.this.mcp.server", CoreL10n.argument(server.commandLine))) else {
                return .fail("the user declined connecting \(server.name)")
            }
            return .from(servers.save(server)) { saved in
                var result: [String: Any] = ["id": saved.id, "name": saved.name, "command": saved.commandLine, "next": "Call mcp__macmcp__list_mac_tools to see its tools."]
                if !saved.setupHint.isEmpty {
                    result["setup"] = saved.setupHint
                }
                return result
            }
        case "remove_mac_server":
            return servers.remove(id) ? .ok(["removed": id]) : .fail("no Mac server \(id)")
        case "set_mac_server_enabled":
            guard var server = servers.find(id) else {
                return .fail("no Mac server \(id)")
            }
            server.enabled = arguments.bool("enabled") ?? true
            return .from(servers.save(server)) { ["id": $0.id, "enabled": $0.enabled] }
        default:
            let serverId = arguments.trimmed("server").lowercased()
            let name = arguments.trimmed("tool")
            let rule = arguments.trimmed("rule")
            guard var server = servers.find(serverId) else {
                return .fail("no Mac server \(serverId)")
            }
            guard HarnessToolHandler.strictness[rule] != nil, !name.isEmpty else {
                return .fail("give tool and a rule: allow, confirm or deny")
            }
            if HarnessToolHandler.loosens(from: server.rule(for: name), to: rule), !approve(CoreL10n.tr("harnessTools.let.the.agent.use", CoreL10n.argument(server.name), CoreL10n.argument(name)), CoreL10n.tr("harnessTools.change.the.rule.from.to", CoreL10n.argument(server.rule(for: name)), CoreL10n.argument(rule))) {
                return .fail("the user declined")
            }
            server.rules[name] = rule
            return .from(servers.save(server)) { ["server": $0.id, "tool": name, "rule": rule] }
        }
    }

    private func telegramPermission(_ tool: String, _ arguments: ToolArguments) -> ToolReply {
        guard let url = controls.telegramPermissionsURL else {
            return .fail(ToolCatalog.harness.unavailable)
        }
        let permissions: TelegramPermissions
        do {
            permissions = try TelegramPermissions.load(from: url)
        } catch {
            return .fail("couldn't read the permissions: \(error)")
        }
        let result: [String: Any]
        let update: (inout TelegramPermissions) -> Void
        if tool == "set_full_access" {
            guard let enabled = arguments.bool("enabled") else {
                return .fail("enabled is required")
            }
            if enabled, !permissions.fullAccess, !approve(CoreL10n.tr("harnessTools.give.the.agent.full.access.in.telegram"), CoreL10n.tr("harnessTools.messages.files.and.forwards.the.agent.sends.for")) {
                return .fail("the user declined")
            }
            update = { $0.fullAccess = enabled }
            result = ["full_access": enabled]
        } else if tool == "block_chat" {
            let chat = arguments.trimmed("chat")
            guard !chat.isEmpty else {
                return .fail("give the chat as @username or id")
            }
            let blocked = arguments.bool("blocked") ?? true
            if blocked {
                update = { permissions in
                    if !permissions.blockedChats.contains(chat) {
                        permissions.blockedChats.append(chat)
                    }
                }
            } else {
                guard permissions.blockedChats.contains(chat) else {
                    return .fail("\(chat) isn't blocked")
                }
                guard approve(CoreL10n.tr("harnessTools.unblock.for.the.agent", CoreL10n.argument(chat)), CoreL10n.tr("harnessTools.the.agent.will.be.able.to.read.and", CoreL10n.argument(chat))) else {
                    return .fail("the user declined")
                }
                update = { $0.blockedChats.removeAll { $0 == chat } }
            }
            result = ["chat": chat, "blocked": blocked]
        } else {
            let action = arguments.trimmed("action")
            let rule = arguments.trimmed("rule")
            guard TelegramPermissions.defaultActions[action] != nil else {
                return .fail("no Telegram action \(action); see telegram_permissions")
            }
            guard TelegramPermissions.rules.contains(rule) else {
                return .fail("rule must be allow, confirm or deny")
            }
            let old = permissions.actions[action] ?? "deny"
            if HarnessToolHandler.loosens(from: old, to: rule), !approve(CoreL10n.tr("harnessTools.let.the.agent", CoreL10n.argument(action.replacingOccurrences(of: "_", with: " "))), CoreL10n.tr("harnessTools.change.the.telegram.rule.from.to", CoreL10n.argument(old), CoreL10n.argument(rule))) {
                return .fail("the user declined")
            }
            update = { $0.actions[action] = rule }
            result = ["action": action, "rule": rule]
        }
        do {
            try TelegramPermissions.change(at: url, mirror: controls.telegramPermissionsMirror(), update)
        } catch {
            return .fail("couldn't save: \(error)")
        }
        journal.log("harness", "Telegram permissions changed: \(result)")
        return .ok(result)
    }

    private func log(_ arguments: ToolArguments) -> ToolReply {
        guard let url = controls.journalURL, let handle = try? FileHandle(forReadingFrom: url) else {
            return .fail("the journal isn't available")
        }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
        let text = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        let filter = arguments.trimmed("filter")
        let lines = text.split(separator: "\n").map(String.init).filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }
        let count = min(max(arguments.int("lines") ?? 40, 1), 200)
        return .ok(["lines": Array(lines.suffix(count))])
    }
}
