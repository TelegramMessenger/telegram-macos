import argparse
import os
from pathlib import Path
import plistlib
import re
import subprocess


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
BASELINE = "26d71f5c616310db003d87b8ee555fa431c4fd0f"
SPARKLE2_COMMIT = "29f66d76d6ee73a33f61c9012717afa926b3cd4a"
UPDATER = "Telegram-Mac/updater/AppUpdateViewController.swift"


def declaration(source, pattern):
    lines = source.splitlines()
    starts = [index for index, line in enumerate(lines) if re.match(pattern, line)]
    if len(starts) != 1:
        raise ValueError(f"{pattern}: expected one declaration, found {len(starts)}")
    start = starts[0]
    depth = 0
    opened = False
    for index in range(start, len(lines)):
        line = re.sub(r'"(\\.|[^"\\])*"', '""', lines[index])
        depth += line.count("{") - line.count("}")
        opened = opened or "{" in line
        if opened and depth == 0:
            return "\n".join(lines[start:index + 1])
    raise ValueError(f"{pattern}: unterminated declaration")


def extract(source, lab_source=None):
    blocks = [
        r"^final class TelegramUpdater ", r"^enum UpdateArchitecture \{",
        r"^@objc private protocol SparkleUpdateValidation", r"^enum UpdateArchive \{",
        r"^private final class ArchitectureAppcast", r"^enum AppUpdateLoadingState",
        r"^var appUpdateStateSignal", r"^private let updateState:", r"^private var driver:",
        r"^struct AppUpdateState ", r"^private class ExternalUpdateDriver ",
        r"^func updateAppIfNeeded\(", r"^private func promoteStagedUpdate",
        r"^private func removeUnusedUpdateDownloads", r"^private func dropStagedUpdate",
        r"^private func cancelStagedUpdate", r"^private extension AppUpdateLoadingState",
        r"^enum UpdateArchitectureLab",
    ]
    modern = "SPUUpdater(hostBundle:" in source
    if modern:
        blocks = [pattern for pattern in blocks if pattern not in (r"^@objc private protocol SparkleUpdateValidation", r"^private final class ArchitectureAppcast")]
        blocks = [r"^private class ExternalUpdateDriver:" if pattern == r"^private class ExternalUpdateDriver " else pattern for pattern in blocks]
        blocks += [r"^final class UpdateHost ", r"^extension SUAppcastItem", r"^@objc private protocol UpdateAppcastFactory", r"^enum UpdateAppcast "]
    pieces = [declaration(source, pattern) for pattern in blocks]
    if lab_source is not None:
        lab = declaration(lab_source, r"^enum UpdateArchitectureLab")
        if not modern:
            lab = lab.replace("if !updateAppIfNeeded(completion: { exit(0) }) { exit(0) }", "updateAppIfNeeded(); exit(0)")
            lab = lab.replace('        report("adapter production")\n', '        report("adapter baseline")\n')
            lab = lab.replace("UpdateHost(bundle: hostBundle)", "SUHost(bundle: hostBundle)")
            lab = lab.replace("let labDriver = channelDriverFactory.flatMap({ $0(updater) }) ?? ExternalUpdateDriver(updater: updater)", "let labDriver = (channelDriverFactory.flatMap({ $0(updater) }) ?? ExternalUpdateDriver(updater: updater))!")
            lab = lab.replace("let staged = ExternalUpdateDriver(updater: updater)", "let staged = ExternalUpdateDriver(updater: updater)!")
        if "enum SignedUpdateFeed {" not in source:
            lab = "\n".join(line for line in lab.splitlines() if "SignedUpdateFeed.labPublicKey" not in line)
        pieces[blocks.index(r"^enum UpdateArchitectureLab")] = lab
    imports = "import Cocoa\nimport Sparkle\nimport CommonCrypto\n"
    if "enum SignedUpdateFeed {" in source:
        imports += "import CryptoKit\n"
        pieces.extend(declaration(source, pattern) for pattern in [r"^enum SignedUpdateFeed \{", r"^func plainUpdateText\("])
    if "private final class UpdateFeedDownload:" in source:
        pieces.append(declaration(source, r"^private final class UpdateFeedDownload:"))
    for pattern in [r"^private let initialState ", r"^private let statePromise", r"^private let stateValue ", r"^private let updater = ", r"^private let currentDriver ", r"^private var stagedDriver", r"^private var stagedStartedAt"]:
        matches = re.findall(pattern + r".*$", source, re.MULTILINE)
        if len(matches) != 1:
            raise ValueError(f"{pattern}: expected one declaration, found {len(matches)}")
        pieces.append(matches[0])
    return imports + "\n" + "\n\n".join(pieces).replace("private static func bundleProblem", "static func bundleProblem") + "\n"


def framework_version(framework):
    return plistlib.loads((framework / "Resources/Info.plist").read_bytes()).get("CFBundleShortVersionString")


def framework_path(explicit=None, version=None):
    version = version or ("2.10.1" if "SPUUpdater(hostBundle:" in (ROOT / UPDATER).read_text() else "1.21.0")
    explicit = explicit or os.environ.get("SPARKLE2_FRAMEWORK" if version == "2.10.1" else "SPARKLE1_FRAMEWORK")
    candidates = [Path(explicit)] if explicit else list((Path.home() / "Library/Developer/Xcode/DerivedData").glob("*/Build/Products/Debug/Sparkle.framework"))
    for candidate in candidates:
        info = candidate / "Resources/Info.plist"
        header = "SUBasicUpdateDriver.h" if version == "1.21.0" else "SPUUpdater.h"
        if info.exists() and framework_version(candidate) == version and (candidate / "Headers" / header).exists():
            return candidate.resolve()
    variable = "SPARKLE1_FRAMEWORK" if version == "1.21.0" else "SPARKLE2_FRAMEWORK"
    raise ValueError(f"Sparkle {version} framework not found; set {variable} to a framework built from the matching Telegram fork")


def framework_only_project(project):
    objects = project["objects"]
    pending = [key for key, value in objects.items() if value.get("isa") == "PBXNativeTarget" and value.get("name") == "Sparkle"]
    if len(pending) != 1:
        raise ValueError("Expected one Sparkle framework target")
    visited = set()
    while pending:
        key = pending.pop()
        if key in visited:
            continue
        visited.add(key)
        target = objects[key]
        if target.get("packageProductDependencies"):
            raise ValueError(f"Framework dependency {target['name']} requires a package; cannot remove it")
        for dependency in target.get("dependencies", []):
            entry = objects[dependency]
            destination = entry.get("target") or objects.get(entry.get("targetProxy"), {}).get("remoteGlobalIDString")
            if destination not in objects:
                raise ValueError(f"Unknown framework target dependency: {dependency}")
            pending.append(destination)
    removed = {key for key, value in objects.items() if value.get("isa") in ("XCRemoteSwiftPackageReference", "XCLocalSwiftPackageReference", "XCSwiftPackageProductDependency") or value.get("productRef")}
    for key in removed:
        del objects[key]
    for value in objects.values():
        for field in ("packageReferences", "packageProductDependencies", "files"):
            if field in value:
                value[field] = [key for key in value[field] if key not in removed]


def prepare_framework_project(path):
    project = plistlib.loads(subprocess.run(["plutil", "-convert", "xml1", "-o", "-", str(path)], check=True, capture_output=True).stdout)
    framework_only_project(project)
    path.write_bytes(plistlib.dumps(project))


def build_sparkle2(output):
    output.mkdir(parents=True, exist_ok=True)
    project = ROOT / "core-xprojects/Sparkle2/Sparkle.xcodeproj"
    environment = dict(os.environ, CFFIXED_USER_HOME=str(output / "home"), CLANG_MODULE_CACHE_PATH=str(output / "modules"), SWIFTPM_MODULECACHE_OVERRIDE=str(output / "modules"))
    (output / "home").mkdir()
    with (output / "build.log").open("wb") as log:
        result = subprocess.run(["xcodebuild", "-project", str(project), "-scheme", "Sparkle", "-configuration", "Release", "-derivedDataPath", str(output / "derived"), "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY=", "ONLY_ACTIVE_ARCH=NO", "MACOSX_DEPLOYMENT_TARGET=12.0", "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG", "TELEGRAM_UPDATE_LAB=1"], env=environment, stdout=log, stderr=subprocess.STDOUT)
    if result.returncode:
        raise ValueError(f"Sparkle 2.10.1 framework build failed; see {output / 'build.log'}")
    return framework_path(output / "derived/Build/Products/Release/Sparkle.framework", version="2.10.1")


def channel_fixture(source):
    if "SPUUpdater(hostBundle:" in source:
        return declaration(source, r"^private final class InternalUpdateDriver:") + "\n" + (HERE / "ChannelFixture.swift").read_text()
    return declaration(source, r"^private final class InternalUpdaterDownloader ") + "\n" + declaration(source, r"^private final class InternalUpdateDriver ") + "\n" + (HERE / "ChannelFixture.swift").read_text()


def build(output, framework, baseline=False):
    source = subprocess.run(["git", "show", f"{BASELINE}:{UPDATER}"], cwd=ROOT, check=True, capture_output=True, text=True).stdout if baseline else (ROOT / UPDATER).read_text()
    required = "1.21.0" if "SUBasicUpdateDriver" in source else "2.10.1"
    if framework_version(framework) != required:
        raise ValueError(f"This updater source requires Sparkle {required}; supplied {framework}")
    output.mkdir(parents=True, exist_ok=True)
    extracted = output / "Extracted.swift"
    extracted.write_text(extract(source, (ROOT / UPDATER).read_text() if baseline else None))
    main = output / "main.swift"
    main_source = (HERE / "main.swift").read_text()
    if baseline:
        main_source = main_source.replace("UpdateHost(bundle:", "SUHost(bundle:")
    main.write_text(extracted.read_text() + "\n" + channel_fixture(source) + "\n" + main_source)
    binary = output / "UpdaterHarness"
    subprocess.run(["xcrun", "swiftc", "-D", "DEBUG", "-O", "-module-cache-path", str(output / "modules"), "-F", str(framework.parent), "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", str(framework.parent), str(HERE / "Stubs.swift"), str(main), "-o", str(binary)], check=True)
    helper = output / "Contents/Helpers/TelegramUpdateDelta"
    helper.parent.mkdir(parents=True, exist_ok=True)
    helper_source = output / "delta.c"
    helper_source.write_text(subprocess.run(["git", "show", f"{BASELINE}:Telegram-Mac/TelegramUpdateDelta/main.c"], cwd=ROOT, check=True, capture_output=True, text=True).stdout if baseline else (ROOT / "Telegram-Mac/TelegramUpdateDelta/main.c").read_text())
    sdk = subprocess.run(["xcrun", "--show-sdk-path"], check=True, capture_output=True, text=True).stdout.strip()
    subprocess.run(["xcrun", "clang", "-O2", "-I", sdk + "/usr/include/libxml2", str(helper_source), "-lbz2", "-lz", "-lxml2", "-framework", "CoreFoundation", "-o", str(helper)], check=True)
    return binary


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--framework")
    parser.add_argument("--baseline", action="store_true")
    arguments = parser.parse_args()
    build(arguments.output.resolve(), framework_path(arguments.framework, version="1.21.0" if arguments.baseline else "2.10.1"), arguments.baseline)
