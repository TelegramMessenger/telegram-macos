import argparse
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
IOS = REPO / "submodules/telegram-ios"
SUB = IOS / "submodules"
PATCH = HERE / "Patches/client.patch"
GENERATOR_REVISION = "52a7bbfe55^"

SWIFT_SOURCES = {
    "SwiftSignalKit": SUB / "SSignalKit/SwiftSignalKit2/Source",
    "ManagedFile": SUB / "ManagedFile/Sources",
    "RangeSet": SUB / "Utils/RangeSet/Sources",
    "Emoji": SUB / "Emoji/Sources",
    "MediaPreuploadRegistry": SUB / "MediaPreuploadRegistry/Sources",
    "SimBindRules": SUB / "SimBindRules/Sources",
    "FlatBuffers": SUB / "TelegramCore/FlatBuffers/Sources",
    "FlatSerialization": SUB / "TelegramCore/FlatSerialization/Sources",
    "Postbox": SUB / "Postbox/Sources",
    "TelegramCore": SUB / "TelegramCore/Sources",
    "MTProtoRustEngine": SUB / "MTProtoRustEngine/Sources/MTProtoRustEngine",
    "MTProtoRustEngineMapping": SUB / "MTProtoRustEngine/Sources/MTProtoRustEngineMapping",
}

TREES = {
    "Sources/sqlcipher": SUB / "sqlcipher",
    "Sources/LeanSyncCoreC": SUB / "TelegramCore/SyncCore/SwiftPMGenerated",
    "Sources/LeanMimalloc": IOS / "third-party/lean-runtime/mimalloc",
    "Sources/LeanRuntime": IOS / "third-party/lean-runtime/lean",
    "engine": IOS / "third-party/mtproto-engine",
}

FILES = {
    "Sources/MTProtoEngineFFI/include/mtproto_engine.h": IOS / "third-party/mtproto-engine/crates/mtproto-ffi/include/mtproto_engine.h",
    "Sources/WebProxyTransport/WebProxyConfiguration.swift": SUB / "WebProxyTransport/Sources/WebProxyConfiguration.swift",
}

PACKAGES = REPO / "packages"
PORTABLE = {
    "PlatformServices": PACKAGES / "PlatformServices/Sources/PlatformServices",
    "IsolatedProcessNative": PACKAGES / "PlatformIsolation/Sources/IsolatedProcessNative",
    "IsolatedProcess": PACKAGES / "PlatformIsolation/Sources/IsolatedProcess",
    "ImageDecodeIsolated": PACKAGES / "ImageDecodePortable/Sources/ImageDecodeIsolated",
    "ImageDecodeHelperCore": PACKAGES / "ImageDecodePortable/Sources/ImageDecodeHelperCore",
}
LOOM_COMMIT = "0cd26807e6b87d1a47c4931e6cbd54a7d31ec777"
RESOURCES = PACKAGES / "LoomTelegram/Sources/LoomTelegram/Resources"
LOOM_TARGETS = ("LoomPortableSIMD", "LoomSIMD", "LoomGeometry", "LoomCoreAnimation", "LoomGame", "LoomWireBytes", "LoomTiledImport", "LoomCore", "LoomCompiler")
DESKTOP_ONLY = {"main.swift", "Bench.swift", "Android.swift", "DemoScreens.swift"}

APP = {
    "Account/LoomAppDataAuth.swift": PACKAGES / "TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataAuth.swift",
    "Account/LoomAppDataSessions.swift": PACKAGES / "TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataSessions.swift",
    "Account/LoomPasswordFlow.swift": PACKAGES / "TelegramCoreBackend/Sources/TelegramCoreBackend/LoomPasswordFlow.swift",
    "Account/AuthPhoneInputModel.swift": PACKAGES / "AuthUI/Sources/AuthUI/PhoneInputComponents/AuthPhoneInputModel.swift",
    "Account/PhoneNumberFormatting.swift": PACKAGES / "AuthUI/Sources/AuthUI/PhoneInputComponents/PhoneNumberFormatting.swift",
    "Account/UnauthorizedConfiguration.swift": PACKAGES / "InAppSettings/Sources/InAppSettings/UnauthorizedConfiguration.swift",
}
APP_IMPORTS = re.compile(r"^import (?:AuthenticationServices|InAppSettings|InputDataUI|Localization|TelegramHelpers|ThemeSettings)\n", re.M)

AUTH = "packages/AuthUI/Sources/AuthUI/Loom"
DOCUMENTS = {
    "client.window": "tools/portable-client/Loom",
    **{f"chatlist.{name}": "packages/ChatListUI/Sources/ChatListUI/Loom" for name in ("list", "search")},
    **{name: "packages/SettingsUI/Sources/SettingsUI/Loom" for name in "settings.root settings.privacy settings.privacy.selective settings.privacy.exceptions settings.twostep settings.twostep.entry settings.twostep.reset settings.sessions settings.blocked settings.notifications settings.reactionnotifications settings.notificationcategory settings.notificationexception settings.notificationsound sessions.session proxy.list proxy.edit".split()},
    **{f"chat.{name}": "packages/ChatUI/Sources/ChatUI/Loom" for name in "history.list.drawn message.menu actions.menu".split()},
    "peer.info.rows": "packages/PeerInfoUI/Sources/PeerInfoUI/Loom",
    "app.peer_picker": "packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom",
    **{f"auth.{step}": AUTH for step in "root loading qr phone code password email emailsetup word awaitingreset signup".split()},
}
ICONS = {**{f"icon.notify.{name[0].lower()}{name[1:]}": {"file": f"Icon_SettingsNotify{name}.svg"} for name in "PrivateChats GroupChats Channels Stories Reactions".split()},
         **{f"client.{name}": {"file": f"Icon_{file}.svg"} for name, file in {"play": "ChatMusicPlay", "pause": "ChatMusicPause", "muted": "VideoMessageMutedIcon", "download": "MediaDownload", "done": "Check"}.items()},
         "eye.slash.fill": {"file": "Icon_Eye_Off.svg", "tint": "#ffffff"},
         **{f"client.{name}": {"file": f"Icon_{file}.svg", "tint": "#ffffff", "plate": "round:#976fff:0:24"} for name, file in {"premiumUsers": "Peer_Premium", "miniApps": "FilterBots"}.items()},
         "icon.deleteItem": {"file": "Icon_Editor_Delete.svg", "tint": "palette.redUI"},
         "icon.privacy.passcode": {"file": "Icon_SettingsSecurity.svg", "plate": "square:#ffffff:3:24", "tint": "palette.greenUI"}}
ANIMATIONS = {"lottie:login_airplane*": "login_airplane", "lottie:code_note*": "code_note", "lottie:pirate_flag*": "pirate_flag", "lottie:duck_empty*": "duck_empty",
              **{f"lottie:{file.stem}:*": file.stem for file in (REPO / "Resources/tgs").glob("device_*.tgs")},
              **{f"lottie:{file.stem}:*": f"menu/{file.stem}" for file in (REPO / "Resources/tgs/menu").glob("menu_*.tgs")}}

EXCLUDED = {
    "mtproto-engine": ["bench", "docs", "fuzz", "security", "scripts"],
}

DROPPED = [
    "Sources/Postbox/MappedFile.swift",
    "Sources/MTProtoRustEngine/RustStreamHost.swift",
    "Sources/MTProtoRustEngine/RustNetworkIdentity.swift",
]

POSIX_CALLS = "open close read write pread pwrite lseek ftruncate fsync fcntl flock lstat fstat unlink rename mkdir rmdir opendir readdir closedir link utime chmod usleep gettimeofday localtime_r gmtime_r timegm getpid".split()
POSIX_TYPES = "dirent DIR utimbuf timeval".split()
POSIX_VALUES = "O_RDONLY O_WRONLY O_RDWR O_APPEND O_CREAT O_TRUNC O_EXCL S_IFMT S_IFDIR S_IFREG S_IFLNK S_IRWXU S_IRUSR S_IWUSR S_IXUSR LOCK_SH LOCK_EX LOCK_NB LOCK_UN F_GETFD F_GETPATH F_FULLFSYNC DT_UNKNOWN DT_DIR DT_REG DT_LNK".split()
POSIX_MODULES = {"Postbox", "ManagedFile", "TelegramCore", "SwiftSignalKit"}

RENAMES = [
    (re.compile(r"(?<![\w.])(?<!func )(?<!case )(" + "|".join(POSIX_CALLS) + r")(?=\((?!\w+:))"), r"posix_\1"),
    (re.compile(r"(?<![\w.])Darwin\.(" + "|".join(POSIX_CALLS) + r")(?=\((?!\w+:))"), r"posix_\1"),
    (re.compile(r"(?<![\w.])(?<!func )(stat|statfs|tm)\(\)"), r"posix_\1()"),
    (re.compile(r"(?<![\w.])(?<!func )(stat|statfs)(?=\([^)])"), r"posix_\1Path"),
    (re.compile(r"(?<=: )(stat|statfs|tm)\b(?=\s*(?:[,){=]|$))", re.M), r"posix_\1"),
    (re.compile(r"(?<![\w.])(" + "|".join(POSIX_TYPES) + r")\b(?=[()>?]|$)", re.M), r"posix_\1"),
    (re.compile(r"(?<![\w.])(mode_t|dev_t|ino_t|off_t|useconds_t)\b"), r"posix_\1"),
    (re.compile(r"\b__darwin_ino64_t\b"), "posix_ino_t"),
    (re.compile(r"(?<![\w.])truncate(?=\(self\.partialPath)"), "posix_truncate"),
    (re.compile(r"(?<![\w.])(" + "|".join(POSIX_VALUES) + r")\b"), r"POSIX_\1"),
]

COMMON_RENAMES = [
    (re.compile(r"\bclock_gettime_nsec_np\((CLOCK_\w+)\)"), r"posix_clock_nanoseconds(POSIX_\1)"),
    (re.compile(r"\bNSMutableString\(\)"), "NSMutableString(capacity: 0)"),
    (re.compile(r"(?<=options: )\.mappedRead\b"), ".mappedIfSafe"),
    (re.compile(r"#elseif os\(macOS\)(?=\n\s+sound = desktopSound)"), "#else"),
]


def run(*command, cwd=None, **options):
    return subprocess.run([str(part) for part in command], cwd=cwd, check=True, **options)


def copy(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    if source.is_dir():
        run("rsync", "-aL", "--exclude=.build", "--exclude=.swiftpm*", "--exclude=target", "--exclude=BUILD", "--exclude=Package.swift", "--exclude=*.md", "--exclude=.git", *(f"--exclude=/{name}" for name in EXCLUDED.get(source.name, [])), f"{source}/", f"{target}/")
    else:
        shutil.copy2(source, target)


def reduced_lean_io(source):
    text = source.read_text()

    def between(start, end):
        first = text.index(start)
        return text[first:text.index(end, first)]

    parts = [
        '#include <chrono>\n#include <cstdlib>\n#include <iostream>\n#include <string>\n',
        '#include "runtime/alloc.h"\n#include "runtime/io.h"\n#include "runtime/object.h"\n#include "runtime/option_ref.h"\n#include "runtime/thread.h"\n\nextern "C" lean_object *lean_io_error_to_string(lean_object *error);\n\nnamespace lean {\n\n',
        between('extern "C" LEAN_EXPORT void lean_io_result_show_error', "static obj_res mk_file_not_found_error"),
        between("/* monoMsNow : BaseIO Nat */", "/* getRandomBytes"),
        between("/* getNumHeartbeats : BaseIO Nat */", 'extern "C" LEAN_EXPORT obj_res lean_io_getenv'),
        between('extern "C" LEAN_EXPORT obj_res lean_st_mk_ref', "void initialize_io()"),
        "void initialize_io() {\n}\n\nvoid finalize_io() {\n}\n}\n",
    ]
    source.with_name("io_reduced.cpp").write_text("".join(parts))
    source.unlink()


def generated_api(cache):
    tree = cache / "generator"
    if not tree.exists():
        tree.mkdir(parents=True)
        archive = subprocess.Popen(["git", "archive", GENERATOR_REVISION, "build-system/SwiftTL", "submodules/TelegramApi/Sources/DeserializeFunctionResponse.swift"], cwd=IOS, stdout=subprocess.PIPE)
        run("tar", "-x", "-C", tree, stdin=archive.stdout)
        if archive.wait() != 0:
            sys.exit("the pure-Swift generator is missing from the telegram-ios history")
    package = tree / "build-system/SwiftTL"
    if not (package / ".build/release/SwiftTL").exists():
        run("swift", "build", "-c", "release", "--package-path", package, stdout=subprocess.DEVNULL)
    scheme = SUB / "TelegramApi/swift_scheme.tl"
    output = cache / "api"
    stamp = cache / "api.scheme"
    if not stamp.exists() or stamp.read_bytes() != scheme.read_bytes():
        shutil.rmtree(output, ignore_errors=True)
        output.mkdir(parents=True)
        run(package / ".build/release/SwiftTL", scheme, output, stdout=subprocess.DEVNULL)
        shutil.copy2(scheme, stamp)
    return output, tree / "submodules/TelegramApi/Sources/DeserializeFunctionResponse.swift"


def build_base(base, cache):
    for name in ("Package.swift", "package.py"):
        shutil.copy2(HERE / name, base / name)
    for name in ("native", "playback"):
        copy(HERE / name, base / name)
    for name, source in SWIFT_SOURCES.items():
        copy(source, base / "Sources" / name)
    for name, source in TREES.items():
        copy(source, base / name)
    for name, source in FILES.items():
        copy(source, base / name)
    api = base / "Sources/TelegramApi"
    api.mkdir(parents=True, exist_ok=True)
    generated, functions = generated_api(cache)
    for source in generated.glob("*.swift"):
        text = source.read_text()
        (api / source.name).write_text(re.sub(r"\bguard(?=!\.)|(?<=\()guard(?=\))", "`guard`", text))
    shutil.copy2(functions, api / functions.name)
    current = SUB / "TelegramApi/Sources"
    for source in [current / "Buffer.swift", current / "TelegramApiLogger.swift", *current.glob("SecretApiLayer*.swift")]:
        shutil.copy2(source, api / source.name)
    reduced_lean_io(base / "Sources/LeanRuntime/runtime/io.cpp")
    for name in DROPPED:
        (base / name).unlink()
    for shim in sorted((HERE / "Shims").iterdir()):
        if shim.is_dir():
            copy(shim, base / "Sources" / shim.name)
    for host in sorted((HERE / "Hosts").glob("*")):
        copy(host, base / "Sources" / host.name)
    build_app(base, cache)
    credentials = next(path for path in (REPO / "packages/ApiCredentials/Sources/ApiCredentials").glob("*.swift") if "apiHash" in path.read_text())
    identifier = re.search(r"apiId:\s*Int32 \{\s*return (\d+)", credentials.read_text()).group(1)
    secret = re.search(r'apiHash:\s*String \{\s*return "(\w+)"', credentials.read_text()).group(1)
    (base / "Sources/ClientSession/ClientCredentials.swift").write_text(f'enum ClientCredentials {{\n    static let id: Int32 = {identifier}\n    static let hash = "{secret}"\n}}\n')
    for module in [*SWIFT_SOURCES, "TelegramApi"]:
        for path in (base / "Sources" / module).rglob("*.swift"):
            text = path.read_bytes().decode("utf8")
            changed = text
            for pattern, replacement in COMMON_RENAMES + (RENAMES if module in POSIX_MODULES else []):
                changed = pattern.sub(replacement, changed)
            for name in set(re.findall(r"^ {4,}func (\w+)\(", text, re.M)) & set(POSIX_CALLS):
                if f" {name}(" in text and not re.search(rf"\b{name}\((?:fd|self\.fd|descriptor)\b", text):
                    changed = changed.replace(f"posix_{name}(", f"{name}(")
            if changed != text:
                path.write_bytes(changed.encode("utf8"))


def loom_source(cache):
    source = cache / f"loom-{LOOM_COMMIT}"
    if source.exists():
        return source
    repository = PACKAGES / "Loom"
    if subprocess.run(["git", "cat-file", "-e", f"{LOOM_COMMIT}^{{commit}}"], cwd=repository, stderr=subprocess.DEVNULL).returncode:
        run("git", "fetch", "-q", "origin", LOOM_COMMIT, cwd=repository)
    with tempfile.TemporaryDirectory(dir=cache) as scratch:
        run("git", "archive", "-o", Path(scratch) / "loom.tar", LOOM_COMMIT, "Sources", "Devkit", cwd=repository)
        (Path(scratch) / "loom").mkdir()
        run("tar", "xf", Path(scratch) / "loom.tar", "-C", Path(scratch) / "loom")
        (Path(scratch) / "loom").rename(source)
    return source


def build_app(base, cache):
    loom = loom_source(cache)
    desktop = loom / "Devkit/desktop"
    for name in LOOM_TARGETS:
        copy(loom / "Sources" / name, base / "Sources" / name)
    copy(desktop / "Sources/CLoomHost", base / "Sources/CLoomHost")
    for name in ("gpui", "media"):
        copy(loom / "Devkit" / name, base / "host" / name)
    app = base / "Sources/ClientApp"
    for source in sorted((desktop / "Sources/LoomDesktop").glob("*.swift")):
        if source.name not in DESKTOP_ONLY:
            copy(source, app / "Desktop" / source.name)
    for name, source in APP.items():
        (app / name).parent.mkdir(parents=True, exist_ok=True)
        (app / name).write_text(APP_IMPORTS.sub("", source.read_text()))
    for name, source in PORTABLE.items():
        copy(source, base / "Sources" / name)
    api = base / "Sources/LoomTelegramAPI"
    copy(PACKAGES / "LoomTelegramAPI/Sources/LoomTelegramAPI", api)
    run(sys.executable, "-B", REPO / "tools/loom-bindings", "--app-data", RESOURCES / "TelegramLibraries.json", api / "AppData.swift")
    output = base / "app"
    run(sys.executable, "-B", desktop / "sync-fixtures.py", REPO, output, *(f"{name}={folder}" for name, folder in DOCUMENTS.items()), stdout=subprocess.DEVNULL)
    shutil.copy2(HERE / "Loom/client.profile.loom", output / "fixtures/client.profile.loom")
    for mock in (output / "fixtures").glob("*.mock.json"):
        mock.unlink()
    copy(desktop / "windows/LoomDesktop.exe.manifest", output / "ClientApp.exe.manifest")
    table = (REPO / "Telegram-Mac/en.lproj/Localizable.strings").read_text("utf-16")
    lines = (re.sub(r'"\s*=\s*"', '" = "', line.strip(), count=1) for line in table.splitlines())
    (output / "assets/Localizable.strings").write_text("\n".join(line for line in lines if re.fullmatch(r'".+" = ".*";', line)) + "\n", "utf8")
    icons = output / "assets/icons"
    copy(HERE / "Loom/families", output / "assets/prelude/families")
    for icon in ICONS.values():
        shutil.copy2(PACKAGES / "TelegramTheme/Sources/TelegramTheme/Icons" / icon["file"], icons / icon["file"])
    (icons / "icons.json").write_text(json.dumps({**json.loads((icons / "icons.json").read_text()), **ICONS}, indent=1))
    media = output / "assets/media"
    names = json.loads((media / "media.json").read_text())
    names = {name: file for name, file in names.items() if name.startswith("bubble.")}
    for name, file in ANIMATIONS.items():
        source = REPO / f"Resources/tgs/{file}.tgs"
        if source.exists():
            shutil.copy2(source, media / source.name)
            names[name] = source.name
    for path in media.iterdir():
        if path.name != "media.json" and path.name not in names.values():
            path.unlink()
    (media / "media.json").write_text(json.dumps(names, indent=1))
    sample, clips = output / "assets/sample", HERE / "playback/tests/media"
    sample.mkdir(parents=True, exist_ok=True)
    for name, source in {"photo.png": REPO / "images/tg.png", "photo.jpg": REPO / "Resources/premium/flecks.jpg", "sticker.webp": loom / "Devkit/media/fixtures/sample.webp", "sticker.tgs": REPO / "Resources/tgs/duck_empty.tgs",
                         "thumbsup.tgs": REPO / "Resources/tgs/thumbsup.tgs", "diamond.tgs": REPO / "Resources/tgs/diamond.tgs", "video.jpg": clips / "tone.jpg", **{f"{name}.mp4": clips / "tone.mp4" for name in ("video", "round", "animation")},
                         "animation.gif": clips / "count.gif", "voice.ogg": clips / "voice.ogg", "music.mp3": clips / "tone.mp3"}.items():
        shutil.copy2(source, sample / name)


def shimmed(name):
    parts = Path(name).parts
    if parts[0] in {"Package.swift", "package.py", "native", "playback", "app"} or name.startswith((*(f"Sources/{target}/" for target in (*LOOM_TARGETS, *PORTABLE)),)):
        return True
    return parts[0] == "Sources" and len(parts) > 2 and any((root / Path(*parts[1:])).exists() for root in (HERE / "Shims", HERE / "Hosts"))


def main():
    parser = argparse.ArgumentParser(description="Stage the portable Telegram client sources")
    parser.add_argument("output", type=Path)
    parser.add_argument("--save", action="store_true", help="record edits made in the staged tree as Patches/client.patch")
    options = parser.parse_args()
    output = options.output.resolve()
    tree = output / "tree"
    cache = output / "cache"
    cache.mkdir(parents=True, exist_ok=True)
    pristine = output / "base"
    if options.save:
        result = subprocess.run(["diff", "-ruN", "-x", ".build", "-x", "target", "-x", "Package.resolved", "base", "tree"], cwd=output, capture_output=True)
        kept = []
        for section in re.split(rb"(?m)^(?=diff -ruN )", result.stdout):
            match = re.match(rb"diff -ruN .*? tree/(\S+)\n--- (\S+)\t.*\n\+\+\+ \S+\t.*\n", section)
            if section.startswith(b"diff") and match is None:
                sys.exit(f"cannot record {section[:200]!r}")
            if match and not shimmed(match.group(1).decode()):
                name = match.group(1)
                kept.append(b"--- a/" + name + b"\n+++ b/" + name + b"\n" + section[match.end():])
        PATCH.write_bytes(b"".join(kept))
        print(f"{len(kept)} files in {PATCH.relative_to(REPO)}")
        return
    with tempfile.TemporaryDirectory(dir=output) as scratch:
        base = Path(scratch) / "a"
        base.mkdir()
        build_base(base, cache)
        run("rsync", "-rc", "--delete", f"{base}/", f"{pristine}/")
        if PATCH.exists() and PATCH.stat().st_size:
            run("patch", "-p1", "-s", "-f", "--no-backup-if-mismatch", "-i", PATCH, cwd=base)
        run("rsync", "-rc", "--delete", "--exclude=.build", "--exclude=target", "--exclude=Package.resolved", f"{base}/", f"{tree}/")
    print(tree)


if __name__ == "__main__":
    main()
