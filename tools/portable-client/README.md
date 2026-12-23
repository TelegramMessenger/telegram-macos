# Portable client

This folder builds the real Telegram client for Windows, Linux and macOS with SwiftPM: the engine (Postbox, TelegramCore and the Rust MTProto engine) and an app that shows the repository's own Loom documents for sign-in, the chat list, search, settings, profiles and a chat. It uses the sources in `submodules/telegram-ios` and never edits them. Tracking issue: [#1244](https://github.com/TelegramMessenger/telegram-macos/issues/1244).

## Build

```sh
python3 -B tools/portable-client/stage.py <folder>
cd <folder>/tree
cargo build --release --manifest-path native/Cargo.toml
cargo build --release --lib --manifest-path host/media/Cargo.toml
cargo build --release --lib --manifest-path playback/Cargo.toml
(cd host/gpui && cargo rustc --locked --release --lib --crate-type cdylib --features capture)
CLIENT_NATIVE_LIBRARY=$PWD/native/target/release LOOM_HOST_LIBRARY=$PWD/host/gpui/target/release CLIENT_MEDIA_LIBRARY=$PWD/host/media/target/release CLIENT_PLAYBACK_LIBRARY=$PWD/playback/target/release swift build
```

`host/gpui` is Loom's window library. On Windows also copy `loom_gpui.dll.lib` to `loom_gpui.lib` in its release folder, and put `loom_gpui.dll` next to `ClientApp.exe`.

The Loom sources come from the commit in `LOOM_COMMIT` (`stage.py`), not from the `packages/Loom` checkout, so the client and the Mac app can move to a new Loom separately.

On Linux install a C compiler and the development packages of ALSA (`libasound2-dev`), fontconfig, Wayland, X11-xcb, xcb-randr, xcb-xfixes, xkbcommon and xkbcommon-x11, plus a Vulkan driver (`mesa-vulkan-drivers` draws without a GPU). Tested on Ubuntu 24.04 with Swift 6.2.3.

On Windows, stage on a Mac or Linux machine, copy `<folder>/tree` over, and build there with Swift 6.2 and the MSVC Rust toolchain. The first build takes about ten minutes, mostly the generated C of the sync core.

## Package

`python3 package.py <new folder>` in the tree does all of this in release mode, collects a folder that runs on a machine without Swift and packs it beside that folder. A release build takes 5 to 25 minutes, most of it in the generated API module.

- **Windows** makes `<new folder>.zip` with the Swift and Visual C++ runtimes inside. Unpack it anywhere and start `ClientApp.exe`. There is no installer: nothing needs administrator rights or the registry.
- **Linux** makes `<new folder>.tar.gz`. Unpack it and start `Telegram`. The third-party libraries are in `lib`; the machine provides glibc 2.39 or newer (Ubuntu 24.04, Debian 13, Fedora 40) and a Vulkan driver. `Telegram` uses the machine's ALSA library, which knows its sound server, and the bundled one only when there is none.

The package holds the folder's name as its top folder, so name it like `Telegram-linux-arm64`. It is built for the machine's own processor and isn't signed.

## Run

```sh
ClientApp --root <folder>             # signs in on the test servers and keeps its data in <folder>
ClientApp --root <folder> --sample    # a made-up local database, no network
```

`ClientApp` looks for the `app` folder of the staged tree beside itself or above it; `--documents <tree>/app/fixtures` points at it. The LoomDesktop options `--size`, `--theme Night`, `--shot out.png`, `--click x,y`, `--type text`, `--key enter`, `--pull x,y,x2,y2` (a mouse drag) and `--wait seconds` work too.

`--walk 20` opens the first 20 chats one after another in the real window, scrolls each back a few pages and quits. It marks nothing as read and logs only row counts, times and the longest stall of the main thread, so it is the way to check a build on a real account.

Warnings go to `<root>/logs` and to the error output if there is one: a windowed program started from Explorer or a scheduled task has none.

## Test

`swift test` in the tree, with the same variables as `swift build`, runs `ClientAppTests` and `ClientDownloadsTests` on Windows and Linux. On Windows put `host/gpui/target/release` on the `PATH` first.

A real window drains only the main dispatch queue, not the run loop, so use `ClientTimer` and never `Foundation.Timer`. `--shot` pumps the run loop too and hides the difference.

## Parts

| Path | What it is |
|---|---|
| `stage.py` | Copies the sources, renames POSIX calls to the portable layer, generates the pure-Swift API and applies the patch |
| `Patches/client.patch` | Edits to telegram-ios sources that Windows and Linux need |
| `Shims/` | Portable replacements for Apple and ObjC modules |
| `native/` | One Rust library: the MTProto engine, the CommonCrypto functions we use, gzip, big numbers and sound output |
| `Hosts/ClientSession` | Account manager, storage key and sign-in |
| `Hosts/ClientApp` | The window: hosts the Loom documents, binds their library functions to the engine, runs search, settings and the message and chat menus from their own documents and draws nothing itself except the QR code and media |
| `Hosts/ClientDownloads` | Received files: safe file names, download states over `MediaBox`, copies in the download folder, Save As and Show Folder through `Platform.current` |
| `Loom/client.window.loom` | The window's own layout: chat list, chat, composer, pages, dialogs and menus |
| `Loom/client.profile.loom` | The profile of a person, group or channel, built from the info card of `peer.info.card.loom` |
| `Hosts/ImageDecodeHelper`, `Hosts/CLoomMedia` | The sandboxed image decoder: [ImageDecodePortable](../../packages/ImageDecodePortable) over `loom_media` |
| `playback/`, `Hosts/MediaPlaybackHelper`, `Hosts/CLoomPlayback` | The sandboxed player: a Rust crate that decodes TGS, GIF, MP4 (H.264 and AAC), Ogg Opus and MP3, linked only into `MediaPlaybackHelper` |
| `Hosts/MediaPlayback` | `PlaybackSession`: serves byte ranges of one file to the helper and receives frames and samples |
| `Hosts/ClientProbe` | Command-line client that signs in on the test servers, prints the chat list and sends a message |

## Change a patched file

Edit it in `<folder>/tree`, then record it and stage again:

```sh
python3 -B tools/portable-client/stage.py --save <folder>
python3 -B tools/portable-client/stage.py <folder>
```

`--save` compares with the unpatched copy in `<folder>/base`, so stage once before editing. Edit shims, hosts and `Package.swift` here, not in the tree.

## Limits

- Traffic goes over TCP, directly or through a SOCKS5 or MTProxy server. Set one up in Settings (Edit, then Proxy) or, when Telegram can't be reached, with the button on the sign-in page. Web proxies and the TLS and HTTP carriers are off.
- The storage key is protected with DPAPI on Windows. On Linux and macOS it is a file only the user can read.
- Media bytes are decoded only in two helper processes that `ProcessIsolatedBackend` starts in the platform sandbox (seccomp and Landlock on Linux, an AppContainer on Windows). `ImageDecodeHelper` turns photos, stickers and thumbnails into RGBA of at most 2048 pixels per edge. `MediaPlaybackHelper` returns frames and samples of animated stickers, custom emoji, GIFs, videos, round videos, voice messages and music. Keep both beside `ClientApp`.
- On Windows the first helper launch lets application packages read the helper and the DLLs beside it, so the app runs from any folder its user owns. In a session without a visible desktop, such as SSH, it also lets them read the attributes of that session's window station, which Windows needs to load `user32.dll`. If the user can't change the folder's permissions and packages can't read it (Program Files is fine), media stays unavailable. This happens when an administrator unpacked the folder for another user; there run `icacls <folder> /grant *S-1-15-2-1:(OI)(CI)(RX)` once as administrator. The log then says `unavailable` for every picture.
- At most 16 animations are open at once, each closes a second after it leaves the screen, and decoded pictures stay under 96 MB. VP9 video stickers show their thumbnail. Single-colour custom emoji keep the file's colour. Videos play inside the chat: the gallery and the player bar are not connected. Without a sound device playback follows the clock.
- Message rows are laid out in `ClientBubble.swift` for the shared row painter: text with entities, replies, forwards, quotes, code, service messages, photos, videos, stickers, voice, music and files. Other media shows as a label. This file goes away when `ChatDrawnRows` builds without AppKit.
- A click on a received file downloads it, a second click stops it, and the finished file is copied to the download folder. Save As in the message menu works for every photo and file that isn't copy protected. Until a platform with file panels and a file manager is installed ([#2155](https://github.com/TelegramMessenger/telegram-macos/issues/2155)), Save As uses the download folder and Show Folder tells the path. File rows have no thumbnails, files are never opened from the chat, and sending files is not connected.
- Search finds chats, people and messages. Its media, links, files and music tabs, and the filters by date and sender, are not connected.
- Settings has Privacy and Security with its rules, Active Sessions, Blocked Users and Notifications. `ClientAccount.swift` answers their typed bindings from the engine and `ClientPages.swift` keeps the open pages. Exceptions to privacy rules, two-step verification, passcode, hidden chats, lockdown mode, editing the profile and the per-category notification pages answer "Unavailable". The switches under "On this device" stay off, because the client shows no notifications yet.
- A profile shows the facts, the main actions and up to 64 members. Shared media, gifts, stories, editing and administration are missing: `peer.info.page.loom` expects its header and media rows from the Mac host.
- Sending, read marks and typing use the engine but haven't been checked against the servers: a real account was only used to restore the session, load the chat list and open and scroll chats.
- Passkey sign-in is off.
