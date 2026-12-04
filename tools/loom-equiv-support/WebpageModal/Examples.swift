import LoomCore
import LoomTelegram
@testable import WebpageModalFixture

func webapp_webpageExamples() -> [ScreenExample] {
    FixtureDomain.booleans.flatMap { standalone in
        FixtureDomain.booleans.flatMap { back in
            FixtureDomain.booleans.map { light in
                let name = "\(standalone ? "Modal" : "Embedded")-\(back ? "back" : "close")-\(light ? "light" : "dark")"
                return ScreenExample(name: name) { _ in
                    let library = LoomLibraries([LoomTelegramLibraries.webpage])
                    library.implementSource("webpage.state") { _, _, update in
                        update(pageRecord(standalone: standalone, back: back, light: light))
                        return {}
                    }
                    return library
                }
            }
        }
    }
}

func webapp_popupExamples() -> [ScreenExample] {
    func example(_ name: String, buttons: [[String: String]], message: String = "") -> ScreenExample {
        let state = popupState(["title": "Example Bot", "message": message, "buttons": buttons])
        return ScreenExample(name: name, state: state, events: ["primary": []])
    }
    return [
        example("Standard buttons", buttons: [["type": "ok", "id": "a"], ["type": "cancel", "id": "b"], ["type": "close", "id": "c"]], message: "Message"),
        example("Standard and custom", buttons: [["type": "close", "id": "a"], ["text": "OK"]]),
        example("Destructive and cancel", buttons: [["type": "destructive", "text": "Remove a long named item"], ["type": "cancel"]]),
        example("Unknown type and empty custom title", buttons: [["type": "unknown"], ["text": "", "id": "empty"]]),
        example("Three button limit", buttons: [["type": "default", "text": "%@"], ["type": "ok", "text": "ignored"], ["type": "destructive", "text": "Close"], ["type": "cancel"]]),
    ]
}
