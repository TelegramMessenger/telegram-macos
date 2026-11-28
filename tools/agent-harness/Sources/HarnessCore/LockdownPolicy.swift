import Foundation

public enum LockdownPolicy {
    public static let disabledServices: Set<String> = ["mac", "macmcp", "gmail", "phone", "web", "secrets", "plugins", "widgets"]
    public static let harnessTools: Set<String> = ["status", "list_models", "set_model", "telegram_permissions", "mac_script_rules", "show_window", "recent_log", "list_vm_servers", "block_chat"]
    public static let taskTools: Set<String> = ["list_background_tasks", "start_background_task", "list_automations", "pause_automation", "remove_automation", "list_hooks", "pause_hook", "remove_hook", "remove_agent_from_chat", "list_timers", "cancel_timer", "list_agents", "list_groups", "mission_get", "mission_list", "ask_agent", "ask_agents", "delegate_to_agent"]
    public static let interactiveTelegram: Set<String> = ["widget_click", "widget_keys", "widget_script", "mini_app_click", "mini_app_button", "close_mini_app", "player_control", "call_control", "voice_chat_control", "download_control", "start_download", "app_icon", "set_app_appearance", "create_app_theme"]

    public static let disabledSummary: [String] = [
        "Automations, hooks, watches, schedules, /loop and /goal don't run",
        "The VM has no internet; only the model connection gets out",
        "Commands in the VM ask before they run",
        "Secrets aren't passed into the VM",
        "Gmail, phone calls, Mac control, Mac MCP servers, Mac scripts, rendering and Claude Code are off",
        "Web search and fetch are off",
        "The agent can only read in Telegram; no sending, editing or deleting",
        "No HTML or 3D widgets"
    ]

    public static var localizedDisabledSummary: [String] {
        [
            CoreL10n.tr("lockdown.disabled.automations"),
            CoreL10n.tr("lockdown.disabled.internet"),
            CoreL10n.tr("lockdown.disabled.commands"),
            CoreL10n.tr("lockdown.disabled.secrets"),
            CoreL10n.tr("lockdown.disabled.services"),
            CoreL10n.tr("lockdown.disabled.web"),
            CoreL10n.tr("lockdown.disabled.telegram"),
            CoreL10n.tr("lockdown.disabled.widgets"),
        ]
    }

    public static func allows(service: String, tool: String, telegramRule: (String) -> String? = { TelegramCatalog.tool($0)?.rule }) -> Bool {
        if disabledServices.contains(service) {
            return false
        }
        switch service {
        case "harness":
            return harnessTools.contains(tool)
        case "tasks":
            return taskTools.contains(tool)
        case "telegram":
            return telegramRule(tool) == "allow" && !interactiveTelegram.contains(tool)
        default:
            return true
        }
    }

    public static func tools(_ service: ToolService) -> [[String: Any]] {
        return service.tools.filter { allows(service: service.id, tool: $0["name"] as? String ?? "") }
    }

    public static func json(_ service: ToolService) -> [String: Any] {
        var json = service.json
        json["tools"] = tools(service).map(ToolSchemas.relaxed)
        if disabledServices.contains(service.id) {
            json["instructions"] = "Off while Lockdown Mode is on in Telegram."
        }
        return json
    }

    public static func refusal(service: String, tool: String) -> String {
        return "Lockdown Mode is on in Telegram › Privacy and Security: \(service)/\(tool) is turned off. Tell the user it needs Lockdown Mode off."
    }
}
