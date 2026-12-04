import LoomCore
import LoomTelegram
@testable import TwoStepFixture

func twostepExamples() -> [ScreenExample] {
    let clock = 1_735_689_600
    let emails: [TwoStepVerificationPendingEmail?] = [
        nil, .init(pattern: "", codeLength: nil), .init(pattern: "a", codeLength: 1),
        .init(pattern: FixtureDomain.strings[2], codeLength: 31),
        .init(pattern: FixtureDomain.strings[3], codeLength: 0),
    ]
    var configurations: [TwoStepVerificationConfiguration?] = [nil]
    configurations += emails.map { .notSet(pendingEmail: $0) }
    let times: [Int32?] = [nil, -1, 0, Int32(clock), Int32(clock + 60), .max]
    configurations += times.enumerated().map { i, timestamp in
        .set(hint: FixtureDomain.strings[i % 4], hasRecoveryEmail: i % 2 == 0, pendingEmail: emails[i % emails.count],
             hasSecureValues: i % 2 == 1, pendingResetTimestamp: timestamp)
    }
    var examples = configurations.enumerated().map { i, config in
        let access = TwoStepLoomLibrary.screen(.access(config.map(TwoStepVeriticationAccessConfiguration.init(configuration:))))
        var state = access.state
        state["pwdLength"] = .int(i % 3)
        state["code"] = i % 2 == 0 ? "" : "1"
        let pendingEmail = emails[i % emails.count]
        let settings = TwoStepVerificationSettings(email: FixtureDomain.strings[i % 4], secureSecret: i % 2 == 1 ? true : nil)
        let events: [String: [Value]] = ["appear": [], "done": [], "forgotConfirmed": [], "link": [i % 2 == 0 ? "forgot" : "reset"], "cancelResetConfirmed": [],
            "resetDone": [.record(["result": "waiting", "at": .int(clock + 60)])]]
        return ScreenExample(name: "access-\(i)", state: state, functions: ["time.now": .int(clock)], events: events) { log in
            let libs = LoomLibraries(LoomTelegramLibraries.declarations)
            for name in ["twoStep.configuration", "twoStep.declineReset"] {
                libs.implementAction(name) { args, call in
                    log.effect("accessAnalytics", [.string(access.analytics)])
                    call.send(args[0].text, [TwoStepLoomLibrary.record(config ?? .notSet(pendingEmail: pendingEmail))])
                }
            }
            libs.implementAction("twoStep.check") { args, call in
                call.send(args[0].text, [TwoStepLoomLibrary.checkedReply(settings, pendingEmail)])
            }
            return libs
        }
    }
    for pending in FixtureDomain.booleans {
        examples.append(ScreenExample(name: pending ? "manage-pending" : "manage", state: [
            "mode": "manage", "pending": .bool(pending), "emailSet": .bool(!pending), "hasSecureValues": .bool(pending),
            "pendingPattern": .string(FixtureDomain.strings[3]), "pendingCodeLength": 6,
        ], functions: ["time.now": .int(clock)], events: ["appear": [], "open": ["remove"], "disableConfirmed": []]))
    }
    return examples
}

func twostepEntryExamples() -> [ScreenExample] {
    let results: [UpdateTwoStepVerificationPasswordResult] = [
        .none, .password(password: "", pendingEmail: nil),
        .password(password: "example", pendingEmail: .init(pattern: "", codeLength: nil)),
        .password(password: "example", pendingEmail: .init(pattern: "a", codeLength: 1)),
        .password(password: "example", pendingEmail: .init(pattern: FixtureDomain.strings[3], codeLength: 6)),
    ]
    let stages = ["entry", "reentry", "hint", "email", "code"]
    let modes = ["setup", "change", "setupEmail", "enterCode"]
    return (0..<15).map { i in
        let stage = i < 5 ? stages[i] : (i < 10 ? "email" : "hint")
        let result = results[i % results.count]
        return ScreenExample(name: "\(stage)-\(i)", state: [
            "mode": .string(modes[i % 4]), "stage": .string(stage), "hint": .string(FixtureDomain.strings[i % 4]),
            "pattern": .string(FixtureDomain.strings[(i + 1) % 4]), "value": .string(FixtureDomain.strings[i % 4]),
            "valueLength": .int(i), "codeLength": .int(i), "hasSecureValues": .bool(i % 2 == 0),
        ], events: ["appear": [], "done": [], "save": [], "matched": [.bool(i % 2 == 0)]]) { _ in
            let libs = LoomLibraries(LoomTelegramLibraries.declarations)
            for name in ["twoStep.setPassword", "twoStep.setEmail"] {
                libs.implementAction(name) { args, call in
                    call.send(args[0].text, [TwoStepLoomLibrary.update(result, session: TwoStepSession())])
                }
            }
            return libs
        }
    }
}
