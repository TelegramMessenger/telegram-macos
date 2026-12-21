import Foundation

public enum StudioGuide {
    public static var markdown: String {
        let sections = ["overview", "points", "permissions", "telegram", "libraries", "views", "design", "tests", "limits"].compactMap { StudioCapabilities.text($0) }
        let tools = AssistantStudio.specs.map { "- `\($0.name)` (\($0.rule == "allow" ? "runs freely" : "the user confirms in Telegram")): \($0.description)" }.joined(separator: "\n")
        return StudioResources.text("guide.md", fields: [
            ("guideTopics", StudioCapabilities.topics.joined(separator: ", ")),
            ("guideTools", tools),
            ("guideSections", sections.joined(separator: "\n\n")),
            ("guideLanguageNotes", StudioCapabilities.addonLanguageNotes),
            ("guideStarters", StudioTemplates.kinds.map(\.guideSection).joined(separator: "\n\n"))
        ])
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
