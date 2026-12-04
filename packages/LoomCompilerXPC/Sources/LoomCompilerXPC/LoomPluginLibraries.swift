import LoomCore
import LoomStore
import LoomTelegramAPI

public enum LoomPluginLibraries {
    public static let plugin = LoomLibrary(name: "plugin", summary: "App broker for the current plugin.", functions: [
        LoomFunction("request", ["permission"], parameterTypes: ["string"], kind: .async, access: .user, returnType: "bool", summary: "Ask the user for a declared permission."),
        LoomFunction("confirm", ["title", "message", "button", "destructive"], parameterTypes: ["string", "string", "string", "bool"], optional: 2, kind: .async, access: .user, returnType: "bool", summary: "Ask the user to confirm an attributed plugin action."),
        LoomFunction("grants", [], kind: .source, access: .user, returnType: "[string]", summary: "Live list of permission grants currently allowed for this plugin."),
        LoomFunction("openPanel", ["entry", "payload"], parameterTypes: ["string", "any"], optional: 1, kind: .action, access: .user, summary: "Open a declared floating or side panel, optionally passing a bounded payload."),
        LoomFunction("openPage", ["entry", "payload"], parameterTypes: ["string", "any"], optional: 1, kind: .action, access: .user, permission: "ui.page", summary: "Push a declared page into the main navigation in place of the chat area on a direct click or key activation, optionally passing a bounded payload."),
        LoomFunction("openModal", ["entry", "payload"], parameterTypes: ["string", "any"], optional: 1, kind: .action, access: .user, permission: "ui.modal", summary: "Present a declared plugin window on a direct click or key activation. One plugin window can be open at a time."),
        LoomFunction("openChat", ["peerId", "messageId"], parameterTypes: ["string", "string"], optional: 1, kind: .async, access: .user, returnType: "bool", summary: "Navigate the active Telegram window to a visible chat and optional message."),
        LoomFunction("openURL", ["url"], parameterTypes: ["string"], kind: .async, access: .user, returnType: "bool", summary: "Confirm opening a public HTTP or HTTPS URL or resolving a Telegram username."),
        LoomFunction("copyText", ["text"], parameterTypes: ["string"], kind: .action, access: .user, summary: "Copy up to 16 KiB of text on a direct foreground click or key activation."),
        LoomFunction("notify", ["text"], parameterTypes: ["string"], kind: .action, access: .user, permission: "notifications", summary: "Show a non-modal plugin notification."),
        LoomFunction("notify", ["text"], parameterTypes: ["string"], kind: .async, access: .user, returnType: "bool", permission: "notifications", summary: "Show a non-modal plugin notification and report whether it was delivered."),
        LoomFunction("scheduleNotification", ["id", "at", "title", "body"], parameterTypes: ["string", "int", "string", "string"], optional: 1, kind: .async, access: .user, returnType: "bool", permission: "notifications", summary: "Propose a local reminder for confirmation (up to 32 per plugin)."),
        LoomFunction("cancelNotification", ["id"], parameterTypes: ["string"], kind: .action, access: .user, permission: "notifications", summary: "Propose cancellation of a scheduled plugin notification."),
        LoomFunction("scheduledNotifications", [], kind: .source, access: .user, returnType: "[record]", permission: "notifications", summary: "Live list of host-scheduled local notifications for this plugin."),
        LoomFunction("currentChat", [], kind: .source, access: .user, returnType: "record", permission: "chats.read", summary: "Live record of what the user has open in the main area: {peerId, screen} where screen is \"chat\" or \"profile\"; nil when nothing is open or the chat is hidden from add-ons. Needs chats.read or messages.read."),
        LoomFunction("authorizeMuteSchedule", ["peerIds", "startMinute", "endMinute"], parameterTypes: ["[string]", "int", "int"], kind: .async, access: .user, returnType: "bool", permission: "chats.mute.scheduled", summary: "Save a quiet-hours policy for visible chats. Each mute or unmute needs its own confirmation."),
        LoomFunction("setBadge", ["peerId", "label"], parameterTypes: ["string", "string"], kind: .action, access: .user, summary: "Propose setting or clearing a short chatListBadge label."),
        LoomFunction("remember", ["key", "value"], parameterTypes: ["string", "any"], kind: .action, access: .user, summary: "Keep a small value for this plugin without asking the user, such as where the user dragged something: up to 8 keys of at most 512 bytes each, kept across launches; nil forgets the key."),
        LoomFunction("recall", ["key", "fallback"], parameterTypes: ["string", "any"], optional: 1, kind: .source, access: .user, returnType: "any", summary: "Live value kept with plugin.remember(key, value), or fallback until one is kept."),
        LoomFunction("overlay", ["name", "payload"], parameterTypes: ["string", "any"], optional: 1, kind: .action, access: .user, summary: "Send a signal to this plugin's open overlays, which receive it in on overlay(name, payload); works from background handlers such as newMessage. At most 4 a second, payload up to 4 KiB.")
    ])
    public static let network = LoomLibrary(name: "network", summary: "HTTPS requests to approved domains.", functions: [
        LoomFunction("get", ["url"], parameterTypes: ["string"], kind: .async, access: .user, returnType: "string", summary: "Read a bounded UTF-8 response from an approved domain listed in the plugin manifest.")
    ])
    public static func declarations() -> LoomLibraries {
        LoomLibraries([plugin, network, LoomStoreLibrary.declaration, TelegramReadLibrary.declaration,
                       LoomStandardLibrary.format, LoomStandardLibrary.text, LoomStandardLibrary.time, LoomStandardLibrary.motion, LoomStandardLibrary.audio])
    }
}
