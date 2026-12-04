import LoomCore
import LoomTelegram
@testable import PackTitleFixture

func packTitleExamples() -> [ScreenExample] {
    func rename(_ fixture: String, name: String, submit: String = "title") -> ScreenExample {
        ScreenExample(name: fixture, state: renamePresentation(["renamedPack", "1", .string(name)]).state,
                      events: ["primary": [], "submit": [.string(submit)], "close": []])
    }

    return [
        ScreenExample(name: "Before the host supplies the naming mode"),
        ScreenExample(name: "Create a pack", state: createState(), events: ["primary": [], "submit": ["title"], "close": []]),
        rename("Rename a pack with surrounding whitespace", name: "  Cats and Dogs  "),
        rename("Rename an unnamed pack", name: ""),
        rename("Rename to whitespace only", name: " \t\n\u{00a0}"),
        rename("Rename to one character", name: "A"),
        rename("Rename a long pack name", name: String(repeating: "Cat ", count: 16)),
        rename("Rename a pack with an RTL name", name: "  ملصقات القطط  "),
        rename("Ignore submit from an unknown field", name: "Cats", submit: "unknown"),
    ]
}

func stickerPackPreviewExamples() -> [ScreenExample] {
    let pack: Value = ["id": "1", "title": "Cats", "name": "cats", "installed": true, "own": true, "files": []]
    return [ScreenExample(name: "Open the rename dialog for an owned sticker pack",
                          functions: ["stickerPreview.packs": ["status": "loaded", "packs": .list([pack])],
                                      "stickerPreview.chat": ["canSend": true, "canSchedule": true], "account.isPremium": false],
                          events: ["rightButton": [], "packAction": ["rename"]]) { observations in
        let libraries = LoomLibraries([LoomTelegramLibraries.stickerPreview])
        libraries.implementAction("stickerPreview.rename") { args, _ in
            let dialog = renamePresentation(args)
            observations.effect("openStickerPackTitle", [.string(dialog.title), dialog.state["name"] ?? .null])
        }
        return libraries
    }]
}
