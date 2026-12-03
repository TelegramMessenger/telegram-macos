import LoomCore

extension LoomHostProfile {
    public static let telegram = LoomHostProfile(name: "Telegram", prelude: { LoomPrelude.telegram }, preludeDocs: { LoomPrelude.docs }, docs: [LoomDesignGuide.topic: { LoomDesignGuide.text }], libraries: { LoomTelegramLibraries.registry() }, tooling: .telegram)
}

extension LoomHostTooling {
    public static let telegram = LoomHostTooling(
        sourceDirectories: ["packages", "Telegram-Mac"],
        localizationDirectory: "Telegram-Mac",
        stringsPath: "Telegram-Mac/en.lproj/Localizable.strings",
        themeOverridePath: "Telegram-Mac/LoomTheme.local.json",
        hostSourceDirectories: ["Telegram-Mac/packages-integration"],
        assistantTooltip: "Ask Telegram AI Assistant with Loom context (⌘K)",
        galleryMessages: LoomLibrary(name: "telegram", summary: "Telegram reads require an account.", functions: [
            LoomFunction("messages.recent", ["count"], optional: 1, kind: .source, access: .user, summary: "Recent text messages."),
            LoomFunction("messages.search", ["location", "query", "limit"], optional: 1, kind: .async, access: .user, summary: "Search Telegram messages.")
        ]),
        repositoryMarker: "packages/Loom/Package.swift",
        themeDirectory: "tools/loom/theme",
        fuzzCorpusDirectory: "tools/loom/fuzz-corpus",
        cliGuidePaths: ["docs/loom/tools/cli.md", "docs/tools/cli.md"],
        docSearchPaths: ["docs/START_HERE.md", "docs/loom"],
        exampleScreenID: "settings.archive",
        browserSectionIcons: [LoomSectionIcon("telegram", symbol: "paperplane")],
        completion: .telegram
    )
}
