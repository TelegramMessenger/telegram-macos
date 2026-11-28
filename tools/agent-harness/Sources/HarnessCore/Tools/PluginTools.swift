import Foundation

extension ToolCatalog {
    public static let widgets = ToolService(id: "widgets", instructions: "Interactive widgets shown in the user's Telegram chat.", unavailable: "widgets are not available in this mode", timeout: 60, tools: [
        tool("send_widget", "Show an interactive HTML/CSS/JS widget in the user's Telegram chat, drawn natively inside a message bubble. Read ~/.harness/WIDGETS.md before writing one: one self-contained HTML file up to 64 KB, data baked in, live data through TelegramWidget.request() answered by ~/widgets/<name>/handler.",
             ["html": ["type": "string", "description": "The complete widget HTML."], "name": ["type": "string", "description": "The widget's directory in ~/widgets (a-z 0-9 - _). Its handler answers TelegramWidget.request()."], "width": ["type": "integer", "minimum": 0, "maximum": 600, "description": "CSS px, 0 = the bubble's width."], "height": ["type": "integer", "minimum": 0, "description": "CSS px, 0 = the content's height (no limit in this chat)."], "caption": ["type": "string", "description": "Optional text shown above the widget."], "engine": ["type": "string", "enum": ["sandbox", "web"], "description": "sandbox (default) for everything the widget runtime can draw. web only for 3D (three.js, WebGL), keyboard games and what the sandbox can't do: a full browser page shown only to this user on this Mac, scripts only from cdnjs.cloudflare.com, cdn.jsdelivr.net/npm or unpkg.com with pinned versions, no network otherwise, up to 2 MB, height in px (default 360)."]], required: ["html"]),
        tool("show_table", "Show a list or table of data you already have (chats, messages, members, search results, stats, a comparison) as a native widget in this chat, in one call: no HTML, no files, no WIDGETS.md. Up to 300 rows and 6 columns; long lists fold behind a Show all button. After it, reply with exactly NO_REPLY unless something needs the user's attention.",
             ["title": ["type": "string", "description": "What it shows, with the count, e.g. \"137 muted chats\"."], "columns": ["type": "array", "items": ["type": "string"], "description": "Column headers; leave out for a plain list."], "rows": ["type": "array", "items": ["type": "array", "items": ["anyOf": [["type": "string"], ["type": "number"], ["type": "boolean"]]]], "description": "One array of cells per row, in column order. Write every chat, group, channel or person as a link, [name](tg://user?id=<peer id>), so tapping it opens that chat; https links open in the browser."], "note": ["type": "string", "description": "Optional one line under the title, e.g. how it is sorted."]], required: ["rows"]),
        tool("show_review", "Show the user what would go out before it goes out, as a card in this chat with one-tap buttons (default Send, Try again, More). Use it instead of sending whenever the user says \"show me first\", \"don't send yet\", \"preview here\", or you aren't sure they want it sent. Each button comes back as the user's next message (\"Send it\", \"Try again\", \"Show more options\"): on \"Send it\" send exactly what the card showed to the place it named, without asking again; on \"Try again\" make a new version and show a new card. Don't write \"not sent yet\" in the card or your reply; the buttons say it.",
             ["title": ["type": "string", "description": "What it is, e.g. \"Reply to Anna\" or \"Voxel Shinobi render\"."], "to": ["type": "string", "description": "Where it would go, e.g. a chat name; leave out if it stays here."], "text": ["type": "string", "description": "The message or caption exactly as it would be sent."], "image": ["type": "string", "description": "Absolute path in the VM of an image to show (a render, photo, screenshot)."], "file": ["type": "string", "description": "Absolute path in the VM of a file that would be sent, shown by name and size."], "note": ["type": "string", "description": "One short line under the content, optional."], "actions": ["type": "array", "maxItems": 4, "description": "Optional buttons instead of Send / Try again / More; the first is the main one.", "items": ["type": "object", "properties": ["label": ["type": "string"], "message": ["type": "string", "description": "What the button says back as the user, at most 60 characters."]], "required": ["label", "message"]]]]),
        tool("send_file", "Send a file from your VM into this conversation with the user (their AI Assistant chat in Telegram), as a real attachment: images show as photos, 3D models (.usdz, .obj, .stl, .ply) as a 3D preview they can rotate, anything else as a document; with voice true an .ogg Opus file (from the speak command) arrives as a voice message they can play. Use it whenever the user asks you to send, show or give them a file you made. Never write MEDIA: lines or paths instead. Up to 40 MB.",
             ["path": ["type": "string", "description": "Absolute path in the VM, e.g. /home/hermes/mac-files/dog.usdz."], "caption": ["type": "string", "description": "Optional short text shown with the file."], "voice": ["type": "boolean", "description": "Send an .ogg Opus file as a voice message."]], required: ["path"])
    ])

    public static let plugins = ToolService(id: "plugins", instructions: "Plugins and integrations (PDF, Gmail, GitHub, Slack, deploy targets, custom) installed into this VM; each plugin is a Markdown file with its setup and guide, and its keys live in Dictator.", unavailable: "plugins are not available in this mode", timeout: 700, tools: [
        tool("connect", "The one-step way to connect a service when the user says \"connect my Gmail\", \"use Notion\", \"hook up GitHub\": finds the plugin from loose words, installs it in this VM, opens the page where the user gets the key in their browser and asks for the key in Dictator. Tell the user what to do in one or two lines (the page is already open), then call request_secret to wait for the key. If nothing matches, it says how to build the plugin.",
             ["service": ["type": "string", "description": "What the user wants to connect, in their words, e.g. gmail, google mail, notion, github, my vercel."]], required: ["service"]),
        tool("list_plugins", "Plugins and integrations available in Dictator (PDF builder, Gmail, GitHub, Slack, Vercel, Fly.io and the user's custom ones), whether each is installed, and which of its secrets the user has stored.", [:]),
        tool("install_plugin", "Install or reinstall a plugin in this VM: writes its helper commands to ~/.local/bin and its usage guide to ~/.harness/plugins/<id>/GUIDE.md, runs its setup, and tells you which secrets are still missing (ask for them with request_secret). Read the guide before using the plugin.",
             ["id": ["type": "string", "description": "The plugin id from list_plugins, e.g. pdf, gmail, github, slack."]], required: ["id"]),
        tool("create_plugin", "Save a custom plugin, for example one built from a README or docs the user sent, or a plugin .md file the user attached or linked (download a link in the VM with curl -fsSL, e.g. a GitHub raw URL, and pass its text). Preferred: pass markdown, a complete plugin file (front matter with id, name, summary, kind vm or mcp, command for mcp, secrets; then the guide; then a ```bash setup block), see ~/.harness/PLUGINS.md. Or pass the fields: setup is a bash script that runs as your user (no sudo): install into ~/.harness/plugins/<id> and put commands in ~/.local/bin; guide is Markdown telling a future agent exactly how to use it. Then call install_plugin (vm) or tell the user to approve the Mac server (mcp).",
             ["markdown": ["type": "string", "description": "A complete plugin .md file; when given, the other fields are ignored."], "id": ["type": "string", "description": "Short id, a-z 0-9 and -, e.g. notion."], "name": ["type": "string"], "summary": ["type": "string", "description": "One line shown to the user."], "setup": ["type": "string", "description": "Bash setup script, idempotent."], "guide": ["type": "string", "description": "Markdown usage guide with exact commands."], "secrets": ["type": "array", "items": ["type": "object", "properties": ["name": ["type": "string"], "reason": ["type": "string"]], "required": ["name", "reason"]], "description": "Environment variables the plugin needs, with where to get them."]]),
        tool("export_plugin", "A plugin as its Markdown file, to show, share or edit and save again with create_plugin.", ["id": ["type": "string"]], required: ["id"]),
        tool("remove_plugin", "Forget a plugin: built-ins are marked not installed, custom ones are deleted.", ["id": ["type": "string"]], required: ["id"])
    ])

    public static let macMCP = ToolService(id: "macmcp", instructions: "MCP servers running on the user's Mac (apps like Blender, a shared folder, a browser), connected by the user in Dictator or by you with their approval, and gated by their rules. Files they create stay on the Mac: bring them into your VM with get_mac_file, then send them to the user with mcp__widgets__send_file. For 3D work (Blender) export .usdz (or .obj/.stl) next to any render so the user gets a model they can rotate in the chat.", unavailable: "Mac MCP servers are not available", timeout: 330, tools: [
        tool("list_mac_tools", "MCP servers the user connected on their Mac in Dictator (for example Blender, a shared folder, a browser), each with its tools, their input schemas and the user's rule: allow runs, confirm asks the user first. Call it before call_mac_tool; servers can be added at any time.", [:]),
        tool("call_mac_tool", "Call a tool of an MCP server running on the user's Mac. It runs outside your VM, on the real Mac, under the user's rules.",
             ["server": ["type": "string", "description": "Server id from list_mac_tools."], "tool": ["type": "string", "description": "Tool name from list_mac_tools."], "arguments": ["type": "object", "description": "Arguments matching the tool's inputSchema."]], required: ["server", "tool"]),
        tool("get_mac_file", "Copy a file from the user's Mac into your VM (~/mac-files), for example a render, export or screenshot a Mac tool just made, so you can send it to the user with mcp__widgets__send_file, read or edit it. Files a Mac tool created or mentioned come right away; any other file needs the user's approval on the Mac. Up to 40 MB; ~/Library and key folders are never available.",
             ["path": ["type": "string", "description": "Full path on the Mac, e.g. /Users/name/blender-output/cat.png."]], required: ["path"]),
        tool("render_on_mac", "Render a Blender scene on the user's Mac with its GPU (Metal) instead of in your VM, which has no GPU and renders slowly on the CPU. Give a .blend saved in your VM, or a .py script that builds the scene with bpy (a script asks the user on the Mac before it runs; a .blend runs with its scripts disabled). Waits up to 4.5 minutes and returns the image in ~/mac-files; longer renders return a job to wait for with mac_render_status. Prefer it over rendering in the VM for anything beyond a quick preview. Send the image with mcp__widgets__send_file.",
             ["path": ["type": "string", "description": "The .blend or .py file in your VM, e.g. ~/work/fly.blend."], "engine": ["type": "string", "enum": ["cycles", "eevee", "workbench"], "description": "Defaults to cycles on the GPU."], "samples": ["type": "integer", "description": "Render samples; the scene's own setting if omitted."], "width": ["type": "integer", "description": "Pixels; the scene's own size if omitted."], "height": ["type": "integer"], "frame": ["type": "integer", "description": "Frame to render."], "camera": ["type": "string", "description": "Camera object name; the scene camera if omitted."], "format": ["type": "string", "enum": ["png", "jpg", "exr"], "description": "Defaults to png."]], required: ["path"]),
        tool("mac_render_status", "Wait up to 4.5 minutes for a render_on_mac job and get its image (saved to ~/mac-files), or its error.",
             ["job": ["type": "integer", "description": "Job number from render_on_mac."]], required: ["job"]),
        tool("claude_code", "Hand a coding task in a project on the user's Mac to Claude Code, which runs on the Mac with the user's own Claude subscription, right next to Xcode. Use it for anything in the user's Mac projects (Xcode apps, code that lives on the Mac): it reads and edits the files, runs xcodebuild and tests, and fixes errors itself. Give a complete, self-contained task (what to change, how to check it). folder is the project folder on the Mac; leave it empty to use the project open in Xcode. The user approves on the Mac. Waits up to 4.5 minutes; longer tasks return a job to keep waiting on with claude_code_status. For a follow-up in the same context, pass the session from the previous result. Use opencode only for code inside your VM.",
             ["task": ["type": "string", "description": "What Claude Code should do, with enough context to work alone."], "folder": ["type": "string", "description": "Project folder on the Mac, e.g. /Users/name/Projects/MyApp. Empty: the project open in Xcode."], "session": ["type": "string", "description": "session from an earlier claude_code result, to continue that conversation."]], required: ["task"]),
        tool("claude_code_status", "Wait up to 4.5 minutes for a claude_code job and get its steps and final summary, or its error.",
             ["job": ["type": "integer", "description": "Job number from claude_code."]], required: ["job"]),
        tool("claude_code_stop", "Stop a running claude_code job, when the user asks to stop it.",
             ["job": ["type": "integer"]], required: ["job"]),
    ])
}

final class WidgetToolHandler: ToolHandler {
    private let tasks: BackgroundTasks
    private let library: WidgetLibrary?
    private let journal: Journal

    init(tasks: BackgroundTasks, library: WidgetLibrary?, journal: Journal) {
        self.tasks = tasks
        self.library = library
        self.journal = journal
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        if tool == "send_file" {
            return sendFile(ToolArguments(body))
        }
        if tool == "show_review" {
            return showReview(ToolArguments(body))
        }
        if tool == "show_table" {
            return showTable(ToolArguments(body))
        }
        guard tool == "send_widget" else {
            return .fail("unknown widgets action")
        }
        let arguments = ToolArguments(body)
        let name = arguments.trimmed("name")
        if let encoded = arguments.optionalString("bundle"), let bundle = Data(base64Encoded: encoded), library?.save(name, bundle: bundle) == true {
            journal.log("widgets", "saved \(name) on the Mac (\(bundle.count) bytes)")
        }
        guard let engine = GuestWidgets.engine(arguments.optionalString("engine")) else {
            return .fail("engine is sandbox (the default) or web")
        }
        switch tasks.sendWidget(html: arguments.string("html"), name: name, width: arguments.int("width") ?? 0, height: arguments.int("height") ?? 0, caption: arguments.string("caption"), engine: engine) {
        case .success where engine == .web:
            return .ok(["shown": true, "message": "The web widget is in the user's chat now. It only displays for the user here on this Mac: it can't be forwarded or sent to other chats. Keyboard input reaches it after the user clicks it. Its localStorage is saved on this Mac (up to 512 KB), so progress and settings survive reopening the chat; don't show \"saving unavailable\" warnings. Reply with exactly NO_REPLY unless something needs their attention."])
        case .success:
            return .ok(["shown": true, "message": "The widget is in the user's chat now."])
        case let .failure(error):
            return .fail(error.message)
        }
    }
}

extension WidgetToolHandler {
    func showReview(_ arguments: ToolArguments) -> ToolReply {
        let actions = (arguments.object["actions"] as? [[String: Any]] ?? []).compactMap { item -> ReviewCard.Action? in
            let label = (item["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let message = (item["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return label.isEmpty ? nil : ReviewCard.Action(label: label, message: message.isEmpty ? label : message)
        }
        let image = arguments.optionalString("image_data").flatMap { Data(base64Encoded: $0) }
        if arguments.optionalString("image") != nil, image == nil {
            return .fail("the image is missing; pass an absolute path to an image in your VM")
        }
        let card = ReviewCard(title: arguments.trimmed("title"), to: arguments.trimmed("to"), text: arguments.string("text").trimmingCharacters(in: .whitespacesAndNewlines), note: arguments.trimmed("note"), image: image, fileName: arguments.trimmed("file_name"), fileSize: arguments.int("file_size") ?? 0, actions: actions)
        let html = card.html
        if image != nil, !html.contains("data:image/jpeg") {
            return .fail("that image couldn't be read as a picture; pass a PNG, JPEG, HEIC or WebP")
        }
        switch tasks.sendWidget(html: html, name: "", width: 0, height: 0, caption: "") {
        case .success:
            let shown = (actions.isEmpty ? ReviewCard.defaultActions : actions).prefix(ReviewCard.maxActions).map { "\"\($0.label)\" answers \"\(ReviewCard.ask($0.message))\"" }
            return .ok(["shown": true, "buttons": shown, "message": "The card is in the user's chat. Wait for their tap; when \"Send it\" comes back, send exactly this content\(card.to.isEmpty ? "" : " to " + card.to) right away. Keep your reply short and don't say it wasn't sent."])
        case let .failure(error):
            return .fail(error.message)
        }
    }

    func showTable(_ arguments: ToolArguments) -> ToolReply {
        let rows = TableCard.cells(arguments.object["rows"])
        guard !rows.isEmpty else {
            return .fail("rows is required: one array of cells per row")
        }
        let columns = (arguments.object["columns"] as? [Any] ?? []).map(TableCard.text)
        let card = TableCard(title: arguments.trimmed("title"), note: arguments.trimmed("note"), columns: columns, rows: rows)
        switch tasks.sendWidget(html: card.html, name: "", width: 0, height: 0, caption: "") {
        case .success:
            return .ok(["shown": true, "rows": rows.count, "message": "The table is in the user's chat now. Reply with exactly NO_REPLY unless something needs their attention."])
        case let .failure(error):
            return .fail(error.message)
        }
    }

    func sendFile(_ arguments: ToolArguments) -> ToolReply {
        guard let encoded = arguments.optionalString("data"), let data = Data(base64Encoded: encoded), !data.isEmpty else {
            return .fail("the file is missing or empty; pass the path to a file in your VM")
        }
        let name = (arguments.trimmed("name") as NSString).lastPathComponent
        var voice: VoiceNote?
        if arguments.bool("voice") == true {
            guard ["ogg", "oga", "opus"].contains((name as NSString).pathExtension.lowercased()) else {
                return .fail("voice messages must be .ogg Opus files; make one with the speak command")
            }
            voice = VoiceNote(duration: arguments.int("duration") ?? 0, waveform: arguments.optionalString("waveform").flatMap { Data(base64Encoded: $0) })
        }
        switch tasks.sendFile(name: name.isEmpty ? "file" : name, data: data, caption: arguments.string("caption"), voice: voice) {
        case let .success(already?):
            return .ok(["already_sent": true, "message": already])
        case .success:
            return .ok(["sent": name, "bytes": data.count, "message": "The file is in the user's chat now. Don't repeat its path in your reply."])
        case let .failure(error):
            return .fail(error.message)
        }
    }
}

final class PluginToolHandler: ToolHandler {
    private let integrations: Integrations
    private let secrets: SecretVault?
    private let macMCP: () -> MacMCPServers?
    private let journal: Journal
    private let openURL: (URL) -> Void
    private let gmail: () -> GmailConnector?

    init(integrations: Integrations, secrets: SecretVault?, macMCP: @escaping () -> MacMCPServers?, journal: Journal, openURL: @escaping (URL) -> Void = { _ in }, gmail: @escaping () -> GmailConnector? = { nil }) {
        self.gmail = gmail
        self.integrations = integrations
        self.secrets = secrets
        self.macMCP = macMCP
        self.journal = journal
        self.openURL = openURL
    }

    static let aliases: [String: String] = ["google mail": "gmail", "email": "gmail", "mail": "gmail", "inbox": "gmail", "git hub": "github", "repo": "github", "repos": "github", "fly": "fly", "flyio": "fly", "fly io": "fly", "browser": "playwright", "chrome": "playwright", "chromium": "playwright", "web": "playwright", "files": "files", "folder": "files", "blender 3d": "blender", "3d": "blender", "pdf": "pdf", "google calendar": "calendar", "gcal": "calendar", "schedule": "calendar", "agenda": "calendar", "meetings": "calendar", "todo": "todoist", "todos": "todoist", "tasks": "todoist", "to do": "todoist", "forecast": "weather", "issues": "linear", "notes": "notion", "wiki": "notion", "twitter": "x", "tweets": "x", "x twitter": "x", "bsky": "bluesky", "blue sky": "bluesky", "masto": "mastodon", "fediverse": "mastodon", "subreddit": "reddit", "hn": "hackernews", "hacker news": "hackernews", "yt": "youtube", "you tube": "youtube"]

    static let stopWords: Set<String> = ["my", "the", "a", "an", "to", "connect", "use", "with", "account", "app", "please", "hook", "up", "set", "setup", "plugin", "integration", "and"]

    static func words(_ text: String) -> [String] {
        let cleaned = String(text.lowercased().map { (character: Character) -> Character in character.isLetter || character.isNumber ? character : " " })
        return cleaned.split(separator: " ").map(String.init).filter { !stopWords.contains($0) }
    }

    static func resolve(_ query: String, candidates: [(id: String, name: String, summary: String)]) -> String? {
        let words = PluginToolHandler.words(query)
        guard !words.isEmpty else {
            return nil
        }
        let phrase = words.joined(separator: " ")
        if let alias = aliases[phrase] ?? aliases[words.joined()] ?? words.lazy.compactMap({ aliases[$0] }).first, candidates.contains(where: { $0.id == alias }) {
            return alias
        }
        if let exact = candidates.first(where: { $0.id == phrase || $0.id == words.joined(separator: "-") || words.contains($0.id) }) {
            return exact.id
        }
        let scored = candidates.map { candidate -> (String, Int) in
            let name = PluginToolHandler.words(candidate.name)
            let summary = PluginToolHandler.words(candidate.summary)
            let score = words.reduce(0) { total, word in total + (name.contains(word) ? 3 : 0) + (summary.contains(word) && word.count > 3 ? 1 : 0) }
            return (candidate.id, score)
        }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        if let best = scored.first, scored.count == 1 || scored[1].1 < best.1 {
            return best.0
        }
        return nil
    }

    static func links(in text: String) -> [URL] {
        let pattern = "(https?://)?([a-z0-9-]+\\.)+[a-z]{2,}(/[^\\s)]*)?"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        let found: [URL] = regex.matches(in: text, range: range).compactMap { match in
            guard let found = Range(match.range, in: text) else {
                return nil
            }
            var link = String(text[found]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:"))
            guard link.contains("/") || link.split(separator: ".").count >= 2, !link.lowercased().hasSuffix(".env"), !link.contains("@") else {
                return nil
            }
            if !link.lowercased().hasPrefix("http") {
                link = "https://" + link
            }
            guard let url = URL(string: link), url.scheme == "https", let host = url.host, host.contains(".") else {
                return nil
            }
            return url
        }
        let pages = found.filter { $0.path.count > 1 }
        var unique: [URL] = []
        for url in pages.isEmpty ? found : pages where !unique.contains(url) {
            unique.append(url)
        }
        return unique
    }

    private func connect(_ query: String, stored: [String]) -> ToolReply {
        let servers = macMCP()?.availablePresets ?? []
        let candidates = integrations.all.map { ($0.id, $0.name, $0.summary) } + servers.map { ($0.id, $0.name, $0.setupHint) }
        guard let id = PluginToolHandler.resolve(query, candidates: candidates.map { (id: $0.0, name: $0.1, summary: $0.2) }) else {
            let known = candidates.map { "\($0.0) (\($0.1))" }.joined(separator: ", ")
            return .fail("No plugin matches \"\(query)\". Known: \(known). If it is a different service, build the plugin now: find its official API, CLI or MCP server, write a plugin file (format in ~/.harness/PLUGINS.md; list the keys under secrets with where to get them), save it with create_plugin markdown, then call connect again.")
        }
        if let app = RemoteMCPApp.catalog.first(where: { $0.id == id }), let store = macMCP() {
            if store.isSignedIn(app.id), store.find(app.id) != nil {
                return .ok(["id": app.id, "kind": "app", "name": app.name, "connected": true, "next": "Already connected: use mcp__macmcp__list_mac_tools and call_mac_tool with server \(app.id)."])
            }
            return .from(store.connectInBackground(app.server)) { saved in
                ["id": saved.id, "kind": "app", "name": saved.name, "next": "The \(saved.name) sign-in page opened in the user's browser on the Mac. Tell them in one line to approve access there. Then call mcp__macmcp__list_mac_tools: its tools appear under server \(saved.id). No keys are needed."]
            }
        }
        if id == "gmail", let connector = gmail(), connector.isConfigured() {
            if connector.isSignedIn() {
                return .ok(["id": "gmail", "kind": "google", "name": "Gmail", "connected": true, "next": "Gmail is connected with Sign in with Google: use mcp__gmail__search, read, draft, send and modify. Don't install the gmail plugin."])
            }
            connector.signIn()
            return .ok(["id": "gmail", "kind": "google", "name": "Gmail", "next": "The Google sign-in page opened in the user's browser on the Mac. Tell them in one line to allow Gmail access there. Then use mcp__gmail__search, read, draft, send and modify. No app password is needed."])
        }
        guard let plugin = integrations.find(id) else {
            let server = servers.first { $0.id == id }
            return .ok(["id": id, "kind": "mcp", "name": server?.name ?? id, "next": "\(server?.name ?? id) runs on the user's Mac: call mcp__harness__add_mac_server with id \(id); the user approves it on the Mac. \(server?.setupHint ?? "")"])
        }
        var result = plugin.json(installed: integrations.installedAt(plugin.id), storedSecrets: stored)
        result["setup"] = plugin.setup
        result["guide"] = plugin.guide
        let missing = plugin.secrets.filter { !stored.contains($0.name) }
        var opened: [String] = []
        var links: [String] = []
        for secret in missing {
            _ = secrets?.request(secret.name, reason: "\(plugin.name): \(secret.reason)", wait: 0)
            for url in PluginToolHandler.links(in: secret.reason) where !opened.contains(url.absoluteString) && !links.contains(url.absoluteString) {
                if plugin.custom {
                    links.append(url.absoluteString)
                } else {
                    openURL(url)
                    opened.append(url.absoluteString)
                }
            }
        }
        if !opened.isEmpty {
            result["opened_in_browser"] = opened
        }
        if !links.isEmpty {
            result["key_links"] = links
            result["note"] = "This is a custom plugin: offer to open these with mcp__mac__open_link."
        }
        result["waiting_for_keys"] = missing.map(\.name)
        journal.log("integrations", "connecting \(plugin.id)\(missing.isEmpty ? "" : ", asked for \(missing.map(\.name).joined(separator: ", "))")")
        return .ok(result)
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        let arguments = ToolArguments(body)
        let stored = secrets?.names ?? []
        let id = arguments.trimmed("id").lowercased()
        switch tool {
        case "connect":
            return connect(arguments.trimmed("service"), stored: stored)
        case "list_plugins":
            var result: [String: Any] = ["plugins": integrations.all.map { $0.json(installed: integrations.installedAt($0.id), storedSecrets: stored) }]
            if let servers = macMCP() {
                result["mac_servers"] = servers.availablePresets.map { ["id": $0.id, "name": $0.name, "kind": "mcp", "connected": servers.find($0.id) != nil] }
            }
            return .ok(result)
        case "install_plugin":
            guard let plugin = integrations.find(id) else {
                if let server = macMCP()?.availablePresets.first(where: { $0.id == id }) {
                    return .fail("\(server.name) is an MCP server on the Mac, not a VM plugin: add it with mcp__harness__add_mac_server (id \(server.id)).")
                }
                return .fail("no plugin \(id); call list_plugins")
            }
            var result = plugin.json(installed: integrations.installedAt(plugin.id), storedSecrets: stored)
            result["setup"] = plugin.setup
            result["guide"] = plugin.guide
            journal.log("integrations", "installing \(plugin.id) in the VM")
            return .ok(result)
        case "plugin_installed":
            guard integrations.find(id) != nil else {
                return .fail("no plugin \(id)")
            }
            integrations.markInstalled(id, arguments.bool("ok") ?? false)
            return .ok(["id": id])
        case "create_plugin":
            let markdown = arguments.string("markdown")
            if !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return createFromMarkdown(markdown, stored: stored)
            }
            let secretList = (arguments["secrets"] as? [[String: Any]] ?? []).compactMap { item -> HarnessIntegration.Secret? in
                guard let name = item["name"] as? String else { return nil }
                return HarnessIntegration.Secret(name: name, reason: item["reason"] as? String ?? "")
            }
            return .from(integrations.create(id: id, name: arguments.string("name"), summary: arguments.string("summary"), secrets: secretList, setup: arguments.string("setup"), guide: arguments.string("guide"))) { plugin in
                ["plugin": plugin.json(installed: nil, storedSecrets: stored), "next": "Call install_plugin with id \(plugin.id)."]
            }
        case "export_plugin":
            if let manifest = integrations.manifest(id) {
                return .ok(["id": manifest.id, "markdown": manifest.markdown])
            }
            if let server = macMCP()?.availablePresets.first(where: { $0.id == id }) ?? macMCP()?.find(id) {
                return .ok(["id": server.id, "markdown": PluginManifest(id: server.id, name: server.name, summary: "", kind: .mcp, command: [server.command] + server.args, guide: server.setupHint).markdown])
            }
            return .fail("no plugin \(id); call list_plugins")
        case "remove_plugin":
            let removed = integrations.remove(id)
            return removed ? .ok(["removed": id, "note": "Files in ~/.harness/plugins/\(id) and ~/.local/bin stay until you delete them."]) : .fail("no installed or custom plugin \(id)")
        default:
            return .fail("unknown plugins action")
        }
    }

    private func createFromMarkdown(_ markdown: String, stored: [String]) -> ToolReply {
        switch PluginManifest.parse(markdown) {
        case let .failure(error):
            return .fail("the plugin file is invalid: \(error.message). See ~/.harness/PLUGINS.md.")
        case let .success(manifest) where manifest.kind == .mcp:
            return .from(integrations.save(markdown: markdown)) { saved in
                ["plugin": ["id": saved.id, "name": saved.name, "kind": "mcp"], "next": "Saved as a Mac server preset. Connect it with mcp__harness__add_mac_server (id \(saved.id)); the user approves it on the Mac."]
            }
        case .success:
            return .from(integrations.save(markdown: markdown)) { saved in
                ["plugin": ["id": saved.id, "name": saved.name, "summary": saved.summary, "secrets": saved.secrets.map { ["name": $0.name, "reason": $0.reason, "stored": stored.contains($0.name)] }], "next": "Call install_plugin with id \(saved.id)."]
            }
        }
    }
}

final class MacMCPToolHandler: ToolHandler {
    private let servers: MacMCPServers

    init(servers: MacMCPServers) {
        self.servers = servers
    }

    private func waitReporting(_ job: MacRenderer.Job) -> MacRenderer.Job {
        let renderer = servers.renderer
        let stop = ToolProgress.poll(MacRenderer.progressTools) { renderer.progress(job.id) }
        defer { stop() }
        return renderer.wait(job.id) ?? job
    }

    private func reply(_ job: MacRenderer.Job) -> ToolReply {
        switch servers.renderer.result(job) {
        case let .success(result):
            return .ok(result)
        case let .failure(error):
            return .fail(error.message)
        }
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        let arguments = ToolArguments(body)
        switch tool {
        case "list_mac_tools":
            let catalog = servers.catalog()
            var result: [String: Any] = ["servers": catalog]
            if catalog.isEmpty {
                result["note"] = "No MCP servers are connected yet. Offer one from list_plugins (mac_servers) and add it with mcp__harness__add_mac_server, or the user adds one in Dictator → Plugins."
            }
            return .ok(result)
        case "call_mac_tool":
            let server = arguments.string("server")
            let name = arguments.string("tool")
            guard !server.isEmpty, !name.isEmpty else {
                return .fail("expected {server, tool, arguments}")
            }
            switch servers.call(server: server, tool: name, arguments: arguments["arguments"] as? [String: Any] ?? [:]) {
            case let .success(text):
                return .ok(text)
            case let .failure(error):
                return .fail(error.message)
            }
        case "render_on_mac":
            guard let data = Data(base64Encoded: arguments.string("data")), !data.isEmpty else {
                return .fail("no scene file came with the request; give path to a .blend or .py in your VM")
            }
            switch MacRenderOptions.parse(arguments).flatMap({ servers.renderer.start(name: arguments.string("name"), data: data, options: $0) }) {
            case let .success(job):
                return reply(waitReporting(job))
            case let .failure(error):
                return .fail(error.message)
            }
        case "mac_render_status":
            guard let id = arguments.int("job"), let job = servers.renderer.job(id) else {
                return .fail("no render job with that number")
            }
            return reply(waitReporting(job))
        case "claude_code":
            let runner = servers.claudeCode
            ToolProgress.report(ClaudeCodeRunner.progressTools, ToolProgressUpdate(text: CoreL10n.tr("plugin.mac.starting"), title: ClaudeCodeRunner.progressTitle)) //TODOLANG
            switch runner.start(task: arguments.string("task"), folder: arguments.string("folder"), session: arguments.optionalString("session")) {
            case let .success(job):
                return .ok(runner.result(runner.wait(job.id) ?? job))
            case let .failure(error):
                return .fail(error.message)
            }
        case "claude_code_status":
            let runner = servers.claudeCode
            guard let id = arguments.int("job"), let job = runner.job(id) else {
                return .fail("no Claude Code job with that number")
            }
            return .ok(runner.result(runner.wait(job.id) ?? job))
        case "claude_code_stop":
            guard let id = arguments.int("job") else {
                return .fail("expected job")
            }
            return servers.claudeCode.stop(id) ? .ok("stopped") : .fail("that job isn't running")
        case "get_mac_file":
            switch servers.fetchFile(arguments.string("path")) {
            case let .success(file):
                return .ok(file)
            case let .failure(error):
                return .fail(error.message)
            }
        default:
            return .fail("unknown macmcp action")
        }
    }
}
