"""Run the Focus catalog lock transitions with Swift on macOS or Linux."""

import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[3]
LOCK = ROOT / "packages/AppWiring/Sources/AppWiring/AppLock.swift"
STATE = ROOT / "packages/TelegramContext/Sources/TelegramContext/SharedAccountContextProtocol.swift"
MANAGER = ROOT / "Telegram-Mac/account/SharedNotificationManager.swift"
WORKSPACE = ROOT / "packages/PlatformMac/Sources/PlatformMac/MacWorkspace.swift"


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    for index in range(opening + 1, len(source)):
        depth += (source[index] == "{") - (source[index] == "}")
        if depth == 0:
            return source[start:index + 1]
    raise ValueError(f"Unclosed Swift declaration: {marker}")


def harness(lock, state, manager, workspace):
    # Compile the actual UI-independent parts of the lock and the catalog callbacks.
    # The fixture controls when the account transaction and passcode UI finish.
    request = declaration(lock, "public func lock()")
    startup = declaration(lock, "public func start(")
    resolution = startup.index("isResolved = true")
    fragments = {
        "STATE": declaration(state, "public struct AppLockState:"),
        "CONSOLE": declaration(workspace, "static func isActiveConsoleSession("),
        "HOST": declaration(lock, "public struct Host {"),
        "UPDATE": declaration(lock, "func update(_ change:"),
        "LEAVE": declaration(lock, "func leave(_ absence:"),
        "RETURN": declaration(lock, "func comeBack(from absence:"),
        "REQUEST": request[request.index("guard "):request.index("let check =")],
        "NO_PASSCODE": declaration(request, "if !shouldLock"),
        "RESOLVE": startup[resolution:startup.index("}))", resolution)],
        "CALLBACKS": manager[manager.index("host.checkingLock ="):manager.index("lock.start(host)")],
        "PUBLISH": declaration(manager, "func publishCatalogAccess()"),
    }
    source = Path(__file__).with_name("FocusLockStateTests.swift").read_text()
    for name, code in fragments.items():
        token = "// INSERT_" + name
        if source.count(token) != 1:
            raise ValueError(f"Missing or duplicated fixture marker: {token}")
        source = source.replace(token, code)
    return source


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swiftc", default=shutil.which("swiftc"))
    args = parser.parse_args()
    if not args.swiftc:
        parser.error("swiftc is required")
    with tempfile.TemporaryDirectory(prefix="focus-lock-state-") as directory:
        path = Path(directory)
        source = path / "main.swift"
        source.write_text(harness(LOCK.read_text(), STATE.read_text(), MANAGER.read_text(), WORKSPACE.read_text()))
        binary = path / "focus-lock-state"
        subprocess.run([args.swiftc, "-swift-version", "5", str(source), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    main()
