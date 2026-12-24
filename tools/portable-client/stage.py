import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import files
from files import extended, read, write
from generated import generated_sources, source_stamp
from package import check_paths

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
IOS = REPO / "submodules/telegram-ios"
SUB = IOS / "submodules"
PATCH = HERE / "Patches/client.patch"
GENERATOR_REVISION = "52a7bbfe55^"
TOOLS = {"git": "install Git", "swift": "install Swift 6.2 or newer from swift.org"}

SWIFT_SOURCES = {
    "SwiftSignalKit": SUB / "SSignalKit/SwiftSignalKit2/Source",
    "ManagedFile": SUB / "ManagedFile/Sources",
    "RangeSet": SUB / "Utils/RangeSet/Sources",
    "Emoji": SUB / "Emoji/Sources",
    "MediaPreuploadRegistry": SUB / "MediaPreuploadRegistry/Sources",
    "SimBindRules": SUB / "SimBindRules/Sources",
    "FlatBuffers": SUB / "TelegramCore/FlatBuffers/Sources",
    "Postbox": SUB / "Postbox/Sources",
    "TelegramCore": SUB / "TelegramCore/Sources",
    "MTProtoRustEngine": SUB / "MTProtoRustEngine/Sources/MTProtoRustEngine",
    "MTProtoRustEngineMapping": SUB / "MTProtoRustEngine/Sources/MTProtoRustEngineMapping",
}

TREES = {
    "Sources/sqlcipher": SUB / "sqlcipher",
    "Sources/LeanMimalloc": IOS / "third-party/lean-runtime/mimalloc",
    "Sources/LeanRuntime": IOS / "third-party/lean-runtime/lean",
    "engine": IOS / "third-party/mtproto-engine",
}

FILES = {
    "Sources/MTProtoEngineFFI/include/mtproto_engine.h": IOS / "third-party/mtproto-engine/crates/mtproto-ffi/include/mtproto_engine.h",
    "Sources/WebProxyTransport/WebProxyConfiguration.swift": SUB / "WebProxyTransport/Sources/WebProxyConfiguration.swift",
}

CLIENT_SHIMS = {"ClientPlatform"}
CLIENT = {
    **{name: HERE / name for name in ("package.py", "playback")},
    **{f"libvpx/{name}": IOS / "third-party/libvpx/libvpx" / name for name in "LICENSE vp9 vpx vpx_dsp vpx_mem vpx_ports vpx_scale vpx_util".split()},
    **{f"Sources/{name}": HERE / "Shims" / name for name in sorted(CLIENT_SHIMS)},
}
ENGINE_PARTS = (".cargo", "Sources", "engine", "native")
ENGINE_MODULES = "let engineModules: Set<String> = ["
SERVICES_PACKAGE = 'let servicesPackage = "'

PACKAGES = REPO / "packages"
PORTABLE = {
    "AlbumGeometry": PACKAGES / "ChatCore/Sources/AlbumGeometry",
    "ClientDownloads/ChatPhotoBatchWriter.swift": PACKAGES / "ChatUI/Sources/ChatUI/ChatPhotoBatchWriter.swift",
    "ChatPollRules": PACKAGES / "ChatUI/Sources/ChatPollRules",
    "ClientAppTests/ChatPollRulesTests.swift": PACKAGES / "ChatUI/Tests/ChatPollRulesTests/ChatPollRulesTests.swift",
    "FoundationUtils/PercentCounter.swift": PACKAGES / "FoundationUtils/Sources/FoundationUtils/PercentCounter.swift",
    **{name: PACKAGES / "PlatformServices/Sources" / name for name in ("PlatformServices", "PlatformLinux", "PlatformWindows")},
    "IsolatedProcessNative": PACKAGES / "PlatformIsolation/Sources/IsolatedProcessNative",
    "IsolatedProcess": PACKAGES / "PlatformIsolation/Sources/IsolatedProcess",
    "ImageDecodeIsolated": PACKAGES / "ImageDecodePortable/Sources/ImageDecodeIsolated",
    "ImageDecodeHelperCore": PACKAGES / "ImageDecodePortable/Sources/ImageDecodeHelperCore",
    **{name: PACKAGES / "Strings/Sources" / name for name in ("ColorLiterals", "IdentifiedEquatable", "Strings")},
    "TelegramLinks": PACKAGES / "TelegramLinks/Sources/TelegramLinks",
}
LOOM_COMMIT = "c46cc0d8b602ed2019d4a7eaa8f8ef03751014a9"
HOST_COMMIT = "43b1299302a1674a93733a7d1c2fb3d8498d42ea"
RESOURCES = PACKAGES / "LoomTelegram/Sources/LoomTelegram/Resources"
LOOM_TARGETS = ("LoomPortableSIMD", "LoomSIMD", "LoomGeometry", "LoomCoreAnimation", "LoomGame", "LoomWireBytes", "LoomTiledImport", "LoomCore", "LoomCompiler")
DESKTOP_ONLY = {"main.swift", "Bench.swift", "BenchPictures.swift", "Android.swift", "Cards.swift", "DemoScreens.swift", "DocumentAudio.swift", "DocumentTests.swift", "LinuxPlatform.swift", "WindowsPlatform.swift", "WindowsScreens.swift", "WindowsWorkspace.swift"}
DESKTOP_SYSTEMS = {"LinuxPortal": "Linux", "WindowsClipboard": "Windows"}
WINDOWS_CLIPBOARD = {"Clipboard.swift", "Drop.swift", "Formats.swift", "Images.swift", "NativeOwner.swift", "WindowsPasteboard.swift"}

APP = {
    "Account/LoomAppDataAuth.swift": PACKAGES / "TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataAuth.swift",
    "Account/LoomAppDataSessions.swift": PACKAGES / "TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataSessions.swift",
    "Account/LoomPasswordFlow.swift": PACKAGES / "TelegramCoreBackend/Sources/TelegramCoreBackend/LoomPasswordFlow.swift",
    "Account/TextLanguageDetector.swift": PACKAGES / "OnDeviceSpeech/Sources/OnDeviceSpeech/Translate/TextLanguageDetector.swift",
    "Account/Translate.swift": PACKAGES / "OnDeviceSpeech/Sources/OnDeviceSpeech/Translate/Translate.swift",
    "Account/TelegramEngine+LoomStickers.swift": PACKAGES / "TelegramCoreBackend/Sources/TelegramCoreBackend/TelegramEngine+LoomStickers.swift",
    "Account/LoomAppDataStickerRecords.swift": PACKAGES / "TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataStickerRecords.swift",
    "Account/UnauthorizedConfiguration.swift": PACKAGES / "InAppSettings/Sources/InAppSettings/UnauthorizedConfiguration.swift",
    "Account/StickerSettings.swift": PACKAGES / "InAppSettings/Sources/InAppSettings/StickerSettings.swift",
    "Account/AutoplayPreferences.swift": PACKAGES / "InAppSettings/Sources/InAppSettings/AutoplayPreferences.swift",
    **{f"Composer/{name}.swift": PACKAGES / f"InputView/Sources/InputView/{name}.swift" for name in "ChatTextInputFormat ChatTextInputState ChatTextInputValues ComposerMarkdownScanner UpdatedChatTextInputState Portable/DateExtraction Portable/TextInputAttributes".split()},
    **{f"Composer/{name}.swift": PACKAGES / f"Strings/Sources/IdentifiedEquatable/{name}.swift" for name in ("ValueComparable", "ValueEquatable")},
    **{f"Folders/{name}.swift": PACKAGES / f"TelegramCoreBackend/Sources/TelegramCoreBackend/{name}.swift" for name in ("LoomAppDataFolders", "LoomAppDataFolderSharing", "LoomTelegramReadVisibility")},
    **{f"Invites/{name}.swift": PACKAGES / f"TelegramCoreBackend/Sources/TelegramCoreBackend/{name}.swift" for name in ("LoomAppDataInviteLinkStore", "LoomAppDataInviteRecords")},
    **{f"Folders/{name}.swift": PACKAGES / f"InAppSettings/Sources/InAppSettings/{name}.swift" for name in ("ApplicationSpecificPreferencesKeys", "ChatListFoldersSettings")},
    "Folders/FolderIcons.swift": PACKAGES / "LocalAnimations/Sources/LocalAnimations/FolderIcons.swift",
    "Folders/ChatListFilterBadgeCounts.swift": PACKAGES / "InAppSettings/Sources/InAppSettings/ChatListFilterBadgeCounts.swift",
    "Folders/ChatListFilterMatching.swift": PACKAGES / "TelegramUtils/Sources/TelegramUtils/ChatListFilterMatching.swift",
    **{f"Emoji/{name}.swift": PACKAGES / f"EntertainmentUI/Sources/EntertainmentUI/{name}.swift" for name in ("EmojiesItemStore", "EmojiesPack")},
    "TonAmountFormat.swift": PACKAGES / "CurrencyFormat/Sources/CurrencyFormat/TonAmountFormat.swift",
    **{f"{name}.swift": PACKAGES / f"FoundationUtils/Sources/FoundationUtils/{name}.swift" for name in ("DateAndTextExtensions", "LoginCodes")},
}
APP_IMPORTS = re.compile(r"^import (?:AuthenticationServices|FoundationUtils|InAppSettings|InputDataUI|Localization|Strings|TelegramHelpers|TelegramUtils|ThemeSettings)\n", re.M)

AUTH = "packages/AuthUI/Sources/AuthUI/Loom"
LINKED = files.links(REPO, REPO) | files.links(IOS, IOS) if sys.platform == "win32" else frozenset()
DOCUMENTS = {
    "calls.settings": "packages/CallsUI/Sources/CallsUI/Loom",
    **{f"client.{name}": "tools/portable-client/Loom" for name in ("window", "general", "service")},
    "theme.topic-icon": "packages/TelegramTheme/Sources/ThemeInk/Loom",
    **{f"chatlist.{name}": "packages/ChatListUI/Sources/ChatListUI/Loom" for name in ("list", "search", "search-tabs", "folders", "header-control")},
    **{f"folder.{name}": "packages/ChatListUI/Sources/ChatListUI/Loom" for name in ("sharelink", "sharing")},
    "input.text": "packages/InputDataUI/Sources/InputDataUI/Loom",
    **{f"contacts.{name}": "packages/ChatListUI/Sources/ChatListUI/Loom" for name in ("list", "add")},
    "chat.service.presentation": "packages/ChatMessageContent/Sources/ChatMessageContent/Loom",
    "chat.call.presentation": "packages/ChatCompactRows/Sources/ChatCompactRows/Loom",
    **{name: "packages/SettingsUI/Sources/SettingsUI/Loom" for name in "settings.root settings.privacy settings.privacy.selective settings.privacy.exceptions settings.privacy.messages settings.privacy.messages.price settings.privacy.payment settings.autoremove settings.archive settings.twostep settings.twostep.entry settings.twostep.reset settings.sessions sessions.websites settings.blocked settings.notifications settings.reactionnotifications settings.notificationcategory settings.notificationexception settings.notificationsound settings.litemode settings.language stickers.installed stickers.archived stickers.featured stickers.customEmoji sessions.session proxy.list proxy.edit settings.logout settings.about".split()},
    **{name: "packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom" for name in "calendar.picker app.date_picker settings.folders settings.folders.folder settings.folders.icon sidebar.folder.actions".split()},
    **{f"chat.{name}": "packages/ChatUI/Sources/ChatUI/Loom" for name in "history.list.drawn history.separator.layout history.metrics header.monoforum message.menu actions.menu input.send.menu input.dictation.items input.keyboard input.keyboard.view".split()},
    "peer.info.rows": "packages/PeerInfoUI/Sources/PeerInfoUI/Loom",
    "app.peer_picker": "packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom",
    **{f"auth.{step}": AUTH for step in "root loading qr phone code password email emailsetup word awaitingreset signup".split()},
    "peer.info.member-rows": "packages/PeerInfoUI/Sources/PeerInfoUI/Loom",
    "channel.admin.labels": "packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom",
    **{name: "packages/ChannelSettingsUI/Sources/ChannelSettingsUI/Loom" for name in ("channel.visibility", "forum.topic")},
    **{f"invite.{name}": "packages/InviteLinksUI/Sources/InviteLinksUI/Loom" for name in ("links", "edit", "details")},
    "entertainment.emojies": "packages/EntertainmentUI/Sources/EntertainmentUI/Loom",
    "client.peer.edit": "tools/portable-client/Loom",
    **{f"peermedia.{name}": "packages/PeerMediaUI/Sources/PeerMediaUI/Loom" for name in ("window", "track")},
    "chat.reactions.bar": "packages/ChatCompactRows/Sources/ChatCompactRows/Loom",
    **{f"settings.{name}": "packages/SettingsUI/Sources/SettingsUI/Loom" for name in ("editAccountInfo", "username", "phone.intro")},
}
ICONS = {**{f"icon.notify.{name[0].lower()}{name[1:]}": {"file": f"Icon_SettingsNotify{name}.svg"} for name in "PrivateChats GroupChats Channels Stories Reactions".split()},
         **{f"client.{name}": {"file": f"Icon_{file}.svg"} for name, file in {"call": "callNavigationHeader", "videoCall": "VideoCall", "callIn": "MessageCallIncoming", "callOut": "MessageCallOutgoing", "play": "ChatMusicPlay", "pause": "ChatMusicPause", "muted": "VideoMessageMutedIcon", "download": "MediaDownload", "done": "Check", "archive": "ArchiveAvatar", "file": "MessageFile", "remove": "CompactStreamingFetchingCancel"}.items()},
         **{f"client.poll.{name}.{side}": {"file": f"Icon_{file}.svg", "tint": "#ffffff" if side == "incoming" and color != "webPreviewActivityBubble" else f"palette.bubbleBackground_{side}", "plate": f"{shape}:palette.{color}_{side}:0:20"}
            for side in ("incoming", "outgoing")
            for name, file, shape, color in (("chosen", "PollSelected", "circle", "webPreviewActivityBubble"), ("checked", "PollSelected", "round", "webPreviewActivityBubble"), ("correct", "PollSelected", "circle", "greenBubble"), ("incorrect", "PollSelectedIncorrect", "circle", "redBubble"))},
         **{f"client.key.{name}": {"file": f"Icon_InlineBot{file}.svg"} for name, file in {"url": "Url", "share": "Share", "profile": "Profile", "webapp": "Web", "copy": "Copy"}.items()},
         "eye.slash.fill": {"file": "Icon_Eye_Off.svg", "tint": "#ffffff"},
         "icon.settingsCalls": {"file": "Icon_GroupCall_Status_Video.svg", "tint": "accentText", "plate": "round:accent:0:24"},
         **{f"client.{name}": {"file": f"Icon_{file}.svg", "tint": "#ffffff", "plate": "round:#976fff:0:24"} for name, file in {"premiumUsers": "Peer_Premium", "miniApps": "FilterBots"}.items()},
         **{f"icon.monoforum{name}": {"file": f"Icon_{file}.svg"} for name, file in {"Toggle": "MonoforumToggle", "Pin": "Monoforum_Pin", "Lock": "Monoforum_Lock"}.items()},
         "icon.chatNavigation.scroller": {"file": "Icon_ChatNavigationScroller.svg", "tint": "palette.text"},
         **{f"client.folder.{name}": {"file": f"Icon_Filter{name}.svg"} for name in "PrivateChats NonContacts LargeGroups Channels Bots Muted Read Archive".split()},
         **{f"theme:Icon_Sidebar_{name}:grayIcon": {"file": f"Icon_Sidebar_{name}.svg", "tint": "grayIcon"} for name in sorted(file.stem.removeprefix("Icon_Sidebar_") for file in (PACKAGES / "TelegramTheme/Sources/TelegramTheme/Icons").glob("Icon_Sidebar_*.svg"))},
         "theme:Icon_SharedFolder": {"file": "Icon_SharedFolder.svg"},
         "theme:Icon_InviteLink_Subscription": {"file": "Icon_InviteLink_Subscription.svg"},
         **{f"icon.folderShare{name}": {"file": "Icon_InviteViaLink.svg", "plate": f"circle:{color}:0:35", "tint": "accentText"} for name, color in {"Link": "accent", "RevokedLink": "palette.redUI"}.items()},
         "theme:Icon_EmojiTabRecent": {"file": "Icon_EmojiTabRecent.svg"},
         "theme:Icon_EmojiLock:grayIcon": {"file": "Icon_EmojiLock.svg", "tint": "grayIcon"},
         "theme:Icon_Premium_Plus:#ffffff": {"file": "Icon_Premium_Plus.svg", "tint": "#ffffff"},
         "theme:Icon_Pip_Close:white": {"file": "Icon_Pip_Close.svg", "tint": "#ffffff"},
         "icon.deleteItem": {"file": "Icon_Editor_Delete.svg", "tint": "palette.redUI"},
         "icon.privacy.passcode": {"file": "Icon_SettingsSecurity.svg", "plate": "square:#ffffff:3:24", "tint": "palette.greenUI"},
         **{f"icon.liteMode.{name}": {"file": f"Icon_LiteMode_{file}.svg"} for name, file in {"video": "Videos", "gif": "Gifs", "stickers": "Stickers", "emoji": "Emoji", "emoji_effects": "Emoji_Effects", "animations": "Effects", "blur": "Blur", "menu_animations": "Menu"}.items()},
         "icon.messagePriceStar": {"file": "Icon_Star_Currency.svg", "zoom": 0.75}}
ANIMATIONS = {"lottie:login_airplane*": "login_airplane", "lottie:code_note*": "code_note", "lottie:pirate_flag*": "pirate_flag", "lottie:duck_empty*": "duck_empty", "lottie:change_sim*": "change_sim",
              **{f"lottie:{name}*": name for name in ("folder", "folder_empty", "new_folder", "share_folder", "chiken_born", "global_autoremove")},
              **{f"lottie:{name}:*": name for name in sorted(file.stem for file in (REPO / "Resources/tgs").glob("device_*.tgs"))},
              **{f"lottie:{name}:*": f"menu/{name}" for name in sorted(file.stem for file in (REPO / "Resources/tgs/menu").glob("menu_*.tgs"))},
              "lottie:star_currency_new*": "star_currency_new"}

EXCLUDED = {
    "mtproto-engine": ["bench", "docs", "fuzz", "security", "scripts"],
}

DROPPED = [
    "Sources/Postbox/MappedFile.swift",
    "Sources/MTProtoRustEngine/RustCarrierStreams.swift",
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
    (re.compile(r"\blet thread = pthread_self\(\)"), "let thread: pthread_t! = pthread_self()"),
    (re.compile(r"\bclock_gettime_nsec_np\((CLOCK_\w+)\)"), r"posix_clock_nanoseconds(POSIX_\1)"),
    (re.compile(r"\bNSMutableString\(\)"), "NSMutableString(capacity: 0)"),
    (re.compile(r"(?<=options: )\.mappedRead\b"), ".mappedIfSafe"),
    (re.compile(r"#elseif os\(macOS\)(?=\n\s+sound = desktopSound)"), "#else"),
    (re.compile(r"(?<=^public func printOpenFiles\(\) \{\n).*?(?=^\})", re.M | re.S), ""),
]


def run(*command, cwd=None, **options):
    return subprocess.run([str(part) for part in command], cwd=cwd, check=True, **options)


def run_script(script, *arguments):
    run(sys.executable, "-B", script, *arguments, env=os.environ | {"PYTHONUTF8": "1"}, stdout=subprocess.DEVNULL)


def copy(source, target):
    files.copy(source, target, EXCLUDED.get(source.name, ()), LINKED)


def drawing(file):
    own = HERE / "Loom/icons" / file
    return own if own.is_file() else PACKAGES / "TelegramTheme/Sources/TelegramTheme/Icons" / file


def reduced_lean_io(source):
    text = read(source)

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
    write(source.with_name("io_reduced.cpp"), "".join(parts))
    source.unlink()


def generated_api(cache):
    tree = cache / "generator"
    if not tree.exists():
        try:
            files.unpack(IOS, GENERATOR_REVISION, tree, "build-system/SwiftTL", "submodules/TelegramApi/Sources/DeserializeFunctionResponse.swift")
        except subprocess.CalledProcessError:
            sys.exit("the pure-Swift generator is missing from the telegram-ios history")
    package = tree / "build-system/SwiftTL"
    build = ["swift", "build", "-c", "release", "--package-path", package]
    program = Path(run(*build, "--show-bin-path", stdout=subprocess.PIPE, encoding="utf-8").stdout.strip()) / ("SwiftTL.exe" if sys.platform == "win32" else "SwiftTL")
    if not program.exists():
        run(*build, stdout=subprocess.DEVNULL)
    scheme = read(SUB / "TelegramApi/swift_scheme.tl")
    output = cache / "api"
    stamp = cache / "api.stamp"
    if not stamp.is_file() or stamp.read_text() != source_stamp(scheme, output):
        stamp.unlink(missing_ok=True)
        shutil.rmtree(output, ignore_errors=True)
        output.mkdir(parents=True)
        source = cache / "swift_scheme.tl"
        write(source, scheme)
        run(program, source, output, stdout=subprocess.DEVNULL)
        if not any(path.stat().st_size for path in output.glob("*.swift")):
            sys.exit("SwiftTL did not generate the TelegramApi sources")
        write(source, source_stamp(scheme, output))
        files.rename(source, stamp)
    return output, tree / "submodules/TelegramApi/Sources/DeserializeFunctionResponse.swift"


def copy_generated(base, cache):
    prepared = {
        "Sources/FlatSerialization": (SUB / "TelegramCore/FlatSerialization/Sources", "FlatSerialization"),
        "Sources/LeanSyncCoreC": (SUB / "TelegramCore/SyncCore/SwiftPMGenerated", "SyncCore"),
        "Sources/TelegramCore/State/Core/SwiftPMGenerated": (SUB / "TelegramCore/Sources/State/Core/SwiftPMGenerated", "TelegramCore"),
        "Sources/Postbox/SwiftPMGenerated": (SUB / "Postbox/Sources/SwiftPMGenerated", "Postbox"),
    }
    if all(source.is_dir() and any(source.iterdir()) for source, _ in prepared.values()):
        chosen = {target: source for target, (source, _) in prepared.items()}
    else:
        generated = generated_sources(IOS, cache)
        chosen = {target: generated / name for target, (_, name) in prepared.items()}
    for target, source in chosen.items():
        shutil.rmtree(base / target, ignore_errors=True)
        copy(source, base / target)


def credentials(text, environment):
    values = []
    for literal, name, unset in ((r"apiId:\s*Int32 \{\s*return (\d+)", "TELEGRAM_API_ID", "9"), (r'apiHash:\s*String \{\s*return "(\w+)"', "TELEGRAM_API_HASH", "")):
        found = re.search(literal, text)
        values.append(found.group(1) if found else environment.get(name, unset))
    if not re.fullmatch(r"\d+", values[0]) or not re.fullmatch(r"\w*", values[1]):
        sys.exit("TELEGRAM_API_ID must be a number and TELEGRAM_API_HASH letters and digits")
    if not values[1]:
        print("TELEGRAM_API_ID and TELEGRAM_API_HASH are not set, so this client can show --sample but can't sign in", file=sys.stderr)
    return values


def build_engine(base, cache):
    for name in (".cargo", "native"):
        copy(HERE / name, base / name)
    for name, source in SWIFT_SOURCES.items():
        copy(source, base / "Sources" / name)
    for name, source in TREES.items():
        copy(source, base / name)
    for name, source in FILES.items():
        copy(source, base / name)
    copy_generated(base, cache)
    api = base / "Sources/TelegramApi"
    api.mkdir(parents=True, exist_ok=True)
    generated, functions = generated_api(cache)
    for source in generated.glob("*.swift"):
        write(api / source.name, re.sub(r"\bguard(?=!\.)|(?<=\()guard(?=\))", "`guard`", read(source)))
    copy(functions, api / functions.name)
    current = SUB / "TelegramApi/Sources"
    for source in [current / "Buffer.swift", current / "TelegramApiLogger.swift", *current.glob("SecretApiLayer*.swift")]:
        copy(source, api / source.name)
    reduced_lean_io(base / "Sources/LeanRuntime/runtime/io.cpp")
    for name in DROPPED:
        (base / name).unlink()
    for shim in sorted((HERE / "Shims").iterdir()):
        if shim.is_dir() and shim.name not in CLIENT_SHIMS:
            copy(shim, base / "Sources" / shim.name)
    for module in [*SWIFT_SOURCES, "FlatSerialization", "TelegramApi"]:
        for path in (base / "Sources" / module).rglob("*.swift"):
            text = read(path)
            changed = text
            for pattern, replacement in COMMON_RENAMES + (RENAMES if module in POSIX_MODULES else []):
                changed = pattern.sub(replacement, changed)
            for name in set(re.findall(r"^ {4,}func (\w+)\(", text, re.M)) & set(POSIX_CALLS):
                if f" {name}(" in text and not re.search(rf"\b{name}\((?:fd|self\.fd|descriptor)\b", text):
                    changed = changed.replace(f"posix_{name}(", f"{name}(")
            if changed != text:
                write(path, changed)


def app_colors(themes):
    gradient = re.search(r"premiumGradient = \[(.*?)\]", read(PACKAGES / "TelegramTheme/Sources/TelegramTheme/GradientDrawing.swift"))[1]
    stops = [f"#{value.lower()}ff" for value in re.findall(r"rgb: 0x(\w{6})", gradient)]
    keys = {key: stops[int(index)] for key, index in re.findall(r'"(\w+)": premiumGradient\[(\d)\]', read(REPO / "Telegram-Mac/packages-integration/hooks/LoomUIContextExtensions.swift"))}
    found = json.loads(read(themes))
    for theme in found.values():
        if isinstance(theme, dict):
            theme["colors"] = {**keys, **theme["colors"]}
    write(themes, json.dumps(found, indent=1))


def build_base(base, cache):
    build_engine(base, cache)
    copy(HERE / "Package.swift", base / "Package.swift")
    for name, source in CLIENT.items():
        copy(source, base / name)
    for host in sorted((HERE / "Hosts").glob("*")):
        copy(host, base / "Sources" / host.name)
    build_app(base, cache)
    configuration = next(text for text in map(read, (REPO / "packages/ApiCredentials/Sources/ApiCredentials").glob("*.swift")) if "apiHash" in text)
    identifier, secret = credentials(configuration, os.environ)
    write(base / "Sources/ClientSession/ClientCredentials.swift", f'enum ClientCredentials {{\n    static let id: Int32 = {identifier}\n    static let hash = "{secret}"\n}}\n')


def loom_source(cache, commit=LOOM_COMMIT):
    source = cache / f"loom-{commit}"
    if source.exists():
        return source
    repository = PACKAGES / "Loom"
    if subprocess.run(["git", "cat-file", "-e", f"{commit}^{{commit}}"], cwd=repository, stderr=subprocess.DEVNULL).returncode:
        run("git", "fetch", "-q", "origin", commit, cwd=repository)
    files.unpack(repository, commit, source, "Sources", "Devkit")
    return source


def build_host(base, cache):
    host = loom_source(cache, HOST_COMMIT) / "Devkit"
    sources = host / "desktop/Sources"
    copy(sources / "CLoomHost", base / "Sources/CLoomHost")
    for name in ("gpui", "media"):
        copy(host / name, base / "host" / name)
    copy(sources / "HostInput/CameraFrames.swift", base / "Sources/HostInput/CameraFrames.swift")
    camera = read(sources / "LinuxPortal/HostCamera.swift")
    write(base / "Sources/ClientApp/Desktop/LinuxPortal+HostCamera.swift", f"#if os(Linux)\n{camera}#endif\n")


def build_app(base, cache):
    loom = loom_source(cache)
    desktop = loom / "Devkit/desktop"
    for name in LOOM_TARGETS:
        copy(loom / "Sources" / name, base / "Sources" / name)
    app = base / "Sources/ClientApp"
    for source in sorted((desktop / "Sources/LoomDesktop").glob("*.swift")):
        if source.name not in DESKTOP_ONLY:
            copy(source, app / "Desktop" / source.name)
    for folder, system in DESKTOP_SYSTEMS.items():
        for source in sorted((desktop / "Sources" / folder).glob("*.swift")):
            if source.name not in DESKTOP_ONLY and (system != "Windows" or source.name in WINDOWS_CLIPBOARD):
                write(app / "Desktop" / f"{folder}+{source.name}", f"#if os({system})\n{read(source)}#endif\n")
    build_host(base, cache)
    for name, source in APP.items():
        (app / name).parent.mkdir(parents=True, exist_ok=True)
        write(app / name, APP_IMPORTS.sub("", read(source)))
    for name, source in PORTABLE.items():
        copy(source, base / "Sources" / name)
    api = base / "Sources/LoomTelegramAPI"
    copy(PACKAGES / "LoomTelegramAPI/Sources/LoomTelegramAPI", api)
    run_script(REPO / "tools/loom-bindings", "--app-data", RESOURCES / "TelegramLibraries.json", api / "AppData.swift")
    output = base / "app"
    run_script(desktop / "sync-fixtures.py", REPO, output, *(f"{name}={folder}" for name, folder in DOCUMENTS.items()))
    copy(HERE / "Loom/client.profile.loom", output / "fixtures/client.profile.loom")
    app_colors(output / "assets/theme/themes.json")
    for mock in (output / "fixtures").glob("*.mock.json"):
        mock.unlink()
    files.use_unix_newlines(output)
    copy(desktop / "windows/LoomDesktop.exe.manifest", output / "ClientApp.exe.manifest")
    copy(REPO / "Telegram-Mac/Assets.xcassets/AppIcon.appiconset/Logo_256.png", output / "icon.png")
    table = read(REPO / "Telegram-Mac/en.lproj/Localizable.strings", "utf-16")
    lines = (re.sub(r'"\s*=\s*"', '" = "', line.strip(), count=1) for line in table.splitlines())
    write(output / "assets/Localizable.strings", "\n".join(line for line in lines if re.fullmatch(r'".+" = ".*";', line)) + "\n")
    currencies = json.loads(read(PACKAGES / "CurrencyFormat/Sources/CurrencyFormat/Resources/currencies.json"))
    write(output / "assets/currencies.json", json.dumps({code: entry["decimalDigits"] for code, entry in currencies.items()}))
    icons = output / "assets/icons"
    copy(HERE / "Loom/families", output / "assets/prelude/families")
    for icon in ICONS.values():
        copy(drawing(icon["file"]), icons / icon["file"])
    write(icons / "client.poll.unchecked.svg", '<svg xmlns="http://www.w3.org/2000/svg" width="19" height="19" viewBox="0 0 19 19"><rect x="1" y="1" width="17" height="17" rx="4" fill="none" stroke="black"/></svg>')
    write(icons / "icons.json", json.dumps({**json.loads(read(icons / "icons.json")), **ICONS}, indent=1))
    media = output / "assets/media"
    names = json.loads(read(media / "media.json"))
    names = {name: file for name, file in names.items() if name.startswith("bubble.")}
    for name, file in ANIMATIONS.items():
        source = REPO / f"Resources/tgs/{file}.tgs"
        if source.exists():
            copy(source, media / source.name)
            names[name] = source.name
    for path in media.iterdir():
        if path.name != "media.json" and path.name not in names.values():
            path.unlink()
    write(media / "media.json", json.dumps(names, indent=1))
    sample, clips = output / "assets/sample", HERE / "playback/tests/media"
    for name, source in {"photo.png": REPO / "images/tg.png", "photo.jpg": REPO / "Resources/premium/flecks.jpg", "sticker.webp": loom / "Devkit/media/fixtures/sample.webp", "sticker.tgs": REPO / "Resources/tgs/duck_empty.tgs",
                         "sticker.webm": clips / "sticker.webm", "emoji.webm": clips / "emoji.webm", "thumbsup.tgs": REPO / "Resources/tgs/thumbsup.tgs", "diamond.tgs": REPO / "Resources/tgs/diamond.tgs", "video.jpg": clips / "tone.jpg", **{f"{name}.mp4": clips / "tone.mp4" for name in ("video", "round", "animation")},
                         "animation.gif": clips / "count.gif", "voice.ogg": clips / "voice.ogg", "notes.txt": REPO / "LICENSE", "music.mp3": clips / "tone.mp3"}.items():
        copy(source, sample / name)


def shimmed(name):
    parts = Path(name).parts
    if parts[0] in {".cargo", "Package.swift", "package.py", "native", "playback", "app"} or name.startswith((*(f"Sources/{target}/" for target in (*LOOM_TARGETS, *PORTABLE)),)):
        return True
    if parts[0] != "Sources" or len(parts) < 3:
        return False
    relative = Path(*parts[1:])
    return relative.as_posix() in PORTABLE or any((root / relative).exists() for root in (HERE / "Shims", HERE / "Hosts"))


def save(pristine, tree):
    recorded = files.sections(PATCH.read_bytes()) if PATCH.exists() else {}
    kept = []
    for name in sorted(files.listed(pristine) | files.listed(tree)):
        old, new = (path.read_bytes() if path.exists() else None for path in (extended(pristine / name), extended(tree / name)))
        new = new and files.unix_newlines(new)
        if old == new or shimmed(name):
            continue
        try:
            if name not in recorded or not files.fits(old, recorded[name], new):
                recorded[name] = files.difference(pristine.parent, name, old, new)
        except ValueError as error:
            sys.exit(f"cannot record {name}: {error}")
        kept.append(recorded[name])
    PATCH.write_bytes(b"".join(kept))
    print(f"{len(kept)} files in {PATCH.relative_to(REPO)}")


def patch(base, pristine=None, engine=False):
    changes = {}
    for name, section in files.sections(PATCH.read_bytes()).items() if PATCH.exists() else ():
        path = extended(base / name)
        if engine and not extended(base.joinpath(*Path(name).parts[:2])).exists():
            continue
        try:
            changes[path] = files.applied(path.read_bytes() if path.exists() else None, section)
        except ValueError as error:
            sys.exit(f"{PATCH.name} does not apply to {name}: {error}")
    if pristine is not None:
        files.mirror(base, pristine)
    for path, changed in changes.items():
        if changed is not None:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(changed)
        else:
            path.unlink(missing_ok=True)


def stage_client(scratch, output, cache):
    build_base(scratch, cache)
    patch(scratch, output / "base")
    files.mirror(scratch, output / "tree", kept=files.BUILT)
    return output / "tree"


def engine_manifest(modules):
    before, start, after = read(HERE / "Package.swift").partition(ENGINE_MODULES)
    after = after.replace(SERVICES_PACKAGE, SERVICES_PACKAGE + (PACKAGES / "PlatformServices").resolve().as_posix(), 1)
    return before + start + ", ".join(f'"{name}"' for name in sorted(modules)) + after


def check_engine_folder(output):
    manifest = extended(output / "Package.swift")
    taken = [name for name in ("Package.swift", *ENGINE_PARTS) if os.path.lexists(extended(output / name))]
    if taken and not (manifest.is_file() and f'{ENGINE_MODULES}"' in read(manifest)):
        sys.exit(f"{output} holds {taken[0]}, which is not from an earlier --engine: choose another folder")


def stage_engine(scratch, output, cache):
    build_engine(scratch, cache)
    patch(scratch, engine=True)
    write(output / "Package.swift", engine_manifest(os.listdir(scratch / "Sources")))
    for name in ENGINE_PARTS:
        files.mirror(scratch / name, output / name, kept=files.BUILT)
    return output


def main():
    parser = argparse.ArgumentParser(description="Stage the portable Telegram client sources")
    parser.add_argument("output", type=Path)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--save", action="store_true", help="record edits made in the staged tree as Patches/client.patch")
    modes.add_argument("--engine", action="store_true", help="stage only the engine as a Swift package, for TELEGRAM_ENGINE")
    options = parser.parse_args()
    output = options.output.resolve()
    tree = output / "tree"
    cache = output / "cache"
    pristine = output / "base"
    if options.save:
        if not pristine.is_dir() or not tree.is_dir():
            sys.exit(f"{output} has no staged tree: run stage.py without --save first")
        save(pristine, tree)
        return
    for tool, hint in TOOLS.items():
        if shutil.which(tool) is None:
            sys.exit(f"{tool} is not on PATH: {hint} and open a new terminal")
    check_paths(REPO, output, tempfile.gettempdir())
    if options.engine:
        check_engine_folder(output)
    cache.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=extended(output), ignore_cleanup_errors=True) as scratch:
        base = Path(scratch) / "a"
        base.mkdir()
        staged = (stage_engine if options.engine else stage_client)(base, output, cache)
    print(staged)


if __name__ == "__main__":
    main()
