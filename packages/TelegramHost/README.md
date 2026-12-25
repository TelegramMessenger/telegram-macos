# TelegramHost

Telegram off the Mac: the repository's own packages and `.loom` documents, with a thin start file for each platform ([#3284](https://github.com/TelegramMessenger/telegram-macos/issues/3284)).

- `TelegramStart` is the start code that every platform shares. It opens the account database, installs the theme, the strings and the libraries of the documents, follows the night theme, shows the sign-in of `AuthUI` while nobody is signed in, and opens a screen by its id through `LoomScreens`. `OpenAccounts` and `AccountPresence` in `TelegramContext` and `SignIn` in `AuthUI` are the same code that the Mac app runs. `AccountPresence` keeps the accounts connected and online, and `followServer` tells the start code about an ended session, a notice and new terms.
- `TelegramDesktop` is the program for Linux and Windows, called `Telegram`. It reads the arguments and shows the window of `TelegramStart` with `LoomHostProgram` of Loom's desktop kit, which also installs `PlatformLinux` or `PlatformWindows`. On Windows it has no console, and without one its messages go nowhere.

A screen needs no code here. It opens when its package is a dependency of [`AppWiring`](../AppWiring), the wiring that this program and the Mac app share: the hooks of the packages, the theme of the documents, the app data `app.*` and the functions `ui.*`, `navigate.*` and `account.*` whose packages compile for Linux. Storage, Premium, business, invite permissions, chat export and shared media come from there. What only this program needs is in `StartLibraries.swift`. A button whose page or function isn't here yet shows a message instead of doing nothing. The documents of `PeerMediaUI` need a chat or a profile to call them, so `--open` can't show them yet. After the sign-in the window shows `settings.general`, until the main window is ready. Pages that read their data through `app.*`, such as `settings.notifications` and `settings.sessions`, open too. A page with a Swift part of its own, such as `settings.privacy`, stops the program until that part of its package compiles on Linux.

`StartShared` and `StartContext` are the shared and the account context of this program. Almost everything in them comes from `SharedAccountCore` and `AccountContextCore` in `TelegramContext`, the base classes of the Mac app's contexts too.

The account databases are encrypted. Their key is in the keyring of the desktop, on Windows in the credentials of the user. Without a keyring the key is in a file that only the user can read, and the program says so when it makes the file.

The program uses Telegram's test servers unless it gets `--production`.

One copy runs for each folder. A second start with a `tg:` link hands it to the running copy and ends with 0 (`StartLinks`). The link is the first argument after the program's own options, as the desktop file passes it, or stands behind `--`, as the command in the Windows registry does. Nothing behind `--` is read as an option. Without a link the second start stops with a message. `openLinks` in `TelegramStart` gets the links and is empty until the main window can open them.

The tray icon (`StartTray`) follows the switch in General Settings. A click on it brings the window back, and its menu has the accounts, show or hide, and quit. The menu itself is `PlatformStatusMenu`, the same as on the Mac. Its picture is `Logo_64.png` next to the program, `build.py` links it there.

`Bundle.main` reads the version and the build number from an `Info.plist` next to the program: `CFBundleShortVersionString`, `CFBundleVersion` and `SOURCE`. `build.py` doesn't write one.

## Build and run

Install what [the engine](../../tools/engine/README.md), [Loom's desktop kit](../Loom/Devkit/desktop/README.md) and [our FFmpeg](../../core-xprojects/calls/README.md#only-ffmpeg) need on Linux, or the first two on Windows, and stage the engine once. On Linux the first build also builds FFmpeg, in about a minute, and the helpers that read photos, films and sounds, and puts them beside the program. The helpers are always built as release, because a debug one needs several seconds for a photo:

```sh
python3 -B tools/engine/stage.py <folder>
packages/TelegramHost/build.py --engine <folder> --test
packages/TelegramHost/.build/debug/Telegram
```

On Windows run the script with `python`. It prints where `Telegram.exe` is: SwiftPM can't make the link `.build/debug` there without extra rights. Take the Swift toolchain without assertions, as the engine's README says; the usual one stops while it compiles `TelegramCoreBackend`.

| Option | Effect |
|---|---|
| `--root <folder>` | keeps the accounts and settings in this folder. The switches that `FastSettings` keeps in `UserDefaults` are shared by all folders |
| `--open <screen id>` | opens this screen instead of the sign-in and connects no account. With `--sample` a screen that is not in the program or needs a caller is named on stderr and the program ends with 1. A card opens over `settings.general`, so closing it never leaves an empty window |
| `--sample <folder>` | in a Debug build, signs in to a made-up account with a few chats and no connection, the one that `TG_OFFLINE_SEED` opens on the Mac. Photos and files of its messages come from the folder, which may be empty. With `--open` the screen opens in this account |
| `--production` | signs in on Telegram's real servers instead of the test servers |
| `--day`, `--night` | ignores the appearance of the system |

The options of a window in [Loom's desktop kit](../Loom/Devkit/desktop/README.md), such as `--size`, `--click`, `--shot` and `--tree`, work too. The tests use them to read what the window shows.
