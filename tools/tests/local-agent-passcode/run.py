from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = root / "tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent"
tests = root / "tools/agent-harness/Packages/LocalAgent/Tests/LocalAgentTests"
fixture = Path(__file__).with_name("Fixture.swift").read_text()
actions = (source / "LocalAgentActions.swift").read_text()
params = (source / "LocalAgentActionDispatcher+Params.swift").read_text()
engine = (source / "LocalAgentEngineService.swift").read_text()
client = (source / "LocalAgentClient.swift").read_text()
production = "import LockdownMode\n" + (source / "LocalAgentPasscodeGate.swift").read_text()
permissions = (source / "LocalAgentPermissions.swift").read_text()
production += "\nextension LocalAgentPermissions {\n" + permissions[permissions.index("    public static func lockdownCategory("):permissions.index("    public func isLockdownDenied(")] + "}\n"
production += "\nextension LocalAgentPermissions { static let destructiveActions: Set<String> = [\"delete_messages\"] }\n"
production += "\n" + actions[actions.index("public enum LocalAgentActionError"):]
production += "\nextension LocalAgentActionDispatcher {\n" + params[params.index("    func confirmIfNeeded("):params.index("    func handOff(")] + "}\n"
production += engine[engine.index("extension TelegramAgentEnvironment {"):engine.index("    static func details")] + "}\n"
production += client[client.index("public enum LocalAgentError"):client.index("public struct LocalAgentActionRequest")]
production += "\nextension LocalAgentClient {\n" + client[client.index("    public func completeAction("):client.index("    func request(")] + "}\n"
notifications = (root / "Telegram-Mac/account/SharedNotificationManager.swift").read_text()
production += notifications[notifications.index("struct LockNotificationsData"):notifications.index("final class SharedNotificationBindings")]
with tempfile.TemporaryDirectory(prefix="local-agent-passcode-") as directory:
    directory = Path(directory)
    (directory / "Sources").mkdir()
    (directory / "Tests").mkdir()
    (directory / "Package.swift").write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "LocalAgentPasscode", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "__LOCKDOWN__")], targets: [.target(name: "LocalAgent", dependencies: [.product(name: "LockdownMode", package: "LockdownMode")], path: "Sources"), .testTarget(name: "PasscodeTests", dependencies: ["LocalAgent", .product(name: "LockdownMode", package: "LockdownMode")], path: "Tests")])
'''.replace("__LOCKDOWN__", str(root / "packages/LockdownMode")))
    (directory / "Sources/Production.swift").write_text(production)
    (directory / "Sources/Fixture.swift").write_text(fixture)
    (directory / "Tests/LocalAgentPasscodeTests.swift").write_text((tests / "LocalAgentPasscodeTests.swift").read_text())
    (directory / "Tests/BoundaryTests.swift").write_text(Path(__file__).with_name("BoundaryTests.swift").read_text())
    (directory / "Tests/CategoryBoundaryTests.swift").write_text(Path(__file__).with_name("CategoryBoundaryTests.swift").read_text())
    env = dict(os.environ)
    env["CLANG_MODULE_CACHE_PATH"] = str(directory / "ModuleCache")
    env["SWIFTPM_MODULECACHE_OVERRIDE"] = str(directory / "ModuleCache")
    for configuration in ["debug", "release"]:
        result = subprocess.run(["swift", "test", "--package-path", str(directory), "--disable-sandbox", "--build-system", "native", "--jobs", "4", "--configuration", configuration], env=env)
        if result.returncode:
            raise SystemExit(result.returncode)
