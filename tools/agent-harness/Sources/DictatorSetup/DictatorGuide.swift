import Foundation

public enum DictatorBundle {
    public static let helperPath = "Contents/Helpers/dictator"

    public static func executable(appBundle: URL, executableDirectory: URL?, exists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String {
        let bundled = appBundle.appendingPathComponent(helperPath).path
        if appBundle.pathExtension == "app" || exists(bundled) {
            return bundled
        }
        if let directory = executableDirectory {
            let built = directory.appendingPathComponent(DictatorCLI.executableName).path
            if exists(built) {
                return built
            }
        }
        return bundled
    }

    public static func doctorCommand(executable: String) -> String {
        return DictatorGuide.shellQuoted(executable) + " doctor"
    }
}

public enum DictatorGuide {
    public static func registration(executable: String) -> String {
        return """
        Claude Code:
            claude mcp add dictator \(DictatorGuide.shellQuoted(executable)) mcp

        Claude Desktop (claude_desktop_config.json) and other MCP clients that read an mcpServers block:
        \(mcpServersJSON(executable: executable))

        Codex CLI (~/.codex/config.toml):
            [mcp_servers.dictator]
            command = \(tomlQuoted(executable))
            args = ["mcp"]
        """
    }

    public static func mcpServersJSON(executable: String) -> String {
        let object: [String: Any] = ["mcpServers": ["dictator": ["command": executable, "args": ["mcp"]]]]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    public static func claudeCommand(executable: String) -> String {
        return "claude mcp add dictator \(shellQuoted(executable)) mcp"
    }

    public static func shellQuoted(_ value: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+:@%,=")
        if !value.isEmpty, value.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func tomlQuoted(_ value: String) -> String {
        return "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    public static func text(executable: String = "dictator") -> String {
        return """
        # Setting up Dictator: a playbook for AI agents

        Dictator is a Mac app that runs the user's personal AI agent in an isolated Linux virtual machine on their Mac.
        The user talks to the agent in a special Telegram build (the AI Assistant chat), and Dictator also offers
        system-wide dictation. Your job is to bring Dictator to "ready" with as little work for the user as
        possible, and to hand the user exactly the steps that only they may do.

        You talk to Dictator through `dictator` (or the same tools over MCP). Dictator only lets this tool read the
        setup report and run setup steps. Everything that touches the user's Telegram, their messages or their
        security settings stays with the user, and Dictator refuses it from here by design.

        ## Check where things are

        Run `dictator doctor --json` (MCP: `dictator_doctor`) at the start and after every step. It returns
        `ready` and a list of `steps`, each with:

        - `state`: `done`, `in_progress`, `needs_action` (you can do it), `needs_human` (only the user can),
          `failed`, `blocked` (waits for another step) or `not_applicable`
        - `required`: whether Dictator needs it to be ready; the rest are optional comforts
        - `detail`: what is going on, in plain words
        - `needsHuman` and `humanAction`: what the user has to do; tell them in your own words, in their language
        - `nextAction`: `setup_command` (a command to run), `open_url` (a page the user opens), `open_settings`
          (`dictator setup open <value>`) or `wait` (seconds to wait before checking again)

        `next` names the first step that still needs something. If `dictator` exits with code 3, Dictator isn't
        running: start it with `dictator launch` (MCP: `dictator_launch`).

        ## Order of steps

        1. `dictator status`. If Dictator isn't running, `dictator launch`.
        2. Start the agent's computer at once: `dictator setup provision`. It downloads Linux and installs the agent
           in about 10 to 20 minutes, runs in the background and doesn't need a model yet. If the `network` step
           fails, the Mac's connection, VPN, proxy or firewall blocks a site; tell the user which one, then run
           `dictator setup provision` again.
        3. Telegram app (`telegram_app`). If it needs the user, ask them to install or open the Telegram build for
           Dictator; `dictator setup open telegram` shows them the page with the download.
        4. Model (`model`). Ask the user how the agent should think, for example: "Dictator needs an AI model. Do
           you have an API key for OpenRouter, Anthropic, OpenAI, xAI or Ollama Cloud, a ChatGPT Plus or Pro plan,
           or Ollama or LM Studio on this Mac?"
           - An API key: let the user paste it, then pass it on standard input so it never lands in a command line
             or a log: `printf %s "$KEY" | dictator setup provider --provider anthropic --api-key-stdin`
             (MCP: `dictator_set_provider`). The `docs` field lists where each provider's keys are made.
           - ChatGPT: `dictator setup chatgpt` opens the sign-in in the user's browser. Tell them to sign in and
             allow plan usage; never sign in for them. Check `doctor` until the model step is done.
           - Ollama or LM Studio: `dictator setup provider --provider ollama` (or `lmstudio`) while it runs.
           Setup can't switch a provider that is already connected; the user does that in Dictator.
        5. Connection to Telegram (`pairing`): `dictator setup connect`. Telegram then asks whether to connect
           Dictator. Say: "Telegram is asking whether to connect Dictator. Please click Allow." Wait and check
           `doctor`; only the user's click connects them.
        6. Agent (`agent`): it starts on its own once the computer, the model and the connection are there. If it is
           stopped, `dictator setup provision` starts it.
        7. Optional, only if the user wants them:
           - Dictation: `dictator setup open dictation`; the user picks a shortcut and allows the microphone.
           - macOS permissions: `dictator setup open accessibility|microphone|speech` opens the right pane or the
             macOS prompt; the user flips the switch or clicks Allow.
           - Comforts: `dictator setup preferences --launch-at-login on --auto-update-agent on --auto-install-updates on`.
           - Plugins: `dictator setup plugins install <id>` for a built-in plugin the user asked for.

        ## What only the user can do, and how to ask

        | Step | Ask the user to |
        |---|---|
        | Telegram build | install or open the Telegram build for Dictator |
        | API key | create a key at the provider's page and paste it to you |
        | ChatGPT | sign in in the browser window Dictator opened |
        | Pairing | click Allow in Telegram |
        | macOS permissions | turn on Dictator in System Settings, or click Allow in the macOS prompt |
        | Login item | allow Dictator in System Settings → General → Login Items if macOS asks |
        | Lockdown | nothing: it is their choice; only they turn it off, in Dictator |

        Keep requests short and concrete: one thing at a time, where to click, and what they will see.

        ## Never

        - Never send messages, read chats or act in Telegram for the user. Dictator refuses it from this tool.
        - Never approve pairing, click Allow, or answer a Dictator or macOS approval for the user: not with
          computer use, UI scripting, AppleScript, Accessibility or keystrokes.
        - Never turn Lockdown off, and never loosen what the agent may do: Telegram rules, Full Access, blocked chats,
          Mac script rules, internet or auto-approval for the agent's computer.
        - Never edit Dictator's files (~/Library/Application Support/AgentHarness) or its Keychain items, and
          never use the developer `agent-harness` command.
        - Never put an API key in a command line, a file or a message; pass it on standard input.
        - Never sign in to the user's accounts for them, and don't install plugins they didn't ask for.
        - When Dictator refuses something (exit code 4, or HTTP 403 over MCP), don't look for a way around it.
          Tell the user what to do in Dictator instead.

        ## Commands and exit codes

        `\(executable) status|doctor [--json]`, `\(executable) launch`, `\(executable) setup ...`, `\(executable) guide`,
        `\(executable) mcp`. Exit codes: 0 done, 1 failed, 2 usage, 3 Dictator isn't running, 4 refused.

        ## Use it over MCP

        \(registration(executable: executable))
        """
    }
}
