from concurrent.futures import ThreadPoolExecutor
import fcntl
import hashlib
import json
import os
from pathlib import Path
import resource
import shutil
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[3]
CACHE = Path(os.getenv("LAB_CACHE", Path.home() / "farm/shared/phone-lab")).resolve()
SRC = CACHE / "src"
HOST = SRC / "packages/TelegramHost"
ANDROID = HOST / "Android"
LAB = SRC / "packages/Loom/Devkit/android/lab"
TARGET = "aarch64-linux-android"
SDK = "swift-6.4.4-RELEASE_android"
PRODUCTS = CACHE / "swift/aarch64-unknown-linux-android28/release"
MEDIA = CACHE / "media/lib"
JOBS = os.environ.get("CARGO_BUILD_JOBS", "8")
ENGINE = CACHE / "engine"


def run(*args, cwd=SRC, **env):
    print("+", *args[:10], "..." if len(args) > 10 else "", flush=True)
    start = time.monotonic()
    subprocess.run(args, check=True, cwd=cwd, env=dict(os.environ, **{k: str(v) for k, v in env.items()}))
    print(f"{Path(args[0]).name} {args[1]} took {time.monotonic() - start:.1f}s", flush=True)


def sources(folder, paths):
    def git(*options):
        return subprocess.check_output(["git", "-C", ROOT / folder, "ls-files", "-z", *options, "--", *paths]).decode().split("\0")[:-1]

    tracked = {}
    for line in git("-s"):
        fields, name = line.split("\t", 1)
        if not fields.startswith("160000"):
            tracked[name] = fields
    for name in git("-m", "-o", "--exclude-standard"):
        path = ROOT / folder / name
        if path.is_symlink():
            mode, content = "120000", os.fsencode(os.readlink(path))
        elif path.is_file():
            mode = "100755" if path.stat().st_mode & 0o111 else "100644"
            content = path.read_bytes()
        else:
            tracked.pop(name, None)
            continue
        blob = subprocess.check_output(["git", "-C", ROOT / folder, "hash-object", "--stdin"], input=content)
        tracked[name] = f"{mode} {blob.decode().strip()} 0"
    return {str(Path(folder) / key): value for key, value in tracked.items()}


PROBES = {
    "packages/TelegramHost/Sources/TelegramAndroid/TelegramAndroid.swift": {
        "let helpers:": "install_media",
        "let panels =": "DesktopFilePanels",
        "Platform.install(": "Platform.install",
        "let program =": "LoomHostProgram.init",
        "let start =": "TelegramStart.init",
        "start.start(": "TelegramStart.start",
        "_ = try program.run(": "LoomHostProgram.run",
    },
    "packages/TelegramHost/Sources/TelegramStart/TelegramStart.swift": {
        "AppHooks.installTexts()": "AppHooks.installTexts",
        "let folder = try StartAccounts.opening": "StartFolder.init",
        "self.folder = folder": "StartFolder.ready",
        "let app = StartApp(": "StartApp.init",
        "self.app = app": "StartApp.ready",
    },
    "packages/TelegramHost/Sources/TelegramStart/StartAccounts.swift": {
        "(key, encryption) = try DatabaseKey.open": "DatabaseKey.open",
        "(url, self.hold, self.share)": "DatabaseKey.ready",
    },
    "packages/TelegramHost/Sources/TelegramStart/StartApp.swift": {
        "shared = StartAccounts.open(": "StartAccounts.open",
        "incomingCalls = IncomingCalls(": "StartAccounts.ready",
        "StartTheme.install(": "StartTheme.install",
        "navigation = LoomNavigationHost(": "LoomNavigationHost.init",
        "libraries = StartLibraries(": "StartLibraries.init",
        "WindowChrome.install()": "WindowChrome.install",
        "screenUpdates.installWithSkins()": "installWithSkins",
        "screenUpdates.launch()": "screenUpdates.launch",
        "installChatListActions()": "installChatListActions",
        "Self.installChat()": "installChat",
        "window.rootController = navigation": "rootController",
        "accounts.start()": "OpenAccounts.start",
        "if let self, let sample, let account": "OfflineAccountSeed.request",
        "session = account.map": "StartContext.init",
        "main = context.map": "MainWindow.init",
        "StartPlugins.activate(": "MainWindow.ready",
        "HiddenChatsCoordinator.shared.leaveAll()": "StartApp.show",
    },
}


def probed(name, source):
    call = "loom_android_log" if name.endswith("TelegramAndroid.swift") else "warn"
    lines = []
    for line in source.splitlines(keepends=True):
        for prefix, label in PROBES[name].items():
            if line.lstrip().startswith(prefix):
                target = "self?.warn" if label == "OfflineAccountSeed.request" else call
                lines.append(line[:line.index(prefix)] + f'{target}("lab.start.{label}")\n')
        lines.append(line)
    return "".join(lines)


def mirror():
    files = sources(".", ["packages", "rust", "tools", "skins", "buildbox", "Resources", "Telegram-Mac",
                          "configurations", "core-xprojects/stamp.py", "Telegram.xcodeproj/project.pbxproj", "third-party", "submodules/BuildConfig"])
    files.update(sources("packages/Loom", ["."]))
    files.update(sources("submodules/tlottie", ["."]))
    for name, value in list(files.items()):
        if not value.startswith("120000"):
            continue
        target = (ROOT / name).resolve()
        if target.is_file() and target.is_relative_to(ROOT / "submodules"):
            files[str(target.relative_to(ROOT))] = hashlib.sha256(target.read_bytes()).hexdigest()
    for name in PROBES:
        files[name] += hashlib.sha256(probed(name, (ROOT / name).read_text()).encode()).hexdigest()
    index = CACHE / "files.json"
    before = json.loads(index.read_bytes()) if index.exists() else {}
    for name in before.keys() - files.keys():
        (SRC / name).unlink(missing_ok=True)
    changed = 0
    for name, version in files.items():
        if before.get(name) == version:
            continue
        source, dest = ROOT / name, SRC / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        if source.is_symlink():
            if not source.resolve().is_relative_to(ROOT):
                raise SystemExit(f"External link in source tree: {name}")
            dest.unlink(missing_ok=True)
            dest.symlink_to(os.readlink(source))
        else:
            if dest.is_symlink():
                dest.unlink()
            if name not in PROBES and dest.is_file() and source.read_bytes() == dest.read_bytes() and source.stat().st_mode == dest.stat().st_mode:
                continue
            if name in PROBES:
                dest.write_text(probed(name, source.read_text()))
            else:
                shutil.copy(source, dest)
        changed += 1
    index.with_suffix(".tmp").write_text(json.dumps(files))
    index.with_suffix(".tmp").replace(index)
    print(f"Mirrored {changed} changes from {len(files)} files", flush=True)
    return files, before


def digest(files, keep):
    return hashlib.sha256(json.dumps(sorted((name, v) for name, v in files.items() if keep(name))).encode()).hexdigest()


def stage(files):
    stamp = CACHE / "engine.inputs"
    version = digest(files, lambda n: n.startswith("tools/engine/")) + subprocess.check_output(
        ["git", "-C", ROOT / "submodules/telegram-ios", "rev-parse", "HEAD"]).decode()
    if stamp.is_file() and stamp.read_text() == version:
        return
    wrapper = CACHE / "bin/swift"
    wrapper.parent.mkdir(exist_ok=True)
    wrapper.write_text('#!/bin/bash\nif [[ "$1" == build ]]; then shift; exec /usr/bin/swift build --disable-sandbox "$@"; fi\nexec /usr/bin/swift "$@"\n')
    wrapper.chmod(0o755)
    run(sys.executable, "-B", "tools/engine/stage.py", ENGINE, "--jobs", JOBS, cwd=ROOT, PATH=f"{wrapper.parent}:{os.environ['PATH']}")
    manifest = ENGINE / "Package.swift"
    manifest.write_text(manifest.read_text().replace(str(ROOT / "packages/PlatformServices"), str(SRC / "packages/PlatformServices")))
    run("cargo", "build", "--target", TARGET, "--release", "--lib", cwd=ENGINE / "native")
    stamp.write_text(version)


def window():
    work = CACHE / "instrument"
    work.mkdir(exist_ok=True)
    run(sys.executable, "-B", LAB / "prepare.py", work, LAB_APP=1)
    run("cargo", "build", "--target", TARGET, "--release", "--lib", "--manifest-path", work / "window/Cargo.toml",
        CARGO_TARGET_DIR=CACHE / "window", LAB_SRC=LAB, CARGO_PROFILE_RELEASE_INCREMENTAL="true", CARGO_PROFILE_RELEASE_CODEGEN_UNITS=64)


def media():
    MEDIA.mkdir(parents=True, exist_ok=True)
    run(os.environ["CC_aarch64_linux_android"], "-std=c11", "-Oz", "-shared", "-fPIC", "-fvisibility=hidden",
        "-Wl,-soname,libMediaContext.so,-z,max-page-size=16384,--no-undefined", ANDROID / "media-context.c", "-o", MEDIA / "libMediaContext.so")
    run("cargo", "rustc", "--target", TARGET, "--release", "--lib", "--manifest-path", ANDROID / "media-native/Cargo.toml",
        "--features", "android-lottie-helper,android-image-helper", "--target-dir", CACHE / "media/target",
        "--", "-C", "link-arg=-Wl,-soname,libtelegram_rust.so", CARGO_PROFILE_RELEASE_INCREMENTAL="true")
    shutil.copy(CACHE / f"media/target/{TARGET}/release/libtelegram_media.so", MEDIA / "libtelegram_rust.so")


def swift_input(name):
    return not name.endswith((".rs", ".md", ".toml", ".lock", ".java", ".wgsl")) and "/Devkit/android/" not in name


def service_version(files):
    graph = PRODUCTS / "description.json"
    if not graph.is_file():
        return None
    dependencies = json.loads(graph.read_bytes()).get("targetDependencyMap", {})
    services = PRODUCTS_TO_BUILD[1:]
    if any(name not in dependencies for name in services):
        return None
    modules = set(services).union(*(dependencies[name] for name in services))
    return digest(files, lambda n: swift_input(n) and (
        not n.endswith(".swift") or n.endswith("Package.swift") or modules.intersection(n.split("/"))))


def recompile(files, before):
    changed = {p for p in files.keys() | before.keys() if swift_input(p) and files.get(p) != before.get(p)}
    if not changed or any(not p.endswith(".swift") or p.endswith("Package.swift") or p not in files or p not in before for p in changed):
        return False
    description = PRODUCTS / "description.json"
    plan = CACHE / "swift/release.yaml"
    if not description.exists() or not plan.exists():
        return False
    graph = json.loads(description.read_bytes())
    paths = {str(SRC / p) for p in changed}
    modules = [(key, spec) for key, spec in graph["swiftCommands"].items()
               if "-aarch64-unknown-linux-android28-release.module" in key and paths.issubset(spec["sources"])]
    if len(modules) != 1:
        return False
    key, spec = modules[0]
    name = spec["moduleName"]
    dependencies = graph["targetDependencyMap"]
    linkers = []
    for product in PRODUCTS_TO_BUILD:
        target = "TelegramAndroid" if product == "Telegram" else product
        if target == name or name in dependencies.get(target, []):
            linkers.append(f"C.{product}-aarch64-unknown-linux-android28-release.dylib")
    if not linkers:
        return False
    commands = {}
    command = None
    for line in plan.read_text().splitlines():
        if line.startswith('  "') and line.endswith('":'):
            command = line[3:-2]
        elif (command == key or command in linkers) and line.startswith("    args: ["):
            commands[command] = json.loads(line.removeprefix("    args: "))
            command = None
    module = Path(spec["moduleOutputPath"])
    if not module.is_file() or len(commands) != 1 + len(linkers) or any(args[0] != shutil.which("swiftc") for args in commands.values()):
        return False
    original = module.read_bytes()
    print(f"Replaying SwiftPM compile for {name}", flush=True)
    run(*(arg for arg in commands[key] if arg != "-parseable-output"), cwd=HOST)
    if module.read_bytes() != original:
        print("Module changed, rebuilding its clients with SwiftPM", flush=True)
        return False
    for linker in linkers:
        run(*commands[linker], cwd=HOST)
    return True


def swift(files, before):
    stamp = CACHE / "swift.inputs"
    engine = (CACHE / "engine.inputs").read_text()
    version = digest(files, swift_input) + engine
    last = stamp.read_text() if stamp.is_file() and all((PRODUCTS / f"lib{name}.so").is_file() for name in PRODUCTS_TO_BUILD) else None
    if last == version:
        return
    stamp.unlink(missing_ok=True)
    if last == digest(before, swift_input) + engine and recompile(files, before):
        if service_key := service_version(files):
            (CACHE / "services.inputs").write_text(service_key)
        stamp.write_text(version)
        return
    sdk = SDK + ".artifactbundle"
    sdks = CACHE / "sdks"
    sdks.mkdir(exist_ok=True)
    if not (sdks / sdk).is_dir():
        run("cp", "-cR", Path.home() / "Library/org.swift.swiftpm/swift-sdks" / sdk, sdks)
        run("bash", sdks / sdk / "swift-android/scripts/setup-android-sdk.sh")
    run("cargo", "rustc", "--manifest-path", "rust/app/Cargo.toml", "--package", "telegram-rust", "--lib", "--crate-type", "cdylib",
        "--offline", "--", "-C", "link-arg=-Wl,-install_name,@rpath/libloom_bridge.dylib", CARGO_TARGET_DIR=CACHE / "host")
    host = CACHE / "host/debug"
    source, bridge = host / "libtelegram_rust.dylib", host / "libloom_bridge.dylib"
    if not bridge.is_file() or source.stat().st_mtime_ns != bridge.stat().st_mtime_ns:
        shutil.copy2(source, bridge)
    plugins = CACHE / "swift/arm64-apple-macosx/release"
    plugins.mkdir(parents=True, exist_ok=True)
    for name in ["loom-screens", "loom-plans"]:
        tool = plugins / name
        if not tool.is_symlink() and not tool.exists():
            tool.symlink_to(name + "-tool")
    services = CACHE / "services.inputs"
    service_key = service_version(files)
    cached = services.is_file() and services.read_text() == service_key
    for product in PRODUCTS_TO_BUILD:
        if product != "Telegram" and cached and (PRODUCTS / f"lib{product}.so").is_file():
            continue
        run("swift", "build", "--package-path", HOST, "--build-system", "native", "--scratch-path", CACHE / "swift",
            "--disable-sandbox", "--swift-sdks-path", sdks, "--swift-sdk", SDK, "--triple", "aarch64-unknown-linux-android28",
            "--toolset", ANDROID / "toolset.json", "-c", "release", "-Xswiftc", "-DSAMPLE_ACCOUNT", "-Xswiftc", "-DTELEGRAM_PHONE_LAB",
            "-j", "16", "--product", product)
    service_key = service_version(files)
    if service_key:
        services.write_text(service_key)
    stamp.write_text(version)


PRODUCTS_TO_BUILD = ["Telegram", "LottieRenderService", "ImageDecodeService"]


def asset_input(name):
    if "/Devkit/android/lab/" in name:
        return name.endswith(".java")
    return name.endswith("Package.swift") or "/Plugins/" in name or "/loom-screens/" in name or not name.endswith(
        (".rs", ".md", ".toml", ".lock", ".swift", ".wgsl"))


def manifest_for_lab(source):
    android = "http://schemas.android.com/apk/res/android"
    ET.register_namespace("android", android)
    manifest = ET.parse(source)
    root = manifest.getroot()
    root.set("package", "org.telegram.loom.lab.b" if os.getenv("LAB_SLOT") == "b" else "org.telegram.loom.lab")
    for entry in list(root):
        if entry.tag.startswith("uses-permission"):
            root.remove(entry)
    activity = root.find("./application/activity[intent-filter]")
    activity.set(f"{{{android}}}name", "org.telegram.loom.lab.LabActivity")
    ET.SubElement(root.find("application"), "activity", {
        f"{{{android}}}name": "org.telegram.loom.lab.LabActivity$Cycle",
        f"{{{android}}}process": ":cycle", f"{{{android}}}exported": "false",
    })
    return manifest


def history(fixtures, folder):
    fixtures.prepare(folder, fixtures.history(1200))


def package(output, files):
    sys.path.insert(0, str(SRC / "tools/stress-chat"))
    import fixtures
    history(fixtures, CACHE / "fixtures")
    manifest = manifest_for_lab(ANDROID / "AndroidManifest.xml")
    manifest.write(CACHE / "AndroidManifest.xml")
    package_name = manifest.getroot().get("package")
    resources = digest(files, asset_input)
    base = CACHE / f"base-{resources}-{package_name}.apk"
    run("bash", ANDROID / "build.sh", TELEGRAM_PHONE_LAB=CACHE, LAB_BASE=base, SKIP_SWIFT=1, PRODUCTS=PRODUCTS,
        CONFIGURATION="release", SCRATCH=CACHE, SWIFT_RUNTIME=CACHE / f"sdks/{SDK}.artifactbundle/swift-android/swift-resources/usr/lib/swift-aarch64/android")
    apk = CACHE / "TelegramAndroid.apk"
    permissions = subprocess.check_output(["aapt2", "dump", "permissions", apk], text=True)
    print(permissions)
    if "uses-permission" in permissions or f"package: {package_name}" not in permissions.splitlines():
        raise SystemExit("Lab manifest refused")
    for old in CACHE.glob("base-*.apk"):
        if old != base and old.name.endswith(f"-{package_name}.apk"):
            old.unlink()
    shutil.copy(apk, output / "lab.apk.tmp")
    (output / "lab.apk.tmp").replace(output / "lab.apk")


def main(output):
    soft, hard = resource.getrlimit(resource.RLIMIT_NOFILE)
    if soft != resource.RLIM_INFINITY and soft < 4096:
        resource.setrlimit(resource.RLIMIT_NOFILE, (4096 if hard == resource.RLIM_INFINITY else min(4096, hard), hard))
    for key in ["TELEGRAM_API_ID", "TELEGRAM_API_HASH", "CARGO_TARGET_DIR", "CARGO_PROFILE_RELEASE_INCREMENTAL", "CARGO_PROFILE_RELEASE_CODEGEN_UNITS"]:
        os.environ.pop(key, None)
    os.environ.update(LOOM_PORTABLE="1", LOOM_HOST_CAPTURE="0", PYTHON=sys.executable,
                      PATH=f"{Path.home()}/Library/Developer/Toolchains/swift-6.4.4-RELEASE.xctoolchain/usr/bin:{os.environ['PATH']}",
                      LOOM_RUST_LIBRARY=str(CACHE / "host/debug"), LOOM_ANDROID_HOST=str(CACHE / f"window/{TARGET}/release"),
                      TELEGRAM_ANDROID_MEDIA_NATIVE=str(MEDIA), TELEGRAM_ENGINE=str(ENGINE),
                      CLIENT_NATIVE_LIBRARY=str(ENGINE / f"native/target/{TARGET}/release"))
    CACHE.mkdir(parents=True, exist_ok=True)
    with (CACHE / "build.lock").open("a") as lock:
        print("Waiting for", lock.name, flush=True)
        fcntl.flock(lock, fcntl.LOCK_EX)
        started = time.monotonic()
        files, before = mirror()
        stage(files)
        with ThreadPoolExecutor(max_workers=1) as builder:
            services = builder.submit(media)
            window()
            services.result()
        swift(files, before)
        package(output, files)
        print(f"{output}/lab.apk in {time.monotonic() - started:.1f}s")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
