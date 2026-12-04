import Foundation

public struct StudioToolSpec {
    public let name: String
    public let title: String
    public let subtitle: String
    public let rule: String
    public let description: String
    public let parameters: [String: [String: Any]]
    public let required: [String]

    public var catalogEntry: [String: Any] {
        ["name": name, "group": "addons", "title": title, "subtitle": subtitle, "rule": rule, "description": description,
         "parameters": parameters, "required": required]
    }
}

extension AssistantStudio {
    public static let group: [String: String] = ["id": "addons", "title": "Interface add-ons"]

    static let idParameter: [String: Any] = ["type": "string", "description": "assistant.<name> for an add-on."]

    public static let specs: [StudioToolSpec] = [
        StudioToolSpec(name: "addon_capabilities", title: "What can be built", subtitle: "Places, data and limits for add-ons", rule: "allow",
                       description: "Guide to what you can build in Telegram for the user: panels, side panels, message and chat menu buttons, header buttons, chat-list badges, widgets, settings pages, commands, links, foreground confirmed writes and background automations. Without arguments returns the overview and the build loop. topic: points, permissions, telegram (every read and confirmed write with parameters), images (where avatars, photos and gift stickers come from), libraries, views, design (Telegram's components, colors, spacing and motion; read before building any view), language (full reference), tests, examples, screens, limits. query searches one index of every add-on reference (Telegram reads and confirmed writes, places, starters, tools, permissions, libraries, the Loom language, views, modifiers and the design guide). Write the query in English, translating the user's request yourself, e.g. \"unread mentions\", \"a widget with my Stars balance\" or \"put it on the right\": matches have the exact signature, permission, result shape and a usage line, records lists the fields of the returned records, and docs lists the best documentation sections (id, title, excerpt, size; the best one in full when it fits). id returns one section by its id, at most 8 KB; part pages through a longer section or topic. A topic longer than 12 KB returns its contents and part 1. Read it before building and whenever unsure a feature exists.",
                       parameters: ["topic": ["type": "string", "description": "overview, points, permissions, telegram, images, libraries, views, design, language, tests, examples, screens or limits."],
                                    "query": ["type": "string", "description": "What to find, in English (translate the user's request). Returns matching reads, confirmed writes, places, starters, tools and limits with signatures, permissions, result records and usage, and the best documentation sections."],
                                    "id": ["type": "string", "description": "A section id from a query result, e.g. telegram.chats.list, place/sidePanel, modifier/padding or design/typography. Returns that section, at most 8 KB."],
                                    "part": ["type": "integer", "description": "Part number for a long section or topic; the reply names the next part."]],
                       required: []),
        StudioToolSpec(name: "addon_list", title: "Add-ons", subtitle: "What the assistant made, drafts and installed add-ons", rule: "allow",
                       description: "Lists what the assistant made for the user (with versions, enabled state and permissions), the drafts being built, other installed add-ons (names only).",
                       parameters: [:], required: []),
        StudioToolSpec(name: "addon_new", title: "Start an add-on", subtitle: "A working starter with a test", rule: "allow",
                       description: "Creates a draft from a starter that already compiles and passes its test, and returns its files. kind: panel, side_panel, menu_action, header_button, chat_badge, widget, settings_page, page, modal_window, automation, watcher, command, chart or confirmed_action (see addon_capabilities overview). name is what the user will see (Russian or non-ASCII names generate clean IDs automatically). Nothing changes in Telegram until addon_apply.",
                       parameters: ["kind": ["type": "string", "description": "Starter kind: panel, side_panel, menu_action, header_button, chat_badge, widget, settings_page, page, modal_window, automation, watcher, command, chart or confirmed_action."], "name": ["type": "string", "description": "Name the user sees, in their language."],
                                    "id": ["type": "string", "description": "Optional assistant.<name>; generated automatically from name when omitted."]],
                       required: ["kind", "name"]),
        StudioToolSpec(name: "addon_read", title: "Read an add-on", subtitle: "Files of a draft or of something the assistant made", rule: "allow",
                       description: "Returns the files of a draft (plugin.json, documents/*.loom, tests/*), or of the latest applied version of something the assistant made when there is no draft. Read before changing anything.",
                       parameters: ["id": idParameter, "path": ["type": "string", "description": "One file only, e.g. documents/main.loom."]],
                       required: ["id"]),
        StudioToolSpec(name: "addon_write", title: "Edit an add-on", subtitle: "Change draft files", rule: "allow",
                       description: "Writes files into a draft (creating it when new). files maps paths to full text; null deletes a file. Paths: plugin.json, documents/<name>.loom, l10n/<lang>.json, tests/<document>.test.loom, tests/<document>.mock.json. Only the draft changes; check, test, preview, then apply.",
                       parameters: ["id": idParameter, "files": ["type": "object", "description": "Path to full file text, or null to delete."]],
                       required: ["id", "files"]),
        StudioToolSpec(name: "addon_check", title: "Check an add-on", subtitle: "Compile and validate without showing anything", rule: "allow",
                       description: "Validates plugin.json and compiles every document in Telegram's sandboxed compiler with the add-on rules (allowed views, permissions for every data call, budgets). Returns errors with file, line and column and a hint.",
                       parameters: ["id": idParameter], required: ["id"]),
        StudioToolSpec(name: "addon_test", title: "Test an add-on", subtitle: "Run its tests and a smoke run", rule: "allow",
                       description: "Runs tests/*.test.loom against each document with scripted data, then opens every entry once with a built-in sample account and runs background entries, reporting failures, budget and latency problems. addon_apply refuses drafts that changed since their last passing test.",
                       parameters: ["id": idParameter, "filter": ["type": "string", "description": "Run only tests whose name contains this."]],
                       required: ["id"]),
        StudioToolSpec(name: "addon_preview", title: "Preview an add-on", subtitle: "Render a draft to an image", rule: "allow",
                       description: "Renders one entry of a draft with the sample account (never the user's data) to a PNG and returns the image, visible texts, the element tree with frames, state, emitted events and timings. actions run in order first: {\"tap\": \"id or text\"}, {\"type\": [\"id\", \"text\"]}, {\"set\": {\"slot\": value}}, {\"scroll\": dy}, {\"handle\": \"name\", \"args\": []}. Check the night theme too.",
                       parameters: ["id": idParameter, "entry": ["type": "string", "description": "Extension id from plugin.json; the first visible one by default."],
                                    "theme": ["type": "string", "description": "day or night."], "width": ["type": "number", "description": "Default 360."],
                                    "height": ["type": "number", "description": "Default 480."], "payload": ["type": "string", "description": "Arguments for a command or link entry."],
                                    "actions": ["type": "array", "items": ["type": "object"], "description": "Interactions to run before the capture."]],
                       required: ["id"]),
        StudioToolSpec(name: "addon_inspect", title: "Inspect a running add-on", subtitle: "Live views, state, events, access journal and timings", rule: "allow",
                       description: "Shows what an installed add-on is doing now: version, enabled state and any notice (why it was stopped), granted permissions, each open view's element tree, state, emitted events and timings, and the recent access journal. Live content requires the assistant's read-messages permission to be set to Allow. Use it when a view is empty or wrong, or to find a bug the user reports.",
                       parameters: ["id": idParameter], required: ["id"]),
        StudioToolSpec(name: "addon_apply", title: "Apply an add-on", subtitle: "Install or update it in Telegram", rule: "confirm",
                       description: "Installs or updates the tested draft in Telegram. Telegram always shows the user an install sheet with each permission and its reason; nothing changes unless they accept, and permissions start unchecked. Applies live: open panels reload, menus, badges and widgets update at once. The version goes up by itself and every applied version is kept for undo.",
                       parameters: ["id": idParameter, "summary": ["type": "string", "description": "One line in the user's language saying what this version does or fixes."]],
                       required: ["id", "summary"]),
        StudioToolSpec(name: "addon_rollback", title: "Undo an add-on change", subtitle: "Go back to an earlier version", rule: "confirm",
                       description: "Undoes the last applied change (or returns to version), reinstalling the earlier files as a new version through the same install sheet. Undoing the first version removes the add-on. Removed add-ons come back with their last version.",
                       parameters: ["id": idParameter, "version": ["type": "string", "description": "Version from addon_history to return to."]],
                       required: ["id"]),
        StudioToolSpec(name: "addon_history", title: "Add-on history", subtitle: "Applied versions", rule: "allow",
                       description: "Every applied version of something the assistant made, with dates, summaries and permissions.",
                       parameters: ["id": idParameter], required: ["id"]),
        StudioToolSpec(name: "addon_set_enabled", title: "Turn an add-on on or off", subtitle: "Keeps its data", rule: "confirm",
                       description: "Turns an installed add-on off (its views close, background work stops, data stays) or back on. The user confirms in Telegram.",
                       parameters: ["id": idParameter, "enabled": ["type": "boolean", "description": "true to turn on, false to turn off."]],
                       required: ["id", "enabled"]),
        StudioToolSpec(name: "addon_remove", title: "Remove an add-on", subtitle: "Deletes it and its data", rule: "confirm",
                       description: "Removes an add-on the assistant made, with its stored data; the user confirms in Telegram. Its history stays, so addon_rollback can bring the last version back.",
                       parameters: ["id": idParameter], required: ["id"]),
        StudioToolSpec(name: "addon_request_permission", title: "Ask for a permission", subtitle: "The user answers in Telegram", rule: "confirm",
                       description: "Asks the user in Telegram to allow a permission the installed add-on declares (for example messages.read after they declined it at install). Returns whether they allowed it. You can never grant permissions yourself.",
                       parameters: ["id": idParameter, "permission": ["type": "string", "description": "A permission declared in plugin.json, e.g. messages.read or network:api.example.com."]],
                       required: ["id", "permission"]),
        StudioToolSpec(name: "addon_edit_installed", title: "Edit an installed plugin", subtitle: "An editable copy in Loom Developer", rule: "confirm",
                       description: "Makes a local copy of an installed plugin from any publisher as a Loom Developer project and opens it, so the user can fix a bug or change it with you. The copy runs instead of the original under the same id, is marked Modified, and keeps exactly the permissions the user gave the original; a permission it adds waits for the user's review in Telegram. Settings → Plugins → Restore Original brings the original back, and a publisher update never replaces the user's edits. Returns the project's id and folder: change its files with addon_read and addon_write while it is open in Loom Developer. For a plugin that already is a Loom Developer project it opens that project.",
                       parameters: ["id": ["type": "string", "description": "The installed plugin's id, as addon_list shows it."]], required: ["id"])
    ]

    public static var toolNames: Set<String> { Set(specs.map(\.name)) }
}
