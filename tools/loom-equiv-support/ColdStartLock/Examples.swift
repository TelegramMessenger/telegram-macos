import ColdStartLockFixture
import LoomCore

func coldStartLockExamples() -> [ScreenExample] {
    func sample(_ name: String, startup: Bool = false, status: AppEncryptionStatus? = nil,
                passcode: FixturePasscodeState = .set, waiting: Bool = false, verifying: Bool = false,
                touchId: Bool = false, bubbly: Bool = false, background: FixtureBackgroundMode = .color,
                sameColors: Bool = false) -> ScreenExample {
        ScreenExample(name: name, events: [
            "lockRejected": [], "lockFocus": [], "lockUnlocked": [], "link": [.string("logout")],
        ], orderedTapTargets: true) { log in
            coldStartLockFixture(startup: startup, status: status, passcode: passcode, waiting: waiting,
                                 verifying: verifying, touchId: touchId, bubbled: bubbly, background: background,
                                 sameColors: sameColors, effect: log.effect)
        }
    }

    let entry = [
        sample("flat-distinct-colors"),
        sample("flat-same-color", sameColors: true),
        sample("plain-same-color", background: .plain, sameColors: true),
        sample("gradient-same-color", bubbly: true, background: .gradient, sameColors: true),
        sample("image-same-color", bubbly: true, background: .background, sameColors: true),
        sample("tiled-same-color", bubbly: true, background: .tiled, sameColors: true),
        sample("tiled-distinct-colors", bubbly: true, background: .tiled),
        sample("verifying-with-touch-id", verifying: true, touchId: true),
        sample("entry-with-touch-id", touchId: true),
    ]
    let appRecovery: [AppEncryptionStatus] = [.deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged]
    let coldRecovery = AppEncryptionStatus.allCases.filter { $0 != .ok }
    return entry + appRecovery.map { sample("app-\($0)", status: $0, touchId: true) }
        + coldRecovery.map { sample("startup-\($0)", startup: true, status: $0, passcode: .unknown) }
        + [
            sample("startup-passcode", startup: true, status: .wrongPasscode),
            sample("startup-waiting", startup: true, status: .deviceKeyUnavailable, waiting: true),
            sample("app-waiting", status: .deviceKeyUnavailable, waiting: true, touchId: true),
        ]
}
