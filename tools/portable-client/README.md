# Portable client

This folder builds the real Telegram client for Windows, Linux and macOS with SwiftPM: the engine (Postbox, TelegramCore and the Rust MTProto engine) and an app that shows the repository's own Loom documents for sign-in, the chat list with folders, the archive and forum topics, search, settings with their own search, profiles and a chat. It uses the sources in `submodules/telegram-ios` and never edits them. Tracking issue: [#1244](https://github.com/TelegramMessenger/telegram-macos/issues/1244).

## Build

`stage.py` and `package.py` need Git, Swift and Python 3.10 or newer and run the same way on Windows, Linux and macOS. To build only a package, go to [Package](#package) after the third command. The submodules need their history, so don't fetch them with `--depth`.

```sh
git submodule update --init -- packages/Loom submodules/telegram-ios
git -C submodules/telegram-ios submodule update --init -- third-party/mtproto-engine third-party/libvpx/libvpx
python3 -B tools/portable-client/stage.py <folder>
cd <folder>/tree
cargo build --release --manifest-path native/Cargo.toml
cargo build --release --lib --manifest-path host/media/Cargo.toml
cargo build --release --lib --manifest-path playback/Cargo.toml
(cd host/gpui && cargo rustc --locked --release --lib --crate-type cdylib --features capture)
CLIENT_NATIVE_LIBRARY=$PWD/native/target/release LOOM_HOST_LIBRARY=$PWD/host/gpui/target/release CLIENT_MEDIA_LIBRARY=$PWD/host/media/target/release CLIENT_PLAYBACK_LIBRARY=$PWD/playback/target/release swift build
```

On x86-64 the build of `playback` needs `nasm` on `PATH`, on a Mac with an Intel processor from `brew install nasm`, and stops without it. `playback/h264` compiles the H.264 decoder from `core-xprojects/OpenH264/source`, and its fast code for x86-64 is written for that assembler. ARM64 doesn't need it.

Run the `cargo` commands inside the tree: its `.cargo/config.toml` lets the `aes` crate use the AES instructions of ARM64 processors. The crate checks the processor at run time and uses its software code if the instructions are missing. Your own Rust flags, for example in `RUSTFLAGS`, override the flags in that file, so add `--cfg aes_armv8` to them. On ARM64 Linux and macOS the build stops without the flag. On Windows ARM64 the crate can't detect the instructions yet and always uses the software code.

`host/gpui` is Loom's window library. On Windows also copy `loom_gpui.dll.lib` to `loom_gpui.lib` in its release folder, and put `loom_gpui.dll` next to `ClientApp.exe`.

The Loom sources come from the commit in `LOOM_COMMIT` (`stage.py`), not from the `packages/Loom` checkout, so the client and the Mac app can move to a new Loom separately.

A public checkout gets its sources with other commands: the pinned commit of `submodules/telegram-ios` is not public, and the branch `loom-macos-pin` holds the newest public sources. Run these instead of the two `git submodule` lines, on Windows too. They need no SSH key:

```sh
git config submodule.packages/Loom.url https://github.com/TelegramMessenger/Loom.git
git submodule update --init -- packages/Loom
git clone --filter=blob:none --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git submodules/telegram-ios
git -C submodules/telegram-ios submodule update --init -- third-party/mtproto-engine third-party/libvpx/libvpx
```

On Linux install a C compiler, on x86-64 also `nasm`, and the development packages of ALSA (`libasound2-dev`), fontconfig, Wayland, X11-xcb, xcb-randr, xcb-xfixes, xkbcommon and xkbcommon-x11, plus a Vulkan driver (`mesa-vulkan-drivers` draws without a GPU). Tested on Ubuntu 24.04 with Swift 6.2.3.

Four groups of sources are not in Git: `FlatSerialization`, the Lean sync core and its bindings for TelegramCore and Postbox. `stage.py` copies them from `submodules/telegram-ios` when they were generated there, and otherwise makes them in `<folder>/cache` with flatc 24.12.23 and Lean 4.36.0. It uses the ones on `PATH` (for Lean also `LEAN_TOOLCHAIN` and elan's) or downloads the official releases and checks their SHA-256. Lean is a 0.9 GB download and 2.6 GB unpacked; `<folder>/cache/lean-4.36.0` can go once the tree is staged. There is no download for macOS, and none of flatc for Linux on ARM64: install them there or generate the sources in the submodule.

Set `TELEGRAM_API_ID` and `TELEGRAM_API_HASH` before staging a public checkout. Without them the client only shows `--sample`.

### Windows x64 and ARM64

Everything runs in PowerShell on the machine itself. No Mac, Linux machine, WSL, `rsync` or `patch` is involved, and the checkout can have any `core.autocrlf` and `core.symlinks` setting: the staged sources are the same, byte for byte, as on Linux. Only the two bubble pictures in `app/assets/media` can be compressed differently, because that depends on the zlib in Python. Install, all for the machine's own processor:

- Visual Studio 2022 or newer, or its Build Tools, with the C++ build tools and a Windows SDK. On ARM64 add the C++ ARM64 build tools.
- Swift 6.2 from [swift.org](https://www.swift.org/install/windows/).
- Rust 1.96.1 or newer from [rustup.rs](https://rustup.rs) with its default `x86_64-pc-windows-msvc` or `aarch64-pc-windows-msvc` toolchain.
- On x64 also [NASM](https://www.nasm.us). Add its folder, usually `C:\Program Files\NASM`, to `PATH`.

```powershell
git submodule update --init -- packages/Loom submodules/telegram-ios
git -C submodules/telegram-ios submodule update --init -- third-party/mtproto-engine third-party/libvpx/libvpx
python -B tools\portable-client\stage.py C:\client
cd C:\client\tree
python -B package.py C:\client\Telegram-windows-x64 --smoke
```

Keep `<folder>` short: Swift and Cargo add long paths below it. Swift for Windows fails on paths with accents or non-Latin letters, so the checkout, `<folder>` and `TEMP` must not have any. If Git can't check out a submodule, run `git config --global core.longpaths true`.

## Engine for the repository's packages

`stage.py --engine <folder>` stages only the engine: Postbox, TelegramCore, SwiftSignalKit, TelegramApi, the modules and shims they need and the sources of the Rust library. The folder is a Swift package of its own. The packages `FoundationUtils`, `InstantPageRendering` (its `InstantPageCore`), `Localization`, `InAppSettings`, `ThemeSettings`, `TelegramMediaResources`, `SharedCore` and `ChatMessageContent` (its `EmojiAnimations`) take these modules from it on Linux and Windows when `TELEGRAM_ENGINE` holds the folder's absolute path:

```sh
git submodule update --init -- submodules/telegram-ios
git -C submodules/telegram-ios submodule update --init -- third-party/mtproto-engine
python3 -B tools/portable-client/stage.py --engine <folder>
export TELEGRAM_ENGINE=<folder>
swift build --package-path packages/SharedCore
swift build --package-path packages/Localization
swift build --package-path packages/InAppSettings
swift test --package-path packages/FoundationUtils --filter FoundationUtilsTests
```

In PowerShell set it with `$env:TELEGRAM_ENGINE = "<folder>"`. A public checkout gets `submodules/telegram-ios` as described in [Build](#build).

- Without the variable the packages stop with a message that names it. `FoundationUtils` still builds then, without `FileDownloadSignal.swift` and `ResourcesQueue.swift`, and so do `InstantPageCore`, without its `Article` folder, and `EmojiAnimations`, without the files its `Package.swift` excludes, so their parser tests need no engine.
- Building a package needs no Rust. A program or test that links Postbox or TelegramCore also needs `cargo build --release --manifest-path native/Cargo.toml` first, run inside the folder because of its `.cargo/config.toml`, and ALSA on Linux. `CLIENT_NATIVE_LIBRARY` names another folder for that library.
- The engine takes `PlatformServices` from this checkout's `packages`, so each checkout needs an engine folder of its own.
- Run the command again after the submodule or this folder changed. It updates the engine and keeps `<folder>/cache` and the builds. It refuses a folder that already holds another package. The patch is applied to the engine's files only, and `--save` works only with a full tree.
- On macOS the packages use the submodules and ignore the variable. `LOOM_PORTABLE=1 swift package describe` shows the Linux and Windows graph there.
- The image `swift:6.4.4-noble` has no Python: run `apt-get update && apt-get install -y python3` in it first, and `git config --global --add safe.directory '*'` if the checkout belongs to another user.

## Package

`python3 package.py <new folder>` in the tree does all of this in release mode, collects a folder that runs on a machine without Swift and packs it beside that folder. A release build takes 5 to 25 minutes, most of it in the generated API module.

- **Windows** makes `<new folder>.zip` with the Swift and Visual C++ runtimes inside. Unpack it anywhere and start `ClientApp.exe`. There is no installer and nothing needs administrator rights.
- **Linux** makes `<new folder>.tar.gz`. Unpack it and start `Telegram`; from then on it is in the applications menu. The third-party libraries are in `lib`; the machine provides glibc 2.39 or newer (Ubuntu 24.04, Debian 13, Fedora 40) and a Vulkan driver. `Telegram` uses the machine's ALSA library, which knows its sound server, and the bundled one only when there is none.

It also compiles the screens in `app/fixtures` to `.loomb` files beside their `.loom` sources, and the client loads those, so nothing is compiled when a screen opens. Delete the `.loomb` of a screen to run an edited source. A staged tree has none and always compiles the sources.

`--smoke` unpacks the finished package into a temporary folder, starts it with `--sample --wait 10 --shot` (on Windows with only the system folders on `PATH`) and fails when the screenshot is missing or blank. On Windows `package.py` also checks that every program and library in the package is built for the machine's processor and that each DLL they import is in the package or part of Windows, and names the one that is missing.

The package holds the folder's name as its top folder, so name it like `Telegram-linux-arm64`. It is built for the machine's own processor and isn't signed.

## Run

```sh
ClientApp --root <folder>             # signs in on the test servers and keeps its data in <folder>
ClientApp --root <folder> --sample    # a made-up local database, no network
```

`ClientApp` looks for the `app` folder of the staged tree beside itself or above it; `--documents <tree>/app/fixtures` points at it. The LoomDesktop options `--size`, `--theme Night`, `--shot out.png`, `--click x,y`, `--type text`, `--key enter`, `--select x,y,x2,y2,1` (a mouse drag) and `--wait seconds` work too.

The window follows the light or dark theme of the system while it runs; `--theme Day` or `--theme Night` keeps one. When the settings portal of a Linux desktop has no preference, the theme comes from the Plasma, Xfce or GTK settings files. Country names and the language named to Telegram follow the language of the system, dates and numbers also its region: the regional format of Windows and `LC_TIME` on Linux. The client's own texts are English.

Links can stand among the options, and every argument after `--` is one: `ClientApp --root <folder> "tg://resolve?domain=durov"`. Links that name a chat, a message, an invite, a shared folder or a proxy, with `tg://` or on t.me, telegram.me and telegram.dog, open in the window, and so do those clicked inside it. An invite shows the app's preview of the group or channel, a folder asks first and a proxy shows the app's sheet with its server. Nothing is joined or saved before you confirm it. Other web, mail and phone addresses go to the system, anything else is refused. A second start with the same `--root` hands its links to the open window and ends. On Linux they go through a socket in `<root>/instance`. The client keeps that folder at mode 0700 and doesn't use one that belongs to somebody else, so only the same user can reach the socket.

A client started without `--root`, `--sample`, `--walk` and `--shot` registers itself for `tg://`, so a click in the browser reaches the open window or starts the client: on Linux with a desktop entry and `mimeapps.list` in the user's folders, on Windows below `HKEY_CURRENT_USER\Software`. It takes the links from another program once. A program that takes them back later, or that the user chooses, keeps them. A client from a Linux package, which has `app/icon.png` beside it, also appears in the applications menu with this entry from its first start on. The entry follows the folder when it moves and the client starts again, and hides when the folder is deleted.

`--walk 20` opens the first 20 chats one after another in the real window, scrolls each back a few pages and quits. It marks nothing as read and logs only row counts, times and the longest stall of the main thread, so it is the way to check a build on a real account.

Warnings go to `<root>/logs` and to the error output if there is one: a windowed program started from Explorer or a scheduled task has none.

## Write a message

The text field takes input methods, selection, undo and paste from the window host. On Linux and Windows copied files, or a copied picture without any text, wait above the field like dropped files; every other field takes text only. `ClientComposer` keeps the formatting in a [DesktopTextEditor](../../packages/PlatformServices/Sources/PlatformServices/DesktopTextEditor.swift) and uses the rules of the Mac composer (`packages/InputView`). Markdown still works. A message that is edited keeps its formatting, and undo brings formatting back too. One undo takes back a run of typed characters, or of deleted characters and words. A new line, a paste, a composed word and a move of the caret end the run. New text takes the formatting of the character before the caret or the selection. A link grows only when you type inside it.

| Keys (Command instead of Ctrl on macOS) | Formatting |
|---|---|
| Ctrl+B, Ctrl+I, Ctrl+U | bold, italic, underline |
| Ctrl+Shift+X, Ctrl+Shift+M, Ctrl+Shift+P | strikethrough, monospace, spoiler |
| Ctrl+Shift+N | none |

"Settings" in the menu of the text field holds "Auto-Detect Dates". It is off at first, as in the Mac app. When it is on, a date with a time in a message to a person, such as "tomorrow at 18:30", is sent as a date. The client itself still shows such a date as plain text.

Every paragraph starts at the edge its language starts at, and the Left and Right keys follow the writing direction of the paragraph.

## Calls

Voice calls need the call engine, tgcalls with WebRTC, as one shared library called `call_engine`. Name its folder in `CLIENT_CALLS_LIBRARY` (an absolute path) for `swift build`, `swift test` and `package.py`, which puts the library beside the program. On Windows also have it on the `PATH` for the tests. Without the variable the client builds without calls: the call button doesn't show, and a press on a call in a chat says that calls are unavailable.

On Linux `calls.py` builds it ([Calls/README.md](Calls/README.md)); the folder is `<folder>/<arch>/lib`. For Windows there is no build script yet ([#2838](https://github.com/TelegramMessenger/telegram-macos/issues/2838)): the library is made of `packages/TelegramCallsCore/Sources/CCallEngine` and tgcalls, with `CALL_ENGINE_BUILD` defined for the three C++ files, and exports only the functions of `include/call_engine.h`. To check a library, run `swift test --filter CallLoopbackTests`: two calls in one process connect and compare the tones they hear, without a sound device.

`ClientCall` follows the Mac app's own rules (`CallStep` and `callTone` in [CallState.swift](../../packages/TelegramCallsCore/Sources/TelegramCallsCore/CallState.swift)). `ClientCalls` places calls from a chat, a profile or an earlier call, answers them, and shows the app's documents `call.peer` and `calls.navigationbar`. The client has one window, so the call covers it. The arrow or Escape goes back to the chats, and the bar above the chat brings the call back. The app's `LoomAppDataCallDevices` answers the call settings, and a device chosen there, plugged in or unplugged reaches the running call.

`ClientGroupCall` shows video chats and conference calls with the app's document `calls.groupcall`. The call itself is the app's `GroupCallSession`, and `GroupCallRoom` answers the document, both compiled as they are from `TelegramCallsCore` and `GroupCallScreenUI`. You join from the button in the header of a chat with a running video chat, from a conference call message, by answering a ringing invitation, or from a `t.me/call` link. A one-to-one call that the other side turns into a conference moves there by itself.

The rules are in `GroupCallRoom`, which the Mac uses too: which videos are asked for and in what quality (the document says how large each tile is), who can be invited, which reactions are offered, and what happens when a camera fails. The client only draws the pictures (`ClientRoomVideo`), opens the pickers and plays the sounds. A video isn't requested while the call is hidden. Your camera is the one chosen behind the gear. On Linux the desktop's own dialog chooses the shared screen.

## Test

`swift test` in the tree, with the same variables as `swift build`, runs `ClientAppTests`, `ClientDownloadsTests`, `ClientSessionTests` and `ClientUploadsTests` on Windows and Linux. On Windows put `host/gpui/target/release` on the `PATH` first.

On macOS `python3 run_tests.py` in the tree builds once and runs all test classes in four processes, each with its own temporary and home folders. It balances them by the times of the last run and fails if a process fails or crashes, or if a listed test doesn't run exactly once. `--skip-build` reuses the last build.

`python3 -B tools/portable-client/check.py <folder>` does all of this in one go on the three systems: it stages the tree, builds the Rust libraries, the client and its tests in debug mode, and runs the tests. `--jobs 6` limits the processor use. Run it on Linux and on Windows after `LOOM_COMMIT`, a submodule or a package that `stage.py` takes has moved. A Mac build doesn't notice a call that Windows lacks, nor code that stops the Windows compiler.

A real window drains only the main dispatch queue, not the run loop, so use `ClientTimer` and never `Foundation.Timer`. `--shot` pumps the run loop too and hides the difference.

## Parts

| Path | What it is |
|---|---|
| `stage.py` | Copies the sources, renames POSIX calls to the portable layer, generates the pure-Swift API and applies the patch. `--engine` does this for the engine alone |
| `files.py` | Copying, mirroring, unpacking and patching with the same result on every system |
| `generated.py` | Makes the sources that are not in Git with flatc and Lean |
| `package.py` | Builds in release mode, packs and checks the package |
| `calls.py`, `Calls/` | Builds the call engine for Linux x64 and arm64: `libcall_engine.so` with tgcalls, WebRTC M159 and OpenSSL 3.5.10, with clang 18 in release mode, in 4 to 16 minutes. [Calls/README.md](Calls/README.md) has the packages and every version and flag |
| `Patches/client.patch` | Edits to telegram-ios sources that Windows and Linux need |
| `Shims/` | Portable replacements for Apple and ObjC modules |
| `native/` | One Rust library: the MTProto engine, its TLS connections and web proxies (`src/carriers`), the CommonCrypto functions we use, gzip, big numbers, sound output and, on Linux and Windows, the microphone. `cargo test --manifest-path native/Cargo.toml` in the tree runs every kind of proxy against servers on the same machine |
| `Hosts/ClientSession` | Account manager, storage key and sign-in |
| `Hosts/ClientApp/ClientServices.swift` | Puts the services of the system under the client before the window opens: the sandboxed helpers first, on Linux then `LinuxPlatform` from Loom's `LinuxPortal`, which `stage.py` copies as a target of its own (`DESKTOP_TARGETS`) |
| `Hosts/ClientApp` | The window: hosts the Loom documents, binds their library functions to the engine, runs search, settings and the message and chat menus from their own documents and draws nothing itself except the QR code and media |
| [`TelegramEngineBackend`](../../packages/TelegramCoreBackend/Sources/TelegramEngineBackend) | The engine reads and writes of the Mac app, linked as a module instead of copied file by file. Sign-in, sessions, two-step verification, folders, the server configuration and the invite links of a real account use it. What needs a window comes in through `LoomAppDataAccountHooks`. The wallet and the assistant are not part of it |
| `packages/ChatUI/Sources/ChatPollRules`, `Hosts/ClientApp/ClientReactions.swift`, `ClientKeyboard.swift` | The rules of polls, reactions and bot buttons without any drawing: what a tap does, results and their marks, which reactions can be added, the frames of the keys. `ClientInteractions.swift` sends the votes, reactions and button presses |
| `Hosts/ClientApp/ClientPolls.swift` | Making a poll with `poll.new.loom` and its voters with `poll.results.loom`. The rules that turn a draft into a poll and load the voters are the app's own files `NewPollDraft.swift`, `NewPollModel.swift` and `LoomAppDataPollVoters.swift` |
| `Loom/client.attach.loom` | The menu of the paper clip: the rows and rules of `chat.input.attach.menu.logic.loom` |
| `Hosts/ClientApp/ClientCalls.swift`, `ClientCall.swift`, `ClientGroupCall.swift`, `ClientTones.swift` | Voice calls: the call and its engine, the call screen and bar, group calls, and the tones and short sounds |
| `Hosts/ClientDownloads` | Received files: safe file names, download states over `MediaBox`, copies in the download folder, Save As and Show Folder through `Platform.current` |
| `Hosts/ClientUploads` | Files to send: the picker through `Platform.current`, private copies, photos re-encoded in the image helper, MP4 videos inspected by the playback helper, messages and upload states |
| `Loom/client.window.loom` | The window's own layout: chat list and its folder tabs, chat, composer, pages, dialogs and menus |
| `Loom/client.general.loom` | The icon of a forum's General topic. The other topics use `theme.topic-icon.loom` or their custom emoji |
| `Loom/families/window.loom` | Prelude components this client draws differently from the Mac app: check marks, the chips of a peer picker, and rows and buttons that highlight under the pointer. Families load by name and the last one wins, so this name must sort after the shared families |
| `Loom/client.seek.loom`, `Loom/client.seek.field.loom` | The search bar of a chat: the row of `chat.header.part.search.loom` and the field in it. `ClientChatSearch.swift` asks `chat.header.search-policy.loom` which result comes next |
| `Loom/client.service.loom` | The service messages that `chat.service.presentation.loom` leaves to other views: gifts, offers, prizes and calls |
| `Loom/client.profile.loom` | The profile of a person, group or channel, built from the info card of `peer.info.card.loom` |
| `Hosts/ImageDecodeHelper`, `Hosts/CLoomMedia` | The sandboxed image decoder, which also makes the JPEG of a photo to send: [ImageDecodePortable](../../packages/ImageDecodePortable) over `loom_media` |
| `playback/`, `Hosts/MediaPlaybackHelper`, `Hosts/CLoomPlayback` | The sandboxed player: a Rust crate that decodes TGS, GIF, WebM (VP9 with alpha), MP4 (H.264 with AAC, ALAC, FLAC, MP3 or Opus sound), Ogg Opus and MP3, linked only into `MediaPlaybackHelper`. `playback/vp9` compiles the VP9 decoder of the libvpx that Telegram-iOS pins, with its NEON, SSE2, SSSE3 and AVX2 C code selected for the processor at run time, and without its assembly and threads |
| `Hosts/MediaPlayback` | `PlaybackSession`: serves byte ranges of one file to the helper and receives frames and samples. A video comes as I420 planes with its colour matrix and the way it was filmed, the rest as RGBA |
| `Hosts/ClientApp/ClientFilm.swift` | Plays the frames. `ClientVideoSurface` is the client's `PlatformVideoSurface`: it takes planes from any thread, keeps only the newest frame and turns it into a Loom image when the window draws |
| `Hosts/ClientProbe` | Command-line client that signs in on the test servers, prints the chat list and sends a message |

## Change a patched file

Edit it in `<folder>/tree`, then record it and stage again:

```sh
python3 -B tools/portable-client/stage.py --save <folder>
python3 -B tools/portable-client/stage.py <folder>
```

`--save` compares with the unpatched copy in `<folder>/base`, so stage once before editing. It leaves the parts of the patch that still give the tree's files as they are. Edit shims, hosts and `Package.swift` here, not in the tree.

Tests of the scripts: `python3 -B -m unittest discover -s tools/portable-client -p 'test_*.py'`.

## Limits

- On Linux `Platform.current` is Loom's `LinuxPlatform`, the same one that LoomDesktop uses. It answers with the system for links, files, folders, previews of files, file panels, notifications, the clipboard, the installed fonts, displays, the cursor, sounds, the theme and reduced motion, the idle time, media controls, the location, the camera permission, passkeys on a security key, memory pressure, the battery, the network state and the memory and processor time of the client. Sounds, media controls, the location, the camera and the previews are there, but nothing in the client asks for them yet. A service whose program is missing stays the portable fallback. If the desktop portal needs more than half a second to answer, the window opens first and the services follow; if it doesn't answer at all, only the network state is still asked for.
- On Windows `Platform.current` answers with the system for links, files, folders, file panels, the clipboard, displays, the theme, the idle time and the network state. The other services are still the portable fallback. Moving files to the recycle bin fails.
- Copy Media in the message menu puts a photo into the clipboard as a picture of at most 2048 pixels per edge and as a file with the bytes of the original. Videos and other files can't be copied yet, and there is no entry for them. On Windows other programs get the file only.
- Traffic goes over TCP or, where that is blocked, over HTTP or TLS to the servers of Telegram Web. It can go through a SOCKS5, MTProxy (also with a fake TLS secret) or web proxy. Set one up in Settings (Edit, then Proxy) or, when Telegram can't be reached, with the button on the sign-in page. The list there asks Telegram for an answer through every server and shows the time. While the server in use doesn't work, the window says why and asks again every five seconds.
- The system checks every TLS certificate, and no setting turns that off. A web proxy's page is only searched for its token: none of its code runs.
- The storage key is protected with DPAPI on Windows. On Linux the Secret Service (GNOME Keyring, KWallet) keeps it and `storage.key` only names the entry, so a copy of the folder can't be opened without the keyring. A key from an older build moves there at the next start. Without a keyring the log says so and the key stays in a file only the user can read, as on macOS and with `--sample`. `ClientProbe` doesn't use the keyring.
- Media bytes are decoded only in helper processes that `ProcessIsolatedBackend` starts in the platform sandbox (seccomp and Landlock on Linux, an AppContainer on Windows). `ImageDecodeHelper` turns photos, stickers and thumbnails into RGBA of at most 2048 pixels per edge. It also reads the QR codes of a picture, which nothing shows until the gallery is connected. `MediaPlaybackHelper` returns frames and samples of animated and video stickers, custom emoji, GIFs, videos, round videos, voice messages and music. With calls on Linux, `CallPartsService` reads the parts of group call broadcasts. Keep them beside `ClientApp`.
- On Windows the first helper launch lets application packages read the helper and the DLLs beside it, so the app runs from any folder its user owns. In a session without a visible desktop, such as SSH, it also lets them read the attributes of that session's window station, which Windows needs to load `user32.dll`. If the user can't change the folder's permissions and packages can't read it (Program Files is fine), media stays unavailable. This happens when an administrator unpacked the folder for another user; there run `icacls <folder> /grant *S-1-15-2-1:(OI)(CI)(RX)` once as administrator. The log then says `unavailable` for every picture.
- Foundation for Windows finds the time zone only when Windows is in English, so the client looks it up at start (`Shims/ClientPlatform/windows.c`). The five zones listed there end the app when they become Foundation's default, so they get a fixed offset. The list is complete for Swift 6.2.3: check it again when you update Swift, because other ICU versions return other names.
- At most 16 animations are open at once, each closes a second after it leaves the screen, and decoded pictures stay under 96 MB. A video sticker shows its thumbnail when it is damaged or over 4 MB, 512 pixels per edge, 900 frames or 128 frames of 512 by 512 in total pixels. In chat history, single-colour custom emoji inside a message take the colour of the surrounding text or link. Large standalone emoji and reactions keep the file's colour. Videos play inside the chat: the gallery and the player bar are not connected. Without a sound device playback follows the clock.
- Message rows are laid out in `ClientBubble.swift` for the shared row painter: text with entities, replies, forwards, quotes, code, service messages, photos, videos, stickers, voice, music, files, polls, reactions and the buttons of bots. Calls show as the app's call card (`chat.call.presentation.loom`), and a press on one calls back. Other media shows as a label. This file goes away when `ChatDrawnRows` builds without AppKit.
- Polls and quizzes can be made, voted in, retracted and stopped, and a public one shows who voted. New ones take text only: pictures, files, stickers, places and custom emoji can't be put into them yet. The pictures, countdown and answers added by members of received polls are not shown. Reactions are added and removed with a click on the chip or from the message menu, paid ones can only be seen. Bot buttons that ask for a password, a payment, a location, a chat or a web app are dimmed. In `--sample` the chat Lake Weekend has all of them and answers without a server.
- The microphone is captured on Windows (`ClientMicrophone.swift` for `WindowsMicrophone`), but nothing records with it yet. To check a real one, run `ClientMicrophoneTests` with `CLIENT_MICROPHONE=1`.
- On Linux the microphone is recorded through the PulseAudio protocol, which PipeWire answers too (`pipewire-pulse`), and nothing records with it yet either. It never takes the monitor of a speaker from the server, and an unplugged microphone ends the recording. Without a sound server it records from ALSA: the default card, or the chosen card and device. `CLIENT_MICROPHONE_RECORDING=<file> swift test --filter ClientMicrophoneTests` records ten seconds of the default microphone into the file (16 bit, 48 kHz, mono) and checks their length and that they are not silent.
- A click on a received file downloads it, a second click stops it, and the finished file is copied to the download folder. On Windows every saved file is marked as downloaded, so Windows warns before it runs. Save As in the message menu works for every photo and file that isn't copy protected. File rows have no thumbnails and files are never opened from the chat.
- Photos, videos and files are attached with the paper clip, by dropping them on the chat or, on Windows, by pasting them. They wait above the text field and are sent in order, the first one with the text as its caption. The paper clip needs file panels; without them it says to drop the files. JPEG, PNG and still WebP pictures go as photos of at most 1280 pixels per edge without their metadata, unless they are picked as files. When such a picture is too large or damaged for that, the client asks before it attaches the original as a file. When dropped or picked as media, compatible H.264 MP4 videos with optional mono or stereo AAC-LC audio go as videos. The playback helper checks the container, track metadata and first frame and produces a JPEG thumbnail. The client sends the original MP4 unchanged, including its metadata. It marks a video streamable only when the movie index precedes the media data. Other formats, videos the helper cannot verify and anything picked as a file go as documents. Consecutive photos and videos form albums of up to ten. A click on the progress ring cancels the upload. Video conversion, pasting files and pictures on Linux and macOS, secret chats and replacing the media of a sent message are not connected.
- While you type, the client suggests the members of a group after `@`, bot commands after `/`, used hashtags after `#`, emoji for a word or after `:`, and stickers for a single emoji. The list is the app's `chat.inputcontext.loom`, filled by `ClientSuggestions.swift`. Results of inline bots, quick replies and the hashtags of a channel are not connected.
- A right click on the send button opens `chat.input.send.menu.loom`: a message goes without sound, when the other person comes online or at a time chosen in `app.date_picker.loom`, and in Saved Messages it becomes a reminder. The clock beside that button shows while the chat has scheduled messages and opens their list, where a message is sent now, moved to another time, edited or deleted and a new one asks for its time first (`ClientSchedule.swift`). Moving several messages at once, message effects and dictation are not connected.
- The folder bar above the chats or on the left counts unread chats. Switch its position in Settings → Chat Folders. Archived Chats and the topics of a forum open in place of the chat list, each list keeps its position, and every topic has its own messages, draft, attached files, read mark and typing. Topics can be pinned, muted, closed and deleted. Folders are created, edited, reordered and deleted in Settings and from the menu of a tab; they are shared by invite links, added from such a link and left with their chats. Sending an invite link to a chat is not connected. The button above the topics creates one, and the page of a topic (a click on its name above the messages) shows its link and shared media and opens the editor. Both use `forum.topic.loom`, whose icons come from `entertainment.emojies.loom` over the installed emoji packs (`ClientTopicPicker.swift`); recently used emoji, the menu and the order of the packs, and the effect behind a chosen icon are missing there. A forum that shows its topics as tabs opens with a bar of tabs above the messages; the button at the start of the bar puts the topics in place of the chat list instead of a column beside the messages. When messages of several topics share a chat, the topic's name stands between them.
- Edit in the menu of a chat and Select in the menu of a message start selecting messages. A click takes a message or one photo of an album, a click with Shift everything in between, and dragging takes what it passes and gives it back on the way back (`chat.history.text-selection.loom`). `chat.input.selection.loom` counts them and offers Delete and Forward as the rights allow. The menu of a selected message is not connected yet. An administrator who deletes messages of others gets the plain question, not the one that also reports or bans their authors.
- Contacts opens beside Settings, lists people as the Mac app does, last seen first. Its + button adds a person by phone number. The text field there has no formatting, so a contact's note is plain text.
- Groups are created from the compose button of the chat list, which is the app's `chatlist.header-control.loom`, and from the menu of a chat with a person (`ClientCreation.swift`), with a photo that Telegram crops to its centre. Stories, channels, secret chats and the groups a bot asks for are not connected, and their items are left out of the compose menu.
- Search finds chats, people and messages with the tabs of `chatlist.search-tabs.loom` and the results of `chatlist.search.loom`, as in the Mac app: photos, videos, links, music, voice messages, GIFs and files, the arrow on a found chat to search only there, and the kind of chat under Messages. Channels and apps list yours and suggested ones, Downloads lists the files that were saved from a chat and are still in the cache, and a hashtag adds a tab for public posts. Posts are searched after a press, as long as free searches are left. Paying for more searches and opening mini apps are missing. The chosen chat has no token in the search field, because the prelude search field has none.
- The search inside a chat opens from its header, and with Ctrl+F on Linux and Windows or Cmd+F on macOS. Enter goes to the older result and Shift+Enter to the newer one. Choosing a sender, searching by tag and the list of all results are not connected there.
- Settings has Privacy and Security with its rules, their exceptions and two-step verification, Active Sessions, Blocked Users and Notifications with a page and a list of exceptions for every category. `ClientAccount.swift` answers their typed bindings from the engine or hands them to `TelegramEngineBackend`, and `ClientPages.swift` keeps the open pages. Passcode, hidden chats, lockdown mode, editing the profile and uploading a sound answer "Unavailable". The switches under "On this device" stay off, because the client shows no notifications yet. A chosen sound is saved but not played, and a chat can't be muted until a date.
- Appearance picks the theme, the accent colour, the text size, the font, the chat background and the night mode, and keeps them in the client's folder. `ClientAppearance.swift` turns the chosen palette into the colours of the window, and `--theme` overrides it for one run. Cloud themes, photo and pattern backgrounds, a background from a file, the interface scale, skins and Your Name Color are not connected, and messages always have bubbles.
- Data and Storage opens Storage Usage, which counts, limits and clears the media of the account, also for one chat. `ClientStorage.swift` answers it with the backend of the Mac app. A click on a media row opens its message, because the client has no gallery, and rows can't be selected by dragging. The page for network usage, the media types of the automatic download and exporting data are not connected.
- A profile shows the facts, the main actions and up to 64 members. Shared media, gifts, stories, editing and administration are missing: `peer.info.page.loom` expects its header and media rows from the Mac host.
- Sending text and files, at once or later, read marks, typing, folders, the archive and forum topics use the engine but haven't been checked against the servers: a real account was only used to restore the session, load the chat list and open and scroll chats.
- When the system says that the network is gone, the open chat shows "waiting for network" and the engine closes its connections. When the network is back, or another one takes its place, the engine connects at once. The state comes from the network monitor of the desktop portal on Linux and from the connectivity hint of Windows 10 (version 2004) or newer. Without an answer the client behaves as if the network were there, and even without a network the engine tries again every 30 seconds. `ClientProbe` has no window host and doesn't follow the network.
- The selected account is online, and the messages on screen are marked as read, only while the window is active and the last input is less than 30 seconds old (`ClientPresence.swift`). The idle time comes from GNOME or the screen saver extension of X11 on Linux and from the last input of the session on Windows. On other Wayland desktops only input in the client's own window counts, and on macOS an active window is enough.
- A link opens the chat and the message it names, `?profile` opens the profile, and `t.me/@id` with a number opens a user the client already knows. A `text` is added to the draft of that chat, a share link (`t.me/share/url`, `tg://msg_url`) waits above the chat list until a chat is chosen, and a `start` parameter shows the Start button of the bot. None of them sends anything by itself. A mini app, a voice chat and the comment below a channel post are left out. Other pages of t.me, such as sticker sets and stories, open in the browser, and their `tg://` form is answered with "Unsupported". So is an invite to a channel with a paid subscription or to a group that its bot lets in through a mini app. When you are in too many groups to join another one, the client only says so: the app's list of inactive channels to leave is not connected. On macOS the client isn't registered for `tg://`, and a second start doesn't find the first one.
- One-to-one calls have voice only: no video or screen sharing. No call has captions or rating. In group calls there are no live streams, no own settings (the gear opens the settings of one-to-one calls), no list of all emoji and no flight of a sent reaction. The preview of a camera in the settings stays empty. Only the account that is open rings. The gear of a call opens the app's `calls.settings` with the devices of `Platform.current.captureDevices`; on Linux it only offers the default microphone and speakers, because WebRTC gives sound devices no ids there.
- On Linux a passkey on a FIDO2 security key signs in, for `telegram.org` and no other domain. The button shows when Telegram offers passkeys and the system gives access to security keys, also before the key is plugged in. The PIN of the key is asked through `pinentry`, and a notification says when to insert or to touch the key. Both name the domain and go away when the window closes. Passkeys on a phone can't be used, and the page that adds a passkey is not connected. On Windows and macOS passkey sign-in is off.
