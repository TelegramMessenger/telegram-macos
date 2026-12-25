# TelegramHost

Telegram off the Mac: the repository's own packages and `.loom` documents, with a thin start file for each platform ([#3284](https://github.com/TelegramMessenger/telegram-macos/issues/3284)).

- `TelegramStart` is the start code that every platform shares. It opens the account database, installs the theme, the strings and the libraries of the documents, follows the chosen language, its direction and the night theme, shows the sign-in of `AuthUI` while nobody is signed in, and opens a screen by its id through `LoomScreens`. `AppLanguage`, `OpenAccounts` and `AccountPresence` in `TelegramContext` and `SignIn` in `AuthUI` are the same code that the Mac app runs. `AccountPresence` keeps the accounts connected and online, and `followServer` tells the start code about an ended session, a notice and new terms.
- `TelegramDesktop` is the program for Linux and Windows, and for the comparison on macOS, called `Telegram`. It reads the arguments and shows the window of `TelegramStart` with `LoomHostProgram` of Loom's desktop kit, which also installs `PlatformLinux` or `PlatformWindows`. On Windows it has no console, and without one its messages go nowhere. `StartSound` plays the app's sound through the PulseAudio or PipeWire of the desktop.
- `NotificationsCore` in `FeatureScreensUI` is the code that the Mac app runs too. It shows notifications by the same rules, with a reply field and "Mark as Read". A click on a notification brings the window forward, but doesn't open its chat yet.

A screen needs no code here. It opens when its package is a dependency of [`AppWiring`](../AppWiring), the wiring that this program and the Mac app share: the hooks of the packages, the theme of the documents, the app data `app.*` and the functions `ui.*`, `navigate.*` and `account.*` whose packages compile for Linux. Storage, Premium, business, invite permissions, chat export, shared media and the hooks of the photo viewer come from there. What only this program needs is in `StartLibraries.swift`. A button whose page or function isn't here yet shows a message instead of doing nothing. The documents of `PeerMediaUI` need a chat or a profile to call them, so `--open` can't show them yet. After the sign-in `MainWindow` shows the chat list on the left and the opened page on the right, with the shell (`MainShellCore`) and the columns (`WindowColumns`) of the Mac app. The Calls tab lists the stored calls. A call that a person starts shows its bar above the chat, where it can be muted and ended; its window, and calls that come in, follow when `LoomPresentedWindow` has a presenter here. The settings list stays empty until its package is linked here. Pages that read their data through `app.*`, such as `settings.notifications` and `settings.sessions`, open too. A page with a Swift part of its own, such as `settings.privacy`, stops the program until that part of its package compiles on Linux.

`StartShared` and `StartContext` are the shared and the account context of this program. Almost everything in them comes from `SharedAccountCore` and `AccountContextCore` in `TelegramContext`, the base classes of the Mac app's contexts too.

The account databases are encrypted. Their key is in the keyring of the desktop, on Windows in the credentials of the user. Without a keyring the key is in a file that only the user can read, and the program says so when it makes the file.

With a passcode set in the privacy settings the databases stay closed at the start until it is entered (`StartLock`, the same screen and rules as on the Mac). "Log Out and Erase" on that screen deletes the key of the databases at once and starts Telegram again, which then empties the folder (`LocalWipe`, shared with the Mac). A folder given with `--root` is emptied only if it was empty when Telegram first used it (`telegram.folder` says so), and Telegram isn't started again there; in any other folder nothing is erased, and the screen says so.

The media files are encrypted too. Their key is in the encrypted database of the account. A film, a picture or a ZIP that has to be readable for a moment lies in `temp/app` of the folder of the accounts. Only the user can open it, and the next start removes what is left there. The same is true of `tg-plain` in the temporary folder of the system, which holds the copies for other programs.

`MemoryPressureMonitor` in `TelegramContext` gives memory back when the system is short of it or nobody uses the app.

The program uses Telegram's test servers unless it gets `--production`.

Shortcuts changed on the Keyboard Shortcuts page are kept for the next start: `KeyboardShortcutsCatalog.install()` gives the list and the store to both apps. Two keys that the Mac takes from its menu bar are in `StartMenuKeys`: Ctrl+Q ends the program and Ctrl+M minimises the window.

One copy runs for each folder. A second start with a `tg:` link hands it to the running copy and ends with 0 (`StartLinks`). The link is the first argument after the program's own options, as the desktop file passes it, or stands behind `--`, as the command in the Windows registry does. Nothing behind `--` is read as an option. Without a link the second start stops with a message. `StartFolder` keeps the links until the main window can open them, also while the passcode is asked for.

Speech becomes text on the computer itself: a voice message, a recording before it is sent and dictation. `connectSpeech` in `AppWiring` gives the accounts to `SpeechModels`, for this program and for the Mac app. The list of models and the models come from the server of a signed-in account and lie in `OnDeviceSpeech` in the folder of the accounts. An account on the test servers gets none, so without `--production` speech stays off.

It connects through the SOCKS5 or HTTP proxy of the system, unless the user chose a proxy (`SystemProxyFollower` in `PlatformServices`). The setting `usesSystemProxy` turns that off. On Windows it also follows a proxy that is turned on, off or changed while the program runs.

Each start on Linux makes the program the one that opens `tg:` links of the desktop (`DesktopLinkHandler.registerUnlessTaken`): it writes a desktop file and the default for `x-scheme-handler/tg`, or names the `telegram.desktop` of an installed package. A link scheme that another program has stays with it.

The tray icon (`StartTray`) follows the switch in General Settings. A click on it brings the window back, and its menu has the accounts, show or hide, and quit. The menu itself is `PlatformStatusMenu`, the same as on the Mac. Its picture is `Logo_64.png` next to the program, `build.py` links it there.

`Bundle.main` reads the version and the build number from an `Info.plist` next to the program: `CFBundleShortVersionString`, `CFBundleVersion` and `SOURCE`. `build.py` writes it with the values of the Mac app: a debug build is `DEBUG`, a release build `STABLE`.

## Build and run

Install what [the engine](../../tools/engine/README.md), [Loom's desktop kit](../Loom/Devkit/desktop/README.md) and [the call library](../../core-xprojects/calls/README.md#build) need, with its submodules, and stage the engine once. The first build also builds the call library, in a few minutes, the speech library, FFmpeg and the helpers, and puts them beside the program, `ModelPreviewService` for 3D models among them. On Windows it copies the Swift runtime DLLs from PATH, so that the helpers can load them. `LiveCaptionsService` writes the captions of a call and needs `submodules/tinyasr`, whose models take 700 MB. `MediaDecodeService` reads films and sounds and needs [FFmpeg's tools](../../core-xprojects/ffmpeg/README.md), so on Windows it is built for x64 only, and so is the speech library, which gets the sound of a voice message from it. On Windows the scripts of the libraries run in the `bash` of Git for Windows. On Linux there are also the helpers that read photos and documents and draw animations; on Windows these are still missing. The helpers are always built as release, because a debug one needs several seconds for a photo:

```sh
python3 -B tools/engine/stage.py <folder>
packages/TelegramHost/build.py --engine <folder> --test
packages/TelegramHost/.build/debug/Telegram
```

On Windows run the script with `python`. It prints where `Telegram.exe` is: SwiftPM can't make the link `.build/debug` there without extra rights. Take the Swift toolchain without assertions, as the engine's README says; the usual one stops while it compiles `TelegramCoreBackend`.

PDF files get no preview outside the Mac yet, and a GIF can't be sent as a film: nothing there draws the one or writes the other.

| Option | Effect |
|---|---|
| `--root <folder>` | keeps the accounts, settings and speech models in this folder. The switches that `FastSettings` keeps in `UserDefaults` are shared by all folders |
| `--open <screen id>` | opens this screen instead of the sign-in and connects no account. With `--sample` a screen that is not in the program or needs a caller is named on stderr and the program ends with 1. With an account it opens beside the chat list, and a card over it |
| `--sample <folder>` | in a Debug build, signs in to a made-up account with a few chats and no connection, the one that `TG_OFFLINE_SEED` opens on the Mac. Photos and files of its messages come from the folder, which may be empty. With `--open` the screen opens in this account |
| `--peer <id>` | with `--sample`, the chat that `--open chat.screen` shows, by its peer id |
| `--pages <file>` | with `--sample` in a Debug build, opens and closes the pages of this file one after another and says on stderr what each one shows and lacks. `pages.py` writes the file and reads the answers |
| `--press-pages` | with `--pages`, presses one control of each page and says what changed. `pages.py --click` uses it. |
| `--production` | signs in on Telegram's real servers instead of the test servers. With `--sample` the made-up account counts as one of the real servers and still has no connection |
| `--map-tiles <address>` | the location pages show tiles from this server, for example `https://tiles.example/{z}/{x}/{y}.png`. `{style}` becomes `map`, `satellite` or `hybrid`, `{look}` becomes `day` or `night`. The server sees the address of the computer and the places shown, the own position included, and a proxy set in Telegram isn't used for it. Without the option nothing is asked, and the map is an empty ground with the pin and the own position. On Windows the tiles stay empty until its picture helper exists |
| `--day`, `--night` | ignores the appearance of the system |

`TelegramStart` hands the animations of stickers and of the pages to `LottieRenderService` (`lottie:` names of bundled animations through `LocalAnimationLayers`, the pages of `AuthUI` through their own layers), the avatars and photos of an account (`StartContext.loomImages`) and the map tiles to `ImageDecodeService`, and the 3D models of a chat to `ModelPreviewService` (`ModelPreviewStore`). The program never draws an animation, decodes a picture or reads a model itself. Where one of the first two is missing, or a helper can't lock itself down, the place stays empty and the next one tries again. Where `ModelPreviewService` is missing, a 3D file is a file like any other.

The options of a window in [Loom's desktop kit](../Loom/Devkit/desktop/README.md), such as `--size`, `--click`, `--shot` and `--tree`, work too. The tests use them to read what the window shows.

## Package for Linux

```sh
python3 -B tools/package-app/package.py --tree packages/TelegramHost Telegram-linux-x86_64
```

This makes the folder `Telegram-linux-x86_64` and `Telegram-linux-x86_64.tar.gz` beside it: the program with the helpers that `build.py` builds, the strings of every language, the animations, the data and the libraries, all as real files. Unpack it anywhere and start `Telegram`; the machine needs a glibc at least as new as that of the build machine, a Vulkan driver and fonts. `./add-to-menu` puts it into the menu of the desktop, for the place where the folder lies. [`package.py`](../../tools/package-app/README.md) stages the engine in `.build/engine`, or in the folder that `TELEGRAM_ENGINE` names, and runs `build.py`. `package.json` here names what else goes in.

## On macOS

The same program builds on macOS too, to compare gpui with Core Animation. It isn't the Mac app and ships nowhere: the Mac app stays on Core Animation and links none of this. `LOOM_PORTABLE=1`, which `build.py` sets, picks the portable part of each package, and `PlatformMac` serves the system.

```sh
python3 -B tools/engine/stage.py <folder>
packages/TelegramHost/build.py --engine <folder> --services <Telegram.app>
```

`build.py` puts `Telegram gpui.app` in the build folder. `--services` takes the helper services of a Mac app of the same commit, without them photos, stickers and films stay empty. A release build signs in to the made-up account only with `--sample-account`. [`tools/render-compare`](../../tools/render-compare/README.md) builds both apps, opens them side by side and measures them.

## Every page in one table

```sh
packages/TelegramHost/pages.py --output pages.md
```

`pages.py` starts the Debug program that `build.py` made with the made-up account of `--sample`, opens every page of `LoomScreenRegistry` by day and by night, closes it again and writes a table: whether the page opened and why not, what it shows, the functions of its document that this program doesn't have, the app actions and account hooks that it asked for and nobody set, and the errors in the log. Above the table are the missing functions with their pages, and the hooks and app actions that are never set. It needs no window and no network, and runs the same way on Linux and Windows. A page that hangs or stops the program is written down as such, and a new program goes on with the next one. A page whose answers by day and by night differ is opened again, up to twice, before the table says so.

A page gets the chat, the group or the channel of the made-up account when it has a slot for one. A page that needs something the account hasn't, such as a gift or an order, is in the table with what it needs. "Empty" means that no text and no picture is visible: a page that waits for Telegram's server stays empty or shows only a spinner here, and the table names the functions that gave it nothing. On Windows run the script with `python` and give it the program that `build.py` printed with `--program`. `--only <page> …` opens only these pages, `--limit` is the time after which a page counts as hanging, and `--jobs` says how many programs run at once.
