import FrozenAccountFixture

func frozenAccountExamples() -> [ScreenExample] {
    let cases: [(String, [String: Any])] = [
        ("absent", [:]),
        ("zero", ["freeze_until_date": 0.0]),
        ("negative", ["freeze_until_date": -1.0]),
        ("unknown", ["freeze_until_date": "unknown", "freeze_appeal_url": 123.0]),
        ("first-positive", ["freeze_until_date": 1.0]),
        ("new-year", ["freeze_until_date": 1_735_689_660.0, "freeze_appeal_url": "https://t.me/appeal"]),
        ("latest", ["freeze_until_date": Double(Int32.max), "freeze_appeal_url": ""]),
    ]
    return cases.map { name, configuration in
        ScreenExample(name: name, events: ["primary": []],
                      presentationFunctions: ["frozenAccount.formatDeadline"], makeLibrary: { log in
            frozenAccountFixture(configuration, effect: log.effect)
        })
    }
}
