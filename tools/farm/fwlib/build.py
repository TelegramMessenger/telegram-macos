"""Builds, tests and the running app: today's tools with the slot's folders and the same flags every time."""
import html
import json
import os
import re
import shutil
import signal
import subprocess
import time
import uuid
from pathlib import Path

from .host import CONFIG, Failure, calm, remove, run, say, turn

NO_SANDBOX = ["-IDEPackageSupportDisablePluginExecutionSandbox=YES", "-IDEPackageSupportDisableManifestSandbox=YES"]
SHADERS = ("MetalEngine_MetalEngine", "CallVideoLayer_CallVideoLayer")


def rust_library(slot):
    """The one Rust library of the app, which every program and test that is linked needs. It is there in half a second when nothing changed."""
    run(slot.tree / "rust/app/build.sh", env=dict(os.environ, **slot.environment(), CARGO_BUILD_JOBS=str(CONFIG["jobs"])))


def heavy(slot, command, name, cwd=None, extra=None):
    """One heavy step: waits for its turn, writes out/logs/<name>.log and shows only the errors."""
    logs = slot.out / "logs"
    logs.mkdir(parents=True, exist_ok=True)
    log = logs / f"{name}.log"
    environment = dict(os.environ, **slot.environment(), SWIFT_DETERMINISTIC_HASHING="1", **(extra or {}))
    environment.pop("CODEX_TOOL_CALL_ID", None)
    with turn("build", CONFIG["builds"]) as place, open(log, "w") as handle:
        calm()
        began = time.time()
        code = subprocess.run(["nice", "-n", "5", *(str(c) for c in command)], cwd=cwd or slot.tree, env=environment, stdin=subprocess.DEVNULL, stdout=handle,
                              stderr=subprocess.STDOUT, pass_fds=(place,)).returncode
    say(f"{name}: {'ok' if code == 0 else f'failed ({code})'} in {time.time() - began:.0f} s, {log}")
    if code:
        text = log.read_text(errors="replace").splitlines()
        errors = list(dict.fromkeys(line for line in text if re.search(r"\berror: |: fatal error|BUILD FAILED|FAILED TO", line)))
        print("\n".join(line[:400] for line in (errors[:40] or text[-30:])))
        raise SystemExit(code)
    return log


def xcodebuild(slot, scheme, action, name, *extra):
    rust_library(slot)
    return heavy(slot, ["xcodebuild", "-workspace", "Telegram-Mac.xcworkspace", "-scheme", scheme, "-configuration", "Debug", "-destination",
                        "platform=macOS,arch=arm64", "-derivedDataPath", slot.dd, "-jobs", CONFIG["jobs"], "-skipPackagePluginValidation",
                        "-skipMacroValidation", "-disableAutomaticPackageResolution", *NO_SANDBOX, "MACOSX_DEPLOYMENT_TARGET=12.0", "SWIFTC_DISABLE_SANDBOX=YES",
                        "CODE_SIGNING_ALLOWED=NO", "COMPILER_INDEX_STORE_ENABLE=NO", *extra, action], name)


def shaders(folder):
    """Xcode can leave these two bundles without compiled shaders, and the app then stops at launch."""
    for name in SHADERS:
        for resources in folder.glob(f"**/{name}.bundle/Contents/Resources"):
            sources = sorted(resources.glob("*.metal"))
            if sources and not (resources / "default.metallib").exists():
                run("xcrun", "-sdk", "macosx", "metal", "-std=metal3.2", "-mmacosx-version-min=12.0", "-o", resources / "default.metallib", *sources)


def app(slot):
    xcodebuild(slot, "Telegram", "build", "app")
    built = slot.dd / "Build/Products/Debug/Telegram.app"
    shaders(built / "Contents/Resources")
    print(built)


def package_folder(slot, name):
    for folder in (slot.tree / "packages" / name, slot.tree / name):
        if (folder / "Package.swift").exists():
            return folder
    raise Failure(f"no package {name}")


def package(slot, name):
    folder = package_folder(slot, name)
    rust_library(slot)
    heavy(slot, ["swift", "build", "--package-path", folder, "--scratch-path", slot.spm / folder.name, "-j", CONFIG["jobs"]], f"package-{folder.name}")


def loom(slot):
    heavy(slot, ["tools/loom/loom", "check"], "loom")


def rust(slot, folder):
    place = slot.tree / folder
    if not (place / "Cargo.toml").exists():
        raise Failure(f"no Cargo.toml in {folder}")
    heavy(slot, ["cargo", "build", "--release", "-j", CONFIG["jobs"]], "rust", cwd=place, extra={"CARGO_TARGET_DIR": str(slot.spm / "rust")})


def test(slot, name, only=None):
    """Loom and packages with their own `swift test` run there; the others need Xcode's build of the shared frameworks."""
    folder = package_folder(slot, name)
    if folder.name == "Loom":
        heavy(slot, ["tools/tgtest", "--package", folder, *([only] if only else [])], "test-Loom")
        return
    targets = sorted(p.name for p in (folder / "Tests").iterdir() if p.is_dir() and any(p.glob("**/*.swift")))
    wanted = [t for t in targets if only and only.split("/")[0].split(".")[0] == t] or targets
    names = only.split(".", 1)[-1] if only and only.split(".")[0] in targets and "." in only else (None if only in targets else only)
    schemes = slot.tree / "Telegram-Mac.xcworkspace/xcshareddata/xcschemes"
    failed = []
    ran = 0
    for target in wanted:
        if names and len(wanted) > 1 and not any(re.search(rf"\b(class|struct)\s+{re.escape(names.split('/')[0])}\b", f.read_text(errors="replace"))
                                                 for f in (folder / "Tests" / target).glob("**/*.swift")):
            continue
        ran += 1
        scheme = f"Fw{target}-{uuid.uuid4().hex[:6]}"
        file = schemes / f"{scheme}.xcscheme"
        file.write_text(scheme_text(folder.name, target))
        try:
            xcodebuild(slot, scheme, "build-for-testing", f"test-build-{target}")
        finally:
            remove(file)
        failed += xctest(slot, target, names)
    if not ran:
        raise Failure(f"no test target matched {only!r} in {folder.name}" if only else f"no test targets found in {folder.name}")
    if failed:
        raise SystemExit(1)


def scheme_text(package_name, target):
    safe_package = html.escape(package_name, quote=True)
    safe_target = html.escape(target, quote=True)
    reference = (f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{safe_target}" BuildableName="{safe_target}" '
                 f'BlueprintName="{safe_target}" ReferencedContainer="container:packages/{safe_package}"/>')
    return ('<?xml version="1.0" encoding="UTF-8"?>\n<Scheme LastUpgradeVersion="2700" version="1.7"><BuildAction parallelizeBuildables="YES" '
            'buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" '
            f'buildForArchiving="NO" buildForAnalyzing="NO">{reference}</BuildActionEntry></BuildActionEntries></BuildAction><TestAction '
            f'buildConfiguration="Debug" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{reference}</TestableReference>'
            '</Testables></TestAction></Scheme>\n')


def xctest(slot, target, names):
    """Runs the built bundle directly: xcodebuild can't reach its test runner from an agent's shell."""
    products = slot.dd / "Build/Products/Debug"
    log = slot.out / "logs" / f"test-{target}.log"
    environment = dict(os.environ, **slot.environment(), DYLD_FRAMEWORK_PATH=f"{products}/PackageFrameworks:{products}", DYLD_LIBRARY_PATH=str(products),
                       PACKAGE_RESOURCE_BUNDLE_PATH=str(products), CFFIXED_USER_HOME=str(home(slot, "tests")))
    chosen = ["-XCTest", f"{target}.{names}"] if names else []
    bundle = products / f"{target}.xctest"
    shaders(bundle)
    runner = run("xcrun", "--find", "xctest").stdout.strip()
    with open(log, "w") as handle:
        code = subprocess.run([runner, *chosen, str(bundle)], cwd=products, env=environment, stdin=subprocess.DEVNULL, stdout=handle, stderr=subprocess.STDOUT).returncode
    text = log.read_text(errors="replace")
    counts = [int(n) for n in re.findall(r"Executed (\d+) tests?", text)] + [int(n) for n in re.findall(r"Test run with (\d+) tests?", text)]
    ran = max(counts, default=0)
    problems = [line[:400] for line in text.splitlines() if re.search(r"error: |✘|Fatal error", line)]
    say(f"{target}: {ran} tests, {'ok' if code == 0 and ran else 'FAILED'}, {log}")
    if code or not ran:
        print("\n".join(problems[:40]) or text[-1500:])
        return [target]
    return []


def home(slot, name):
    folder = slot.out / "home" / name
    for part in ("Library/Preferences", "Library/Application Support", "Library/Caches"):
        (folder / part).mkdir(parents=True, exist_ok=True)
    return folder


def run_app(slot, arguments):
    """A copy of the built app with a home of its own in `out`, so profile, settings and logs go with the slot's end."""
    stop_app(slot)
    built, copy = slot.dd / "Build/Products/Debug/Telegram.app", slot.out / "Telegram.app"
    if not built.exists():
        raise Failure("no built app: run `fw build app` first")
    remove(copy)
    run("cp", "-c", "-R", "-p", built, copy)
    shaders(copy / "Contents/Resources")
    sign(slot, copy)
    seed = slot.out / "seed"
    seed.mkdir(exist_ok=True)
    environment = dict(os.environ, **slot.environment(), CFFIXED_USER_HOME=str(home(slot, "app")), TG_ISOLATED_PROFILE=slot.profile,
                       TG_OFFLINE_SEED=str(seed))
    log = open(slot.out / "app.log", "w")
    started = subprocess.Popen([str(copy / "Contents/MacOS/Telegram"), "-DevInspectorEnabled", "YES", "-DevInspectorAllowInput", "YES",
                                "-ApplePersistenceIgnoreState", "YES", *arguments], env=environment, stdin=subprocess.DEVNULL, stdout=log,
                               stderr=subprocess.STDOUT, start_new_session=True, cwd=slot.out)
    (slot.out / "app.pid").write_text(str(started.pid))
    limit = time.time() + 60
    while time.time() < limit:
        if started.poll() is not None:
            raise Failure(f"the app ended with {started.returncode}: {(slot.out / 'app.log').read_text(errors='replace')[-800:]}")
        if tgdev(slot, "ping", check=False).returncode == 0:
            say(f"the app runs as process {started.pid}, profile {slot.profile}; `fw app dev <tgdev command>` drives it")
            return
        time.sleep(0.5)
    raise Failure(f"the app doesn't answer after 60 s, see {slot.out}/app.log")


def sign(slot, copy):
    """The copy must load its own frameworks, and its helpers exit without their sandbox entitlement."""
    for file in [copy / "Contents/MacOS/Telegram", *copy.glob("Contents/MacOS/*.dylib"), *copy.glob("Contents/XPCServices/*/Contents/MacOS/*")]:
        listing = run("otool", "-l", file, check=False).stdout
        for path in dict.fromkeys(re.findall(r"cmd LC_RPATH\n.*\n\s+path (\S+)", listing)):
            if "/Build/Products/" in path:
                run("install_name_tool", "-delete_rpath", path, file, check=False)
    for binary in [*copy.glob("Contents/Frameworks/*"), *copy.glob("Contents/MacOS/*.dylib")]:
        run("codesign", "--force", "-s", "-", binary)
    for helper in copy.glob("Contents/XPCServices/*.xpc"):
        entitlements = slot.tree / "Telegram-Mac" / helper.stem / f"{helper.stem}.entitlements"
        run("codesign", "--force", "-s", "-", *(["--entitlements", entitlements] if entitlements.exists() else []), helper)
    for extension in copy.glob("Contents/PlugIns/*.appex"):
        run("codesign", "--force", "-s", "-", extension)
    run("codesign", "--force", "-s", "-", copy)


def tgdev(slot, *arguments, check=True):
    environment = dict(os.environ, **slot.environment(), TG_ISOLATED_PROFILE=slot.profile)
    name = f"Library/Application Support/Telegram Desktop Dev/inspector-{slot.profile}.json"
    environment["TGDEV_INFO"] = str(home(slot, "app") / name)
    return run("/usr/bin/python3", slot.tree / "tools/tgdev/tgdev", *arguments, env=environment, check=check, timeout=90)


def stop_app(slot):
    file = slot.out / "app.pid"
    if not file.exists():
        return
    pid = int(file.read_text())
    if str(slot.out) in run("ps", "-o", "command=", "-p", pid, check=False).stdout:
        for step in (signal.SIGTERM, signal.SIGKILL):
            try:
                os.kill(pid, step)
                for _ in range(50):
                    os.kill(pid, 0)
                    time.sleep(0.1)
            except ProcessLookupError:
                break
    remove(file)


def shot(slot, target):
    windows = json.loads(tgdev(slot, "--json", "windows").stdout)["windows"]
    if not windows:
        raise Failure("the app has no window")
    window = max(windows, key=lambda w: w["frame"][2] * w["frame"][3])
    target = Path(target) if target else slot.out / f"shot-{time.strftime('%H%M%S')}.png"
    tgdev(slot, "shot", "--window", str(window["id"]), "-o", str(target))
    print(target)
