utils = "packages/TelegramUtils/Sources/TelegramUtils"
extra_paths = [f"{utils}/TimeFormatting.swift", f"{utils}/Strings+TelegramUtils.swift",
               "packages/SettingsUI/Sources/SettingsUI/MessagesPrivacyLoomLibrary.swift"]


def between(source, first, last):
    start = source.index(first)
    return source[start:source.index(last, start)]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    swift = (source / files[0]).read_text()
    timer = (repo / utils / "TimeFormatting.swift").read_text()
    strings = (repo / utils / "Strings+TelegramUtils.swift").read_text()
    helpers = between(swift, "func countForSelectivePeers(", "public func removeUntilPrivacyAndSecurity(")
    helpers += between(timer, "public enum TimeIntervalUnit:", "public func timerText(").replace("L.timer", "TimerStrings.timer")
    helpers += "enum TimerStrings {\n" + between(strings, "    enum timer {", "\n    }") + "\n    }\n}\n"
    if "MessagesPrivacyLoomLibrary.selection" in swift:
        messages = (source / "MessagesPrivacyLoomLibrary.swift").read_text()
        helpers += "enum MessagesPrivacyLoomLibrary {\n" + between(messages, "    static func selection(", "    private static func applying(") + "}\n"
    store = between(swift, "    private struct Timeouts:", "\n    let privacySettings")
    store += between(swift, "    func initialRecord()", "\n    var state:")
    store += """
    func sample(live: Bool, timeouts: Timeouts, content: ContentSettingsConfiguration?, webSessions: Bool,
                recentPeers: RecentPeers, hasPasscode: Bool, blocked: Int?, passkeys: [TelegramPasskey]?,
                secretPreview: Bool?, sensitive: Bool?) -> Value {
        if !live { return initialRecord() }
        let privacy = initialSettings
        let twoStep = twoStepCurrent
        let loginEmail = loginEmailCurrent
"""
    state = between(swift, "    var state: Signal<Value, NoError>", "    private static func record(")
    store += between(state, "\n", "        let webSessions:").split(" |> map(Optional.init))\n", 1)[1]
    store += next(line for line in state.splitlines() if "return PrivacySecurityStore.record(" in line) + "\n    }\n"
    store += between(swift, "    private static func record(", "    func refreshTwoStep()")
    result = "import Foundation\nimport Localization\nimport LoomCore\n" + helpers
    for name, app_store in [("Store", False), ("AppStore", True)]:
        result += "struct " + name + " {\n"
        result += """
    var context: FixtureContext
    var initialSettings: AccountPrivacySettings?
    var twoStepCurrent: TwoStepVeriticationAccessConfiguration?
    var loginEmailCurrent: String?
"""
        body = store.replace("private struct Timeouts", "struct Timeouts").replace("PrivacySecurityStore.", "Self.")
        result += body.replace("#if !APP_STORE", "#if " + str(not app_store).lower()).replace("#if APP_STORE", "#if " + str(app_store).lower())
        result += "}\n"
    path = destination / "PrivacySecurityPresenter.swift"
    path.write_text(result)
    return [path, source / "Strings+SettingsUI.swift"]
