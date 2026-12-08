import LoomCore
import SetupEmailFixture

func setupEmailExamples() -> [ScreenExample] {
    let emails = [
        "", "missing-at.example", "a@b.c", "a@b.co", "a@b." + String(repeating: "t", count: 64),
        "a@b." + String(repeating: "t", count: 65), "a+b%_@example.com",
        "name <person@example.com>", "mailto:person@example.com", "//person@example.com",
        "https://person@example.com", "http://", "prefix: person@example.com",
        "bad scheme: person@example.com", "a@b..co", "a@b.co\n", "a!b@example.com",
        FixtureDomain.strings[3] + " person@example.com",
        String(repeating: "x", count: 245) + "@example.com",
        String(repeating: "◌\u{0301}", count: 240) + " a@b.co",
    ]
    let emailCases = emails.enumerated().map { index, email in
        setupEmailExample("email-\(index)", state: ["email": .string(email), "hasPattern": .bool(index % 2 == 0)],
                          events: ["appear": [], "primary": [], "submit": ["email"], "close": []])
    }
    let offline = setupEmailExample("validation-unavailable", state: ["email": "person@example.com"],
                                    events: ["primary": []], validationAvailable: false)
    let sendStatuses = ["sent", "limitExceeded", "timeout", "invalidEmail", "emailNotAllowed", "cancelled", "unexpected"]
    let sendCases = sendStatuses.map { status in
        setupEmailExample("send-\(status)", state: ["email": "person@example.com"], events: ["primary": []], sendStatus: status)
    }
    let verifyStatuses = ["verified", "invalidCode", "codeExpired", "limitExceeded", "timeout", "invalidEmailToken", "emailNotAllowed", "cancelled", "unexpected"]
    let verifyCases = verifyStatuses.map { status in
        setupEmailExample("verify-\(status)",
                          state: ["stage": "code", "sentEmail": .string(FixtureDomain.strings[3] + String(repeating: "long", count: 40) + "@example.com")],
                          events: ["appear": [], "codeInput": [.record(["kind": "submit"])], "primary": [], "close": []],
                          verifyStatus: status)
    }
    return emailCases + [offline] + sendCases + verifyCases
}

private func setupEmailExample(
    _ name: String, state: [String: Value], events: [String: [Value]],
    sendStatus: String? = nil, verifyStatus: String? = nil, validationAvailable: Bool = true
) -> ScreenExample {
    ScreenExample(name: name, state: state, events: events,
                  presentationFunctions: ["loginEmail.isValid", "loginEmail.hasURLHostOrScheme"],
                  observedSlots: ["stage", "button", "titleKey", "error", "activeSend", "activeVerify", "sentEmail", "codeLength"],
                  makeLibrary: { _ in
        let library = emailValidationFixture()
        if !validationAvailable {
            library.implement("loginEmail.isValid") { _ in .null }
            if library.function("loginEmail.hasURLHostOrScheme") != nil {
                library.implement("loginEmail.hasURLHostOrScheme") { _ in .null }
            }
        }
        library.implementSource("loginEmail.sendCode") { args, _, update in
            let attempt = args[0]
            guard let sendStatus, (attempt.asInt ?? 0) > 0 else { return {} }
            update(.record(["attempt": attempt, "status": .string(sendStatus), "email": args[1], "length": 5]))
            return {}
        }
        library.implementSource("loginEmail.verifyCode") { args, _, update in
            let attempt = args[0]
            guard let verifyStatus, (attempt.asInt ?? 0) > 0 else { return {} }
            update(.record(["attempt": attempt, "status": .string(verifyStatus)]))
            return {}
        }
        return library
    })
}
