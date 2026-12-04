def section(text, start, *ends):
    offset = text.index(start)
    return text[offset:min(text.index(end, offset) for end in ends if end in text[offset:])]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    library, bridge, model, state, cold, in_app = [source / file for file in files]
    session_template = (source / cold.name).read_text()
    app_template = in_app.read_text()
    path = destination / "ColdStartLockPresenter.swift"
    path.write_text(
        "import AppKit\nimport LoomCore\nimport LoomTelegram\n\n"
        "enum ColdStartLockLoomLibrary {\n"
        + section(library.read_text(), "    static func appearance(_ theme:", "\n}\n")
        + "\n}\n"
        + "final class StartupFixture: LockFixture {\n"
        + section(session_template, "    let lockModel =", "    var windowProvider")
        + """
    let deviceKeyRecovery = RecoveryFixture()
    var passcode: FixturePasscodeState = .set
    var loggedState: ColdStartLockState?
    var pendingErase: (() -> Void)?
    var unlocked = false
    var retry: () -> AppEncryptionStatus = { .ok }
    var effect: (String) -> Void = { _ in }
    func focus() { lockModel.focusInput() }
    func quit() { effect("quit") }
    func presentReset() { effect("reset") }
    func performRetry() { effect("retry") }
    func dismissResetConfirmation() {}
    func performVerification(_ retry: () -> AppEncryptionStatus, submittedPasscode: Bool) {}
    func applyFixture(_ status: AppEncryptionStatus) { apply(status) }
"""
        + section(session_template, "    private func apply(", "    private func recheckBeforeErase(", "    private func performVerification(")
        + "}\n"
        + "final class AppLockFixture: LockFixture {\n"
        + section(app_template, "    let lockModel =", "    var windowProvider")
        + """
    let deviceKeyRecovery = RecoveryFixture()
    let passcodeCheckGeneration: UInt64 = 0
    var effect: (String) -> Void = { _ in }
    func checkDeviceKey(retrying: Bool, _ completion: (AppEncryptionStatus) -> Void) { effect("retry") }
    func applyFixture(_ status: AppEncryptionStatus) { applyDeviceKeyStatus(status, generation: passcodeCheckGeneration) { _ in } }
"""
        + section(app_template, "    private func applyDeviceKeyStatus(", "    private func submitPasscode(", "    private func completePasscodeUnlock(")
        + "}\n"
    )
    state_path = destination / state.name
    state_path.write_text(state.read_text().replace("import BuildConfig\n", "").replace("AppPasscodeState", "FixturePasscodeState"))
    return [path, bridge, model, state_path, source / "Strings+PasscodeUI.swift"]
