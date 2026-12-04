import LoomCore
import PasskeysFixture

func passkeysExamples() -> [ScreenExample] {
    let main = TelegramPasskey(id: "mac", name: "MacBook Pro", date: 1_735_689_660, emojiId: 8_123_456_789_000_001_234)
    let others = [
        TelegramPasskey(id: "long", name: FixtureDomain.strings[2], date: 1_735_689_540, emojiId: nil),
        TelegramPasskey(id: "rtl", name: FixtureDomain.strings[3], date: 0, emojiId: 0),
        TelegramPasskey(id: "unknown", name: "", date: -1, emojiId: Int64.min),
    ]
    let many = (0..<125).map { index in
        TelegramPasskey(id: "credential-\(index)", name: "Device \(index)", date: 1_735_689_660, emojiId: index % 2 == 0 ? 123 : nil)
    }
    return [
        ScreenExample(name: "loading", functions: ["passkeys.initial": .null, "passkeys.create": .null, "passkeys.delete": .null],
                      events: ["primary": [], "close": []]),
        passkeyExample("empty", items: [], createStatus: "created", created: main),
        passkeyExample("one", items: [main], createStatus: "created", created: main),
        passkeyExample("many", items: [main] + others, createStatus: "created", created: others[1]),
        passkeyExample("large", items: many, configuration: ["passkeys_account_passkeys_max": 125.0]),
        passkeyExample("zero-quota", items: [], configuration: ["passkeys_account_passkeys_max": 0.0]),
        passkeyExample("fractional-quota", items: [main], configuration: ["passkeys_account_passkeys_max": 1.9]),
        passkeyExample("unknown-quota", items: [main] + others + [many[0]], configuration: ["passkeys_account_passkeys_max": "unknown"]),
        passkeyExample("cancelled", items: [main], createStatus: "cancelled", deleteStatus: "cancelled"),
        passkeyExample("failed", items: [main], createStatus: "failed", deleteStatus: "failed"),
        passkeyExample("unknown-result", items: [main], createStatus: "unexpected", deleteStatus: "unexpected"),
        passkeyExample("busy", items: [main], state: ["createEnabled": false]),
    ]
}

private func passkeyExample(
    _ name: String, items: [TelegramPasskey], configuration: [String: Any] = [:],
    state: [String: Value] = [:], createStatus: String? = nil, created: TelegramPasskey? = nil,
    deleteStatus: String = "deleted"
) -> ScreenExample {
    var events: [String: [Value]] = ["primary": [], "deletePicked": ["mac"], "close": []]
    var deleteState = state
    if items.contains(where: { $0.id == "mac" }) {
        events["deleteConfirmed"] = []
        deleteState["deleteCandidate"] = "mac"
    }
    return ScreenExample(name: name, state: deleteState, events: events,
                         observedSlots: ["createEnabled", "createAttempt", "deleteAttempt", "deleteCandidate", "deleteRequest"],
                         makeLibrary: { _ in
        let library = PasskeysFixtureLibrary.make(items, configuration: configuration)
        library.implementSource("passkeys.create") { args, _, update in
            let attempt = args[0]
            guard let createStatus, (attempt.asInt ?? 0) > 0 else { return {} }
            update(.record(["attempt": attempt, "status": .string(createStatus), "passkey": created.map(PasskeysFixtureLibrary.row) ?? .null]))
            return {}
        }
        library.implementSource("passkeys.delete") { args, _, update in
            let request = args[0]
            if request != .null { update(.record(["request": request, "status": .string(deleteStatus)])) }
            return {}
        }
        return library
    })
}
