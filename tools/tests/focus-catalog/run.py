from pathlib import Path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[3]
source = (root / "Telegram-Mac/account/FocusCatalogProjection.swift").read_text()
source = "\n".join(line for line in source.splitlines() if not line.startswith("import "))
core = sorted((root / "packages/FocusFilterCore/Sources/FocusFilterCore").glob("*.swift"))

with tempfile.TemporaryDirectory(prefix="focus-catalog-tests-") as directory:
    directory = Path(directory)
    adapter = directory / "CatalogAdapter.swift"
    adapter.write_text("import Foundation\n" + source)
    executable = directory / "FocusCatalogTests"
    subprocess.run([
        "xcrun", "swiftc", "-module-cache-path", str(directory / "ModuleCache"),
        *(str(path) for path in core),
        str(adapter), str(Path(__file__).with_name("FocusCatalogTests.swift")),
        "-o", str(executable),
    ], check=True)
    subprocess.run([str(executable)], check=True)

    signals = root / "submodules/telegram-ios/submodules/SSignalKit/SwiftSignalKit2/Source"
    sources = sorted(signals.glob("*.swift"))
    if not sources:
        raise SystemExit(f"Pinned SwiftSignalKit sources required at {signals}")
    compiler = ["xcrun", "swiftc", "-swift-version", "5", "-module-cache-path", str(directory / "ModuleCache")]
    subprocess.run(compiler + [
        "-emit-library", "-emit-module", "-module-name", "SwiftSignalKit",
        "-emit-module-path", str(directory / "SwiftSignalKit.swiftmodule"),
        "-o", str(directory / "libSwiftSignalKit.dylib"), *(str(path) for path in sources),
    ], check=True)
    # The fixture excludes FocusFilterSession, the only consumer of PlatformMac.
    package_imports = {
        "import FocusFilterCore", "import FocusFilterInfrastructure", "import TelegramContext",
        "import ApiCredentials", "import PlatformMac",
    }

    def test_adapter(source):
        adapter = directory / source.name
        adapter.write_text("\n".join(line for line in source.read_text().split("final class FocusFilterSession {")[0].splitlines() if line not in package_imports))
        return str(adapter)

    coordinator = test_adapter(root / "Telegram-Mac/account/FocusFilterCoordinator.swift")
    observations = test_adapter(root / "packages/FocusFilterCore/Sources/FocusFilterInfrastructure/FocusFilterChangeChannel.swift")
    subprocess.run(compiler + [
        "-emit-library", "-emit-module", "-module-name", "MacExtensionServices",
        "-emit-module-path", str(directory / "MacExtensionServices.swiftmodule"),
        "-o", str(directory / "libMacExtensionServices.dylib"),
        str(root / "packages/PlatformMac/Sources/MacExtensionServices/MacExtensionServices.swift"),
    ], check=True)
    executable = directory / "FocusCatalogCoordinatorTests"
    subprocess.run(compiler + [
        "-parse-as-library", "-I", str(directory), "-L", str(directory), "-lSwiftSignalKit", "-lMacExtensionServices", "-Xlinker", "-rpath",
        "-Xlinker", str(directory), *(str(path) for path in core), coordinator, observations,
        str(Path(__file__).with_name("FocusCatalogCoordinatorTests.swift")), "-o", str(executable),
    ], check=True)
    subprocess.run([str(executable)], check=True)
