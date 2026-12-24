import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomTelegramAddons

public enum LoomPluginEditor {
    public static func addReference(to data: inout LoomCompletionData) {
        let existing = Set(data.libraries.map(\.name))
        data.libraries += [LoomPluginLibraries.plugin, LoomPluginLibraries.network, LoomPluginLibraries.bot, LoomPluginLibraries.socket].filter { !existing.contains($0.name) }
        data.pluginExtensionPoints = extensionPoints
        if data.prelude == nil { data.prelude = LoomAddonPrelude.source }
    }

    private static let extensionPoints = LoomPluginPoint.allCases.map { point in
        LoomDocEntry(
            name: point.rawValue,
            qualifiedName: "context.point.\(point.rawValue)",
            category: "Plugin Extension Points",
            kind: .string,
            signature: "\"\(point.rawValue)\"",
            returnType: "string",
            access: .user,
            summary: point.placeDescription,
            example: "context.point == \"\(point.rawValue)\"",
            insertTemplate: "\"\(point.rawValue)\""
        )
    }
}

extension LoomPluginManifest {
    public func places(localize: (String) -> String) -> [String] {
        extensions.map { entry in
            let key = "Plugins.Point." + entry.point.rawValue
            let label = localize(key)
            let location = label == key ? entry.point.placeDescription : label
            if entry.point == .command, let trigger = entry.trigger { return "\(entry.title) (/\(trigger)) — \(location)" }
            if entry.point == .overlay, let target = entry.target { return "\(entry.title) (\(target)) — \(location)" }
            return "\(entry.title) — \(location)"
        }
    }
}

extension LoomPluginPoint {
    fileprivate var placeDescription: String {
        switch self {
        case .messageMenu: return "A button in the message menu."
        case .message: return "Shown live inside an assistant chat message."
        case .chatMenu: return "A button in the chat menu."
        case .chatHeader: return "A button in the regular chat header."
        case .chatInputAccessory: return "A strip above the message composer."
        case .sidePanel: return "A panel in the chat sidebar, opened from the chat menu."
        case .floatingPanel: return "A floating panel opened from the chat menu."
        case .settings: return "A page in Settings → General → Plugins."
        case .tab: return "A tab in the bottom tab bar, next to Chats and Settings."
        case .chatListMenu: return "An item in the Chats header compose menu that opens a full page in the main area. Needs ui.page."
        case .emptyChat: return "Shown full-screen in the main area while no chat is open, instead of Telegram's empty chat screen, when you choose this plugin for it. Needs ui.page."
        case .chatListBadge: return "A short badge on eligible chat-list rows."
        case .link: return "Opens from a plugin link."
        case .command: return "A command you can type in a chat."
        case .widget: return "A plugin card in the app's widget carousel."
        case .page: return "A page in the main window, opened from the chat menu."
        case .modal: return "A window opened from the chat menu."
        case .overlay: return "Effects drawn over its screen or the window, shown at once also over a screen that is already open; clicks pass through."
        case .newMessage: return "Runs in the background for an incoming message."
        case .messageEdit: return "Runs in the background for a message edit."
        case .messageDelete: return "Runs in the background for deleted messages."
        case .reaction: return "Runs in the background for a message reaction."
        case .readState: return "Runs in the background for a chat read-state change."
        case .typing: return "Runs in the background for a chat typing or upload activity change."
        case .chatListChange: return "Runs in the background for a chat-list change."
        case .call: return "Runs in the background for an incoming call."
        case .storyPosted: return "Runs in the background for a new story."
        case .timer: return "Runs on a timer in the background."
        }
    }
}
