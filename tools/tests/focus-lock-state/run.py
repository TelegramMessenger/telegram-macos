import argparse
import pathlib
import platform
import plistlib
import shutil
import subprocess
import tempfile


ROOT = pathlib.Path(__file__).resolve().parents[3]
SOURCE = ROOT / "Telegram-Mac/account/SharedNotificationManager.swift"
PASSCODE_TRIGGER = ROOT / "packages/PasscodeUI/Sources/PasscodeUI/PasscodeLockTrigger.swift"
AGENT_POLICY = ROOT / "tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent/LocalAgentLockPolicy.swift"


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    index = opening + 1
    while depth:
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
        index += 1
    return source[start:index].replace("private(set) ", "").replace("private ", "")


def harness(source):
    types = [declaration(source, marker) for marker in (
        "struct LockNotificationsData", "private struct PasscodeLockRequest",
        "private func screenLockState("
    )]
    types.append(declaration(PASSCODE_TRIGGER.read_text(), "public final class PasscodeLockDeferral"))
    types.append(AGENT_POLICY.read_text())
    methods = [declaration(source, marker) for marker in (
        "private(set) var _lockedValue:",
        "private func publishCatalogAccess()",
        "private func updateLocked(",
        "private func observeScreenLock(",
        "private func updateCatalogAccounts(active:",
        "private func updateCatalogAccounts(published:",
        "private var localWipeOutcome:",
        "private func updatePasscodeDeferral()",
        "private func agentAccess(for",
        "private func updateAgentAccess()",
        "func deferUntilPasscodeUnlock(",
        "private func beginPasscodeLockRequest()",
        "private func automaticPasscodeLockRequest(",
        "private func isCurrentPasscodeLockRequest(",
        "private func receivePasscodeLockRequest(",
        "private func completePasscodeLockRequest(",
        "private func didCommitLocalWipe()",
    )]
    return "\n".join([
        "import Foundation",
        "#if canImport(CoreGraphics)\nimport CoreGraphics\n#else\nlet kCGSessionOnConsoleKey = \"console\"\nlet kCGSessionLoginDoneKey = \"logged-in\"\n#endif",
        *types,
        """
enum NoError {}
struct Signal<Value, ErrorType> {
    static func single(_ value: Value) -> Self { Self() }
}
final class Promise<Value> {
    func set(_ signal: Signal<Value, NoError>) {}
}
enum PasscodeSession {
    static func setApplicationAvailable(_ available: Bool) {}
}
final class MediaBoxPlaintextLeaseStore {
    static let shared = MediaBoxPlaintextLeaseStore()
    func purgeAll() {}
}
final class ScreenLockValue {
    func set(_ value: Bool) {}
}
final class LockStateHarness {
    let _isLockedValue = ScreenLockValue()
    var lastKnownScreenLock: Bool?
    var activeCatalogAccounts = Set<Int64>()
    var publishedCatalogAccounts: Set<Int64>?
    var hasPasscodeState = false
    var passcodeEnabled: Bool? = true
    var agentScreenLocked = false
    var appliedAgentAccess: LocalAgentAccessLock?
    let passcodeLockDeferral = PasscodeLockDeferral()

    func applyAgentAccess(_ value: LocalAgentAccessLock) { appliedAgentAccess = value }
    let screenLocked = Promise<LockNotificationsData>()
    var didUpdateLocked: ((LockNotificationsData) -> Void)?
    var passcodeLockRequestId = UUID()
    var isPasscodeLockRequestPending = false
    var hasVerifiedUnlock: Bool
    let catalogAccessUpdated: (Bool) -> Void

    init(initialUnlockVerified: Bool, catalogAccessUpdated: @escaping (Bool) -> Void) {
        self.hasVerifiedUnlock = initialUnlockVerified
        self.catalogAccessUpdated = catalogAccessUpdated
        catalogAccessUpdated(false)
        updatePasscodeDeferral()
        publishCatalogAccess()
    }
""",
        *methods,
        "}",
    ])


def verify_lock_windows(swiftc, source, directory):
    template = pathlib.Path(__file__).with_name("LockWindowTests.swift").read_text()
    generated = template.replace(
        "//TODOLOOM(focus-lock-window-policy)",
        declaration(PASSCODE_TRIGGER.read_text(), "public func passcodeLockIsActive("),
    ).replace(
        "//TODOLOOM(focus-lock-window-helper)",
        declaration(source, "func setRootSplitHidden("),
    ).replace(
        "//TODOLOOM(focus-lock-window-presentation)",
        declaration(source, "let lockWindow: (Window) -> Void"),
    )
    tests = directory / "LockWindows.swift"
    tests.write_text(generated)
    executable = directory / "focus-lock-windows"
    subprocess.run([swiftc, str(tests), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)


def verify_sandbox_screen_state(swiftc, source, directory):
    screen_source = directory / "screen.swift"
    adapter = [declaration(source, name) for name in (
        "private func screenLockState(", "private func currentScreenLock()"
    )]
    screen_source.write_text("\n".join([
        "import Cocoa", "import IOKit", *adapter,
        'print(currentScreenLock().map { $0 ? "locked" : "unlocked" } ?? "unknown")',
    ]))
    app = directory / "ScreenProbe.app" / "Contents"
    binary = app / "MacOS" / "ScreenProbe"
    binary.parent.mkdir(parents=True)
    subprocess.run([swiftc, str(screen_source), "-o", str(binary)], check=True)
    identifier = "org.telegram.FocusScreenProbe"
    (app / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleExecutable": binary.name, "CFBundleIdentifier": identifier,
        "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
    }))
    def observe():
        return subprocess.check_output([str(binary)], text=True).strip()

    before = observe()
    entitlements = directory / "screen.entitlements"
    entitlements.write_bytes(plistlib.dumps({"com.apple.security.app-sandbox": True}))
    subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements", str(entitlements), str(app.parent)], check=True)
    after = observe()
    if before == "unlocked" and after != "unlocked":
        raise AssertionError(f"Sandboxed app could not confirm the interactive console was unlocked: {after}")
    if before == "locked" and after == "unlocked":
        raise AssertionError("Sandboxed app reported unlocked while the control observed a locked console")
    print(f"Live screen state: control={before}, sandbox={after}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swiftc", default=shutil.which("swiftc"))
    args = parser.parse_args()
    if not args.swiftc:
        parser.error("swiftc is required")
    with tempfile.TemporaryDirectory(prefix="focus-lock-state-") as directory:
        directory = pathlib.Path(directory)
        production = directory / "LockState.swift"
        production.write_text(harness(SOURCE.read_text()))
        tests = directory / "main.swift"
        tests.write_text(pathlib.Path(__file__).with_name("FocusLockStateTests.swift").read_text())
        executable = directory / "focus-lock-state"
        subprocess.run([args.swiftc, str(production), str(tests), "-o", str(executable)], check=True)
        subprocess.run([str(executable)], check=True)
        verify_lock_windows(args.swiftc, SOURCE.read_text(), directory)
        if platform.system() == "Darwin":
            verify_sandbox_screen_state(args.swiftc, SOURCE.read_text(), directory)


if __name__ == "__main__":
    main()
