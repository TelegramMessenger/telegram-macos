import Foundation

public enum StudioGuide {
    public static var markdown: String {
        let sections = ["overview", "points", "permissions", "telegram", "libraries", "views", "design", "tests", "limits"].compactMap { StudioCapabilities.text($0) }
        return """
        # Building interface add-ons in Telegram

        Generated from the Telegram source by `swift run --package-path packages/AssistantStudio assistant-guide guide`. The running app returns the same text, always current for the installed version, through mcp__telegram__addon_capabilities (topics: \(StudioCapabilities.topics.joined(separator: ", "))); prefer it when they differ.

        ## Tools (mcp__telegram__*)

        \(AssistantStudio.specs.map { "- `\($0.name)` (\($0.rule == "allow" ? "runs freely" : "the user confirms in Telegram")): \($0.description)" }.joined(separator: "\n"))

        ## Loom Developer projects

        The user may be working in Loom Developer, Telegram's add-on workspace (Settings → Developer → Loom Developer in Debug builds). Then the chat is attached to that window and every request carries a `[The user is working in Loom Developer …]` block with the project folder, its plugin id, the open file, the files, the run state, the access level (`full`: every declared permission granted without the consent sheet; `user`: an ordinary add-on with the consent sheet), the permissions switched off for testing, and the current errors. Requests are about that project unless they clearly are not:
        - Use the plugin id from the block as the `id` of `addon_read`, `addon_write`, `addon_check`, `addon_test` and `addon_preview`. They read and write the project's own folder, not a draft. Don't start a new add-on with `addon_new` unless the user asks.
        - The workspace reloads a running project after every write, so a change is live in the app at once. `addon_apply` on the project runs it from Loom Developer (installs it as a development plugin and opens its panel, page or overlay); it never makes a second copy.
        - After each change, read the errors in the next request's block (or run `addon_check`) and fix them before you answer.
        - A project at the `app` access level is local only: it runs at app trust with sensitive functions (sign-in, passcode, sessions, payments and the like) refused, so it may call Telegram's app library functions, but it can't be exported or shared. `addon_check` and `addon_test` still compile at user access, where app-only functions are unknown; for those, rely on the errors in the request's block. Never suggest publishing or sharing an `app` project; to share it, move it to `full` or `user` and remove the app-only calls.
        - The user tests the result in the app: say what to open and what to look at.

        \(sections.joined(separator: "\n\n"))

        \(StudioCapabilities.addonLanguageNotes)

        # Starters

        \(StudioTemplates.kinds.map { "## \($0.kind)\n\n\($0.summary)\n\n```loom\n\($0.document("Example").trimmingCharacters(in: .whitespacesAndNewlines))\n```" }.joined(separator: "\n\n"))

        """
    }

    public static var harnessSource: String {
        let text = markdown
        precondition(!text.contains("\"\"\"##"), "the guide contains the raw string delimiter")
        return """
        import Foundation

        enum GuestAddons {
            static let fileName = "ADDONS.md"

            static let guide = ##\"\"\"
        \(text)
        \"\"\"##
        }

        """
    }

    public static var catalogJSON: String {
        let object: [String: Any] = ["group": AssistantStudio.group, "tools": AssistantStudio.specs.map(\.catalogEntry)]
        return String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data(), as: UTF8.self) + "\n"
    }
}
