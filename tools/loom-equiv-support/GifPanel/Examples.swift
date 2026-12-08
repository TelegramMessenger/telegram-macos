import LoomCore
import LoomTelegram
@testable import GifPanelFixture

func gifPanelExamples() -> [ScreenExample] {
    FixtureDomain.booleans.map { premium in
        let limit = 2
        return ScreenExample(name: premium ? "Save a GIF with Premium" : "Save a GIF at the free account limit",
                             state: ["picked": "gif.2"],
                             functions: ["gifPanel.saved": ["items": [["id": "gif.1", "file": true]], "limit": 1, "premiumLimit": .int(limit)],
                                         "gifPanel.emojis": [], "gifPanel.restriction": "", "gifPanel.released": false,
                                         "account.isPremium": .bool(premium), "gifPanel.rows": []],
                             events: ["menu": ["gif.2"], "menuPicked": ["save"]]) { observations in
            let libraries = LoomLibraries([LoomTelegramLibraries.gifPanel])
            libraries.implementAction("gifPanel.limitNotice") { _, _ in
                observations.effect("showModalText", favoriteLimitNotice(limit))
            }
            return libraries
        }
    }
}
