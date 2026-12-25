# TelegramHost

Telegram off the Mac: the repository's own packages and `.loom` documents, with a thin start file for each platform ([#3284](https://github.com/TelegramMessenger/telegram-macos/issues/3284)).

- `TelegramStart` is the start code that every platform shares. It opens the account database, installs the theme, the strings and the libraries of the documents, follows the chosen language and the night theme, shows the sign-in of `AuthUI` while nobody is signed in, and opens a screen by its id through `LoomScreens`. `AppLanguage`, `OpenAccounts` and `AccountPresence` in `TelegramContext` and `SignIn` in `AuthUI` are the same code that the Mac app runs. `AccountPresence` keeps the accounts connected and online, and `followServer` tells the start code about an ended session, a notice and new terms.
- `TelegramDesktop` is the program for Linux and Windows, called `Telegram`. It reads the arguments and shows the window of `TelegramStart` with `LoomHostProgram` of Loom's desktop kit, which also installs `PlatformLinux` or `PlatformWindows`. On Windows it has no console, and without one its messages go nowhere.

A screen needs no code here. It opens when its package is a dependency of [`AppWiring`](../AppWiring), the wiring that this program and the Mac app share: the hooks of the packages, the theme of the documents, the app data `app.*` and the functions `ui.*`, `navigate.*` and `account.*` whose packages compile for Linux. Storage, Premium, business, invite permissions, chat export and shared media come from there. What only this program needs is in `StartLibraries.swift`. A button whose page or function isn't here yet shows a message instead of doing nothing. The documents of `PeerMediaUI` need a chat or a profile to call them, so `--open` can't show them yet. After the sign-in `MainWindow` shows the chat list on the left and the opened page on the right, with the shell (`MainShellCore`) and the columns (`WindowColumns`) of the Mac app. Calls and the settings list stay empty until their packages are linked here. Pages that read their data through `app.*`, such as `settings.notifications` and `settings.sessions`, open too. A page with a Swift part of its own, such as `settings.privacy`, stops the program until that part of its package compiles on Linux.

`StartShared` and `StartContext` are the shared and the account context of this program. Almost everything in them comes from `SharedAccountCore` and `AccountContextCore` in `TelegramContext`, the base classes of the Mac app's contexts too.

The account databases are encrypted. Their key is in the keyring of the desktop, on Windows in the credentials of the user. Without a keyring the key is in a file that only the user can read, and the program says so when it makes the file.

The media files are encrypted too. Their key is in the encrypted database of the account. A film, a picture or a ZIP that has to be readable for a moment lies in `temp/app` of the folder of the accounts. Only the user can open it, and the next start removes what is left there. The same is true of `tg-plain` in the temporary folder of the system, which holds the copies for other programs.

The program uses Telegram's test servers unless it gets `--production`.

Shortcuts changed on the Keyboard Shortcuts page are kept for the next start: `KeyboardShortcutsCatalog.install()` gives the list and the store to both apps. Two keys that the Mac takes from its menu bar are in `StartMenuKeys`: Ctrl+Q ends the program and Ctrl+M minimises the window.

One copy runs for each folder. A second start with a `tg:` link hands it to the running copy and ends with 0 (`StartLinks`). The link is the first argument after the program's own options, as the desktop file passes it, or stands behind `--`, as the command in the Windows registry does. Nothing behind `--` is read as an option. Without a link the second start stops with a message. `openLinks` in `TelegramStart` gets the links and is empty until the main window can open them.

It connects through the SOCKS5 proxy of the system, unless the user chose a proxy (`SystemProxyFollower` in `PlatformServices`). The setting `usesSystemProxy` turns that off.

The tray icon (`StartTray`) follows the switch in General Settings. A click on it brings the window back, and its menu has the accounts, show or hide, and quit. The menu itself is `PlatformStatusMenu`, the same as on the Mac. Its picture is `Logo_64.png` next to the program, `build.py` links it there.

`Bundle.main` reads the version and the build number from an `Info.plist` next to the program: `CFBundleShortVersionString`, `CFBundleVersion` and `SOURCE`. `build.py` doesn't write one.

## Build and run

Install what [the engine](../../tools/engine/README.md), [Loom's desktop kit](../Loom/Devkit/desktop/README.md) and [the call library](../../core-xprojects/calls/README.md#build) need, with its submodules, and stage the engine once. The first build also builds the call library, in a few minutes, and on Linux FFmpeg and the helpers that read photos, films, sounds and documents and draw animations, and puts them beside the program. The helpers are always built as release, because a debug one needs several seconds for a photo. On Windows the helpers are still missing:

```sh
python3 -B tools/engine/stage.py <folder>
packages/TelegramHost/build.py --engine <folder> --test
packages/TelegramHost/.build/debug/Telegram
```

On Windows run the script with `python`. It prints where `Telegram.exe` is: SwiftPM can't make the link `.build/debug` there without extra rights. Take the Swift toolchain without assertions, as the engine's README says; the usual one stops while it compiles `TelegramCoreBackend`.

PDF files get no preview outside the Mac yet, and a GIF can't be sent as a film: nothing there draws the one or writes the other.

| Option | Effect |
|---|---|
| `--root <folder>` | keeps the accounts and settings in this folder. The switches that `FastSettings` keeps in `UserDefaults` are shared by all folders |
| `--open <screen id>` | opens this screen instead of the sign-in and connects no account. With `--sample` a screen that is not in the program or needs a caller is named on stderr and the program ends with 1. With an account it opens beside the chat list, and a card over it |
| `--sample <folder>` | in a Debug build, signs in to a made-up account with a few chats and no connection, the one that `TG_OFFLINE_SEED` opens on the Mac. Photos and files of its messages come from the folder, which may be empty. With `--open` the screen opens in this account |
| `--peer <id>` | with `--sample`, the chat that `--open chat.screen` shows, by its peer id |
| `--pages <file>` | with `--sample` in a Debug build, opens and closes the pages of this file one after another and says on stderr what each one shows and lacks. `pages.py` writes the file and reads the answers |
| `--production` | signs in on Telegram's real servers instead of the test servers |
| `--day`, `--night` | ignores the appearance of the system |

`TelegramStart` hands the animations of stickers and of the pages to `LottieRenderService` (`lottie:` names of bundled animations through `LocalAnimationLayers`, the pages of `AuthUI` through their own layers), and the avatars and photos of an account to `ImageDecodeService` (`StartContext.loomImages`). The program never draws an animation or decodes a picture itself: where a helper is missing or can't lock itself down, they stay empty, and the next one tries again.

The options of a window in [Loom's desktop kit](../Loom/Devkit/desktop/README.md), such as `--size`, `--click`, `--shot` and `--tree`, work too. The tests use them to read what the window shows.

## Every page in one table

```sh
packages/TelegramHost/pages.py --output pages.md
```

`pages.py` starts the Debug program that `build.py` made with the made-up account of `--sample`, opens every page of `LoomScreenRegistry` by day and by night, closes it again and writes a table: whether the page opened and why not, what it shows, the functions of its document that this program doesn't have, the app actions and account hooks that it asked for and nobody set, and the errors in the log. Above the table are the missing functions with their pages, and the hooks and app actions that are never set. It needs no window and no network, and runs the same way on Linux and Windows. A page that hangs or stops the program is written down as such, and a new program goes on with the next one. A page whose answers by day and by night differ is opened again, up to twice, before the table says so.

A page gets the chat, the group or the channel of the made-up account when it has a slot for one. A page that needs something the account hasn't, such as a gift or an order, is in the table with what it needs. "Empty" means that no text and no picture is visible: a page that waits for Telegram's server stays empty or shows only a spinner here, and the table names the functions that gave it nothing. On Windows run the script with `python` and give it the program that `build.py` printed with `--program`. `--only <page> …` opens only these pages, `--limit` is the time after which a page counts as hanging, and `--jobs` says how many programs run at once.
