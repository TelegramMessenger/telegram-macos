import LoginWidgetFixture
import LoomCore

func loginwidgetExamples() -> [ScreenExample] {
    let accounts: Value = ["preferred": "a", "items": [["id": "a", "name": "Ada", "avatar": "account:a"]]]
    let functions: [String: Value] = ["loginWidget.accounts": accounts, "loginWidget.emoji": .record([:])]
    func example(_ name: String, bot: String, write: Bool = true, phone: Bool = false, codes: Value = .null, refresh: Bool = false) -> ScreenExample {
        var prompt: [String: Value] = ["bot": .string(bot), "domain": "example.org", "avatar": "peer:1", "client": .null,
                                       "phone": .bool(phone), "write": .bool(write), "codes": codes, "codeFirst": true]
        var state = permissionTextState()
        state["prompt"] = .record(prompt)
        state["accountId"] = "a"
        state["urlAuth"] = true
        if refresh {
            state["request"] = ["id": 1, "kind": "refresh", "account": "b"]
            prompt["bot"] = "Another **literal** name"
        }
        let refreshedPrompt = Value.record(prompt)
        return ScreenExample(name: name, state: state, functions: functions) { _ in
            let library = loginWidgetPermissions()
            library.implementSource("loginWidget.operation") { args, call, _ in
                if refresh, case let .record(request) = args[1], request["kind"] == "refresh" {
                    call.send(args[0].text, [request["id"] ?? .null, "ready", refreshedPrompt])
                }
                return {}
            }
            return library
        }
    }
    return [
        example("Write permission", bot: "Example Bot"),
        example("Empty bot name", bot: ""),
        example("Literal bot name and phone consent", bot: #"**bold** [link](target) \ %@ %1$@ {bot} 🦆"#, phone: true),
        example("Refreshed bot name", bot: "Original", refresh: true),
        example("Without write permission", bot: "Example Bot", write: false),
        example("Choosing a code", bot: "Example Bot", codes: ["1", "2"])
    ]
}
