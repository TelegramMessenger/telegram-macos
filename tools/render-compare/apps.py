import json
import os
import plistlib
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
HOST = ROOT / "packages/TelegramHost"
PACKED = (HERE / "apps").is_dir()
BUILT = HERE if PACKED else ROOT / ".build/render-compare"
SIDES = ("ca", "gpui")
NAMES = {"ca": "Core Animation", "gpui": "gpui"}
IDENTIFIER = "org.telegram.compare.ca"
SAMPLE = "switched to the offline account"
LIBRARY = Path.home() / "Library"

if not PACKED:
    sys.path.insert(0, str(HOST))
    import mac


def run(*command):
    done = subprocess.run([str(part) for part in command], capture_output=True, text=True)
    if done.returncode != 0:
        sys.exit(f"{' '.join(map(str, command))}\n{done.stdout}{done.stderr}")


def logged(log, *command, **environment):
    print(f"{time.strftime('%H:%M')} {log.stem}, see {log}", flush=True)
    with open(log, "w") as file:
        if subprocess.run([str(part) for part in command], cwd=ROOT, env=os.environ | environment, stdout=file, stderr=subprocess.STDOUT).returncode == 0:
            return
    lines = log.read_text(errors="replace").splitlines()
    sys.exit("\n".join([line for line in lines if re.search(r"(^|: )(fatal )?error: |^ld: |^Undefined symbols", line)][:12] or lines[-12:]) + f"\n{log.stem} failed, see {log}")


def add_shaders(app):
    for resources in app.glob("Contents/Resources/**/*.bundle/Contents/Resources"):
        sources = [source for source in resources.glob("*.metal") if not source.name.endswith("_header.metal")]
        if not sources or (resources / "default.metallib").exists():
            continue
        with tempfile.TemporaryDirectory() as scratch:
            parts = [Path(scratch) / f"{index}.air" for index in range(len(sources))]
            for source, part in zip(sources, parts):
                run("xcrun", "-sdk", "macosx", "metal", "-std=metal3.2", "-I", resources, "-c", source, "-o", part)
            run("xcrun", "-sdk", "macosx", "metallib", *parts, "-o", resources / "default.metallib")


def own_copy(product, app):
    shutil.rmtree(app, ignore_errors=True)
    app.parent.mkdir(parents=True, exist_ok=True)
    run("cp", "-Rc", product, app)
    add_shaders(app)
    with open(app / "Contents/Info.plist", "rb") as file:
        info = plistlib.load(file)
    with open(app / "Contents/Info.plist", "wb") as file:
        plistlib.dump(info | {"CFBundleIdentifier": IDENTIFIER, "SUFeedURL": "http://127.0.0.1:9/none.xml"}, file)
    for library in app.rglob("libswiftCompatibility*.dylib"):
        run("codesign", "--force", "--sign", "-", library)
    run("codesign", "--force", "--deep", "--sign", "-", app)
    for service in app.glob("Contents/XPCServices/*.xpc"):
        mac.own_service(ROOT, service, f"{IDENTIFIER}.{service.stem}")
    run("codesign", "--force", "--sign", "-", app)


def built(folder, configuration):
    place = folder / "apps" / configuration.capitalize()
    found = {"ca": place / "Telegram.app", "gpui": place / "Telegram gpui.app"}
    if not all(app.exists() for app in found.values()):
        sys.exit(f"{folder} has no {configuration} build of both apps")
    return found


def chosen(options):
    folder = options.folder.resolve()
    if options.no_build or PACKED:
        return built(folder, options.configuration)
    return build(folder, options.configuration, options.jobs)


def commit(app):
    note = app.parent / "commit.txt"
    return note.read_text().strip() if note.exists() else "unknown"


def build(folder, configuration, jobs):
    folder.mkdir(parents=True, exist_ok=True)
    name = configuration.capitalize()
    settings = folder / "sample.xcconfig"
    settings.write_text(f'#include "{ROOT}/buildbox/swift-optimization.xcconfig"\nOTHER_SWIFT_FLAGS = $(inherited) -Xfrontend -import-module -Xfrontend CoreGraphics -DSAMPLE_ACCOUNT\n')
    logged(folder / "engine.log", sys.executable, "-B", ROOT / "tools/engine/stage.py", folder / "engine")
    logged(folder / f"mac-{configuration}.log", "nice", "xcodebuild", "-workspace", "Telegram-Mac.xcworkspace", "-scheme", "Telegram", "-configuration", name, "-destination", "platform=macOS,arch=arm64",
           "-derivedDataPath", folder / "dd", "-xcconfig", settings, "-skipPackagePluginValidation", "-disableAutomaticPackageResolution", "-jobs", jobs, "build", "SOURCE=DEBUG", "MACOSX_DEPLOYMENT_TARGET=12.0",
           "CODE_SIGNING_ALLOWED=NO", "DEBUG_INFORMATION_FORMAT=dwarf", "ONLY_ACTIVE_ARCH=YES", "ARCHS=arm64", *(["SWIFT_OPTIMIZATION_LEVEL=-O"] if configuration == "release" else []), SWIFT_DETERMINISTIC_HASHING="1")
    place, scratch = folder / "apps" / name, folder / f"build-TelegramHost-{configuration}"
    own_copy(folder / "dd/Build/Products" / name / "Telegram.app", place / "Telegram.app")
    logged(folder / f"gpui-{configuration}.log", "nice", sys.executable, "-B", HOST / "build.py", "--configuration", configuration, "--sample-account", "--engine", folder / "engine", "--scratch", scratch,
           "--services", place / "Telegram.app", "--jobs", jobs)
    shutil.rmtree(place / "Telegram gpui.app", ignore_errors=True)
    run("cp", "-Rc", next(scratch.glob(f"*/Products/{name}/Telegram gpui.app")), place)
    if configuration == "release":
        logged(folder / "symbols.log", "dsymutil", next(scratch.glob(f"*/Products/{name}/Telegram")), "-o", place / "Telegram gpui.dSYM")
    (place / "commit.txt").write_text(subprocess.check_output(["git", "-C", ROOT, "describe", "--always", "--dirty", "--abbrev=10", "--exclude", "*"], text=True))
    return built(folder, configuration)


def pack(both, target):
    place = target / "apps" / both["ca"].parent.name
    place.mkdir(parents=True)
    for item in [*both.values(), *both["ca"].parent.glob("*.dSYM"), both["ca"].parent / "commit.txt"]:
        run("cp", "-Rc", item, place)
    for name in ("apps.py", "gpui-app", "open-both", "render-compare", "README.md"):
        shutil.copy2(HERE / name, target)
    build_probe(target)
    shutil.copytree(sample_media(both["ca"].parents[2]), target / "seed")


def add_build_options(parser):
    parser.add_argument("--folder", type=Path, default=BUILT, help="where the builds of both apps are kept (default: .build/render-compare)")
    parser.add_argument("--configuration", choices=("release", "debug"), default="release")
    parser.add_argument("--no-build", action="store_true", help="take what the last run built")
    parser.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 2) // 2))


def build_probe(folder):
    probe = folder / "probe.dylib"
    if PACKED:
        return HERE / probe.name
    run("clang", "-fobjc-arc", "-dynamiclib", "-O2", "-mmacosx-version-min=12.0", "-framework", "AppKit", HERE / "probe.m", "-o", probe)
    return probe


def sample_media(folder):
    media = HERE / "seed" if PACKED else folder / "seed"
    names = ("photo.jpg", "photo.png", "video.mp4", "animation.mp4", "audio.m4a", "sticker.tgs")

    def missing(directory):
        absent = []
        for name in names:
            path = directory / name
            try:
                if path.is_file() and path.stat().st_size > 0:
                    continue
            except FileNotFoundError:
                pass
            absent.append(name)
        return absent

    if not (absent := missing(media)):
        return media
    if PACKED:
        sys.exit(f"Incomplete packed sample media: {', '.join(absent)} in {media}")
    media.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="seed-", dir=folder) as scratch:
        staged = Path(scratch)
        run("clang", "-fobjc-arc", "-O2", "-mmacosx-version-min=12.0", *(part for name in ("AVFoundation", "CoreGraphics", "CoreImage", "CoreMedia", "CoreVideo") for part in ("-framework", name)), HERE / "films.m", "-o", folder / "films")
        run(folder / "films", staged)
        shutil.copy2(ROOT / "Resources/notifies/110.m4a", staged / "audio.m4a")
        shutil.copy2(ROOT / "Resources/tgs/birthday_cake.tgs", staged / "sticker.tgs")
        if absent := missing(staged):
            sys.exit(f"Incomplete generated sample media: {', '.join(absent)}")
        for name in names:
            (staged / name).replace(media / name)
    return media


def remove_profile(profile, folder):
    for left in LIBRARY / "Group Containers/6N38VWS5BX.ru.keepcoder.Telegram" / f"debug-{profile}", LIBRARY / "Application Support/Telegram" / f"debug-{profile}", folder / f"gpui-{profile}":
        shutil.rmtree(left, ignore_errors=True)
    for settings in f"ru.keepcoder.Telegram.isolated.{profile}", IDENTIFIER, "org.telegram.gpui.release", "org.telegram.gpui.debug":
        subprocess.run(["defaults", "delete", settings], capture_output=True)


class App:
    def __init__(self, side, bundle, probe, folder, profile, size, chats, online=True):
        self.side, self.bundle, self.sample = side, bundle.resolve(), chats is not None
        self.socket = Path(tempfile.mkdtemp(prefix="rc", dir="/tmp")) / side
        seed = sample_media(folder)
        environment = {key: value for key, value in os.environ.items() if not key.startswith(("LOOM_", "TG_"))}
        environment |= {"DYLD_INSERT_LIBRARIES": str(probe), "RENDER_COMPARE_SOCKET": str(self.socket)}
        if self.sample:
            environment |= {"TG_OFFLINE_SEED_CHATS": str(chats), "TG_OFFLINE_SEED_ONLINE": str(int(online))}
        if side == "ca":
            environment |= {"TG_ISOLATED_PROFILE": profile} | ({"TG_OFFLINE_SEED": str(seed)} if self.sample else {})
            arguments = ["-ApplePersistenceIgnoreState", "YES"]
        else:
            arguments = ["--root", str(folder / f"gpui-{profile}"), "--size", "x".join(map(str, size)), *(["--sample", str(seed)] if self.sample else ["--production"])]
        self.log = open(folder / (side + ".log"), "w")
        self.process = subprocess.Popen([str(self.bundle / "Contents/MacOS/Telegram"), *arguments], env=environment, stdout=self.log, stderr=self.log, cwd=folder, start_new_session=True)
        self.pid = self.process.pid

    def ask(self, command, **values):
        if self.process.poll() is not None:
            sys.exit(f"{NAMES[self.side]} ended with {self.process.returncode}, see {self.log.name}")
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
            client.settimeout(20)
            client.connect(str(self.socket))
            client.sendall(json.dumps({"command": command, **values}).encode() + b"\n")
            parts = []
            try:
                while part := client.recv(1 << 16):
                    parts.append(part)
            except socket.timeout:
                sample = Path(self.log.name).with_suffix(".sample")
                subprocess.run(["sample", str(self.pid), "2", "-file", str(sample)], capture_output=True)
                sys.exit(f"{NAMES[self.side]} stopped answering in '{command}', see {sample}")
        reply = json.loads(b"".join(parts))
        if "error" in reply:
            sys.exit(f"{NAMES[self.side]}: {reply['error']}")
        return reply

    def wait(self):
        for _ in range(240):
            if self.socket.exists() and self.ask("state").get("number") and (not self.sample or SAMPLE in Path(self.log.name).read_text(errors="replace")):
                return
            time.sleep(0.25)
        sys.exit(f"{NAMES[self.side]} opened no window{' with the sample account' if self.sample else ''}, see {self.log.name}")

    def stop(self):
        self.process.terminate()
        try:
            self.process.wait(10)
        except subprocess.TimeoutExpired:
            self.process.kill()
        shutil.rmtree(self.socket.parent, ignore_errors=True)
