import LoomCore

extension LoomHostProfile {
    public static let telegram: LoomHostProfile = {
        LoomTelegramModules.register()
        var profile = LoomHostProfile(name: "Telegram", prelude: { LoomPrelude.telegram }, preludeDocs: { LoomPrelude.docs }, docs: ["telegram-skins": { LoomPrelude.skinDocs }, LoomDesignGuide.topic: { LoomDesignGuide.text }, LoomPreludeComponents.topic: { LoomPreludeComponents.markdown }], libraries: { LoomTelegramLibraries.registry() }, tooling: .telegram)
        profile.referencePrelude = { LoomPrelude.telegram }
        profile.previewContracts = LoomSkinContracts.probes
        profile.contractNames = Set(LoomSkinContracts.all.keys)
        return profile
    }()
}

extension LoomHostTooling {
    public static let telegram = LoomHostTooling(
        sourceDirectories: ["packages", "Telegram-Mac"], localizationDirectory: "Telegram-Mac",
        stringsPath: "Telegram-Mac/en.lproj/Localizable.strings",
        themeOverridePath: "Telegram-Mac/LoomTheme.local.json",
        hostSourceDirectories: ["Telegram-Mac/packages-integration"],
        assistantTooltip: "Ask Telegram AI Assistant with Loom context (⌘K)",
        galleryMessages: LoomLibrary(name: "telegram", summary: "Telegram reads require an account.", functions: [
            LoomFunction("messages.recent", ["count"], optional: 1, kind: .source, access: .user, summary: "Recent text messages."),
            LoomFunction("messages.search", ["location", "query", "limit"], optional: 1, kind: .async, access: .user, summary: "Search Telegram messages.")
        ]),
        repositoryMarker: "packages/Loom/Package.swift",
        themeDirectory: "tools/loom/theme", fuzzCorpusDirectory: "tools/loom/fuzz-corpus",
        cliGuidePaths: ["docs/loom/tools/cli.md", "docs/tools/cli.md"],
        docSearchPaths: ["docs/START_HERE.md", "docs/loom"],
        exampleScreenID: "settings.archive",
        browserSectionIcons: [LoomSectionIcon("telegram", symbol: "paperplane")],
        completion: .telegram)
}
