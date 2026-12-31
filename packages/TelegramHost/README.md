# TelegramHost

Telegram for Linux and Windows: the repository's own packages and `.loom` documents, with a thin start file for each platform ([#3284](https://github.com/TelegramMessenger/telegram-macos/issues/3284)).

- `TelegramStart` is the start code that every platform shares. It opens the account database, installs the theme, the strings and the libraries of the documents, follows the chosen language, its direction and the night theme, shows the sign-in of `AuthUI` while nobody is signed in, and opens a screen by its id through `LoomScreens`. `AppLanguage`, `OpenAccounts` and `AccountPresence` in `TelegramContext` and `SignIn` in `AuthUI` are the same code that the Mac app runs. `AccountPresence` keeps the accounts connected and online, and `followServer` tells the start code about an ended session, a notice and new terms.
- `TelegramDesktop` is the program for Linux and Windows, and for the comparison on macOS, called `Telegram`. It reads the arguments and shows the window of `TelegramStart` with `LoomHostProgram` of Loom's desktop kit, which also installs `PlatformLinux` or `PlatformWindows`. On Windows it has no console, and without one its messages go nowhere. `StartSound` plays the app's sound through the PulseAudio or PipeWire of the desktop.
- `NotificationsCore` in `FeatureScreensUI` is the code that the Mac app runs too. It shows notifications by the same rules, with a reply field and "Mark as Read". A click on a notification brings the window forward, but doesn't open its chat yet.

A screen needs no code here. It opens when its package is a dependency of [`AppWiring`](../AppWiring), the wiring that this program and the Mac app share: the hooks of the packages, the theme of the documents, the app data `app.*` and the functions `ui.*`, `navigate.*` and `account.*` whose packages compile for Linux. Storage, Premium, business, invite permissions, chat export, shared media and the hooks of the photo viewer come from there. What only this program needs is in `StartLibraries.swift`. A button whose page or function isn't here yet shows a message instead of doing nothing. The documents of `PeerMediaUI` need a chat or a profile to call them, so `--open` can't show them yet. After the sign-in `MainWindow` shows the chat list on the left and the opened page on the right, with the shell (`MainShellCore`) and the columns (`WindowColumns`) of the Mac app. The Calls tab lists the stored calls. A call that a person starts and one that comes in open the window of the call, with the ring rule of the Mac app (`IncomingCalls`), and its bar is above the chat. The bar stays when the account changes (`AppShared.showRunning`). The settings list stays empty until its package is linked here. Pages that read their data through `app.*`, such as `settings.notifications` and `settings.sessions`, open too. A page with a Swift part of its own, such as `settings.privacy`, stops the program until that part of its package compiles on Linux.

`StartShared` and `StartContext` are the shared and the account context of this program. Almost everything in them comes from `SharedAccountCore` and `AccountContextCore` in `TelegramContext`, the base classes of the Mac app's contexts too.

The account databases are encrypted. Their key is in the keyring of the desktop, on Windows in the credentials of the user. Without a keyring the key is in a file that only the user can read, and the program says so when it makes the file.

With a passcode set in the privacy settings the databases stay closed at the start until it is entered (`StartLock`, the same screen and rules as on the Mac). "Log Out and Erase" on that screen deletes the key of the databases at once and starts Telegram again, which then empties the folder (`LocalWipe`, shared with the Mac) and, for the usual folder, removes what web pages keep, such as logins. All data folders share one folder for the pages, so copies started with `--root` lose these logins too. If another program still holds the pages, the accounts are erased, but Telegram doesn't open until the pages can be removed too, and says which folder it is. A folder given with `--root` is emptied only if it was empty when Telegram first used it (`telegram.folder` says so), and Telegram isn't started again there; in any other folder nothing is erased, and the screen says so.

The media files are encrypted too. Their key is in the encrypted database of the account. The wallpapers and the frames of animated stickers, which all accounts share, have the key of `accounts-metadata`. A film, a picture or a ZIP that has to be readable for a moment lies in `temp/app` of the folder of the accounts. Only the user can open it, and the next start removes what is left there. On Linux a start makes its own temporary folder, `tg-XXXXXX` in the one of the system, and `tg-plain` is inside it. Only the user can open it, the programs that Telegram starts use it too, and the system clears it with the rest of its temporary files.

`MemoryPressureMonitor` in `TelegramContext` gives memory back when the system is short of it or nobody uses the app.

The program uses Telegram's test servers unless it gets `--production`.

The window opens where it was closed, in the same size, maximized or full screen. The place is in `window.json` of the folder of the accounts and is kept when the window is closed, and on Linux also when the program gets `SIGTERM`. A start with `--size` leaves it alone. On Wayland only the size and the state come back, the compositor places the window. The window can't be made smaller than 380 x 550, as on the Mac.
A crash leaves a marker in the folder and a report in `Telegram Crash Reports` in the data folder of the user ([crash reports](../../docs/CRASH_REPORTS.md#on-linux)); a clean end removes the marker.

Shortcuts changed on the Keyboard Shortcuts page are kept for the next start: `KeyboardShortcutsCatalog.install()` gives the list and the store to both apps. Three keys that the Mac takes from its menu bar are in `StartMenuKeys`: Ctrl+Q ends the program, Ctrl+M minimises the window and Ctrl+, opens the settings in the main window. F11 turns full screen on and off.

One copy runs for each folder. A second start, with a `tg:` or `https://t.me/…` link or without one, hands over to the running copy (`StartLinks`) and ends with 0: the running copy opens the link, if there is one, and brings its window to the front, also from the tray or minimised, as a click on the tray icon does. The link is the first argument after the program's own options, as the desktop file passes it, or stands behind `--`, as the command in the Windows registry does. Nothing behind `--` is read as an option. If the running copy does not answer, the second start stops with a message. What comes before an account is open or while the passcode locks the program waits in `StartApp`: the last link and all shared files, which open in one window.

Speech becomes text on the computer itself: a voice message, a recording before it is sent and dictation. `connectSpeech` in `AppWiring` gives the accounts to `SpeechModels`, for this program and for the Mac app. The list of models and the models come from the server of a signed-in account and lie in `OnDeviceSpeech` in the folder of the accounts. An account on the test servers gets none, so without `--production` speech stays off.

It connects through the SOCKS5 or HTTP proxy of the system, unless the user chose a proxy (`SystemProxyFollower` in `PlatformServices`). "Use system proxy settings" on the page of the proxies turns that off. With "Use for Calls" a call takes the SOCKS5 proxy too; an HTTP proxy can't carry one. It also follows a proxy that is turned on, off or changed while the program runs.

Each start on Linux without `--sample` makes the program the one that opens `tg:` links of the desktop (`DesktopLinkHandler.registerUnlessTaken`): it writes a desktop file and the default for `x-scheme-handler/tg`, or names the `telegram.desktop` of an installed package. A link scheme that another program has stays with it.

The tray icon (`StartTray`) follows the switch in General Settings. A click on it brings the window back, and its menu has the accounts, show or hide, and quit. Choosing an account there, even the one that is open already, brings the window back too. The menu itself is `PlatformStatusMenu`, the same as on the Mac. Its picture is `Logo_64.png` next to the program, `build.py` links it there. General Settings says what the close button and Ctrl+W do: hide the window while the program goes on (`program.staysInTray`, the default), minimise it or end the program. Without the icon the default ends the program too. Quit in the menu and Ctrl+Q end it in each case.

A start that fails says why in a window of its own, with Try Again and Quit: the keyring is locked or has lost the key, the folder is damaged, or another copy runs with it. It never offers to delete anything. A folder that a newer version has updated is not opened, and nothing in it changes. That check and its marker `.data-format` are the same code as on the Mac (`ProfileDataFormat` in `TelegramContext`).

The chats that were searched for last and the frequent contacts of every open account go into the search of the desktop (`SpotlightAccounts` in `AppWiring`, the same code as on the Mac). Hidden chats never do, and the entries of an account go when it signs out and while the app is locked. The program answers GNOME Shell on the bus name and path of `StartSearch`; a chosen result brings the window to the front, switches to the account of the result and opens its chat. GNOME Shell asks only programs that are running, that have an installed desktop file and whose provider file lies in a system folder (`/usr/share/gnome-shell/search-providers`): a package for a distribution has to bring this one (`BusName` and `ObjectPath` are those of `StartSearch`). There is no D-Bus service file on purpose: with it GNOME would start Telegram, window included, as soon as somebody types into the search.

```ini
[Shell Search Provider]
DesktopId=<the desktop file of the package>
BusName=org.telegram.loom.SearchProvider
ObjectPath=/org/telegram/loom/SearchProvider
Version=2
```

`Bundle.main` reads the version and the build number from an `Info.plist` next to the program: `CFBundleShortVersionString`, `CFBundleVersion` and `SOURCE`. `build.py` writes it with the values of the Mac app: a debug build is `DEBUG`, a release build `STABLE`. The packages are compiled with the same name, so `#if STABLE` holds in a release build as on the Mac.

## Build and run

Install what [the engine](../../tools/engine/README.md), [Loom's desktop kit](../Loom/Devkit/desktop/README.md), [the call library](../../core-xprojects/calls/README.md#build) and [FFmpeg](../../core-xprojects/ffmpeg/README.md) need, with its submodules, and stage the engine once. The first build also builds the call library, in a few minutes, the speech library, FFmpeg and the helpers that decode the sound and pictures of calls, read photos, films, sounds, documents and the parts that a listener of a large voice chat gets, draw animations and 3D models, color code, compile plugins and read the stored values of pages, and puts them beside the program, on Windows with the Swift runtime from PATH, which the isolated ones load from there. `LiveCaptionsService` writes the captions of a call and needs `submodules/tinyasr`, whose models take 700 MB. The helper that colors code reads `grammars.dat` from `submodules/libprisma`, which the build copies beside the program. On Windows the scripts of the libraries run in the `bash` of Git for Windows. The helpers are always built as release, because a debug one needs several seconds for a photo:

```sh
python3 -B tools/engine/stage.py <folder>
packages/TelegramHost/build.py --engine <folder> --test
packages/TelegramHost/.build/debug/Telegram
```

On Windows run the script with `python`. It prints where `Telegram.exe` is: SwiftPM can't make the link `.build/debug` there without extra rights. Take the Swift toolchain without assertions, as the engine's README says; the usual one stops while it compiles `TelegramCoreBackend`.

The helpers are built only when their own sources, a library they link, their flags or the compiler changed. `build.py` builds them in one shared folder, `.build/helpers-build`, so what they have in common is compiled once, keeps them with a fingerprint in `.build/helpers` and copies them beside the app. For work on screens, `--only-app` takes them from there without building one, and stops with their names when some are missing or older than their sources.

When nothing changed since the last build, `build.py` says so, prints where the program is and is done. It compares the size and the dates of every file in the checkout, the engine, the app of `--services` and `/usr/include`, the environment, the options, the versions of Swift and Rust, and everything the last build made, the program included. Any difference runs the whole build, also a file that was edited and put back, and so does `--test`. An update that none of these show, for example of Visual Studio, needs `.build/last-build.json` removed. The build after the very first one runs whole too, because the first one makes folders beside the sources.

A PDF file shows its first page on Linux. On Windows only its text is read, and outside the Mac a GIF can't be sent as a film: nothing there writes one.

On Linux, install Tesseract 5 and language data to read text in photos. For English on Debian or Ubuntu, install `tesseract-ocr` and `tesseract-ocr-eng`. Without them the helper can still read QR codes. On Windows the text recognition of the system reads the text, in the languages that are added in the settings of Windows.

| Option | Effect |
|---|---|
| `--root <folder>` | keeps the accounts, settings and speech models in this folder. On first use each folder imports the old desktop settings, then keeps its own copy |
| `--open <screen id>` | opens this screen instead of the sign-in and connects no account. With `--sample` a screen that is not in the program or needs a caller is named on stderr and the program ends with 1. With an account it opens beside the chat list, and a card over it |
| `--sample <folder>` | in a Debug build, signs in to a made-up account with a few chats and no connection, the one that `TG_OFFLINE_SEED` opens on the Mac. Photos and files of its messages come from the folder, which may be empty. With `--open` the screen opens in this account. `TG_OFFLINE_SEED_MESSAGES=1` in the environment adds the group Message Lab with formatted text, links, code, a quote, replies, reactions, an album, polls, a place, a link preview, a checklist and pinned messages |
| `--peer <id>` | with `--sample`, the chat that `--open chat.screen` shows, by its peer id |
| `--pages <file>` | with `--sample` in a Debug build, opens and closes the pages of this file one after another and says on stderr what each one shows and lacks. `pages.py` writes the file and reads the answers |
| `--press-pages` | with `--pages`, presses one control of each page and says what changed. `pages.py --click` uses it. |
| `--production` | signs in on Telegram's real servers instead of the test servers. With `--sample` the made-up account counts as one of the real servers and still has no connection |
| `--story <peer id>` | with `--sample` and `TG_OFFLINE_SEED_STORIES=1` (the people of the made-up account have stories then), opens the story viewer with the stories of that person once the account is open, as a tap on the ring in the chat list does |
| `--map-tiles <address>` | the location pages show tiles from this server, for example `https://tiles.example/{z}/{x}/{y}.png`. `{style}` becomes `map`, `satellite` or `hybrid`, `{look}` becomes `day` or `night`. The server sees the address of the computer and the places shown, the own position included, and a proxy set in Telegram isn't used for it. Without the option nothing is asked, and the map is an empty ground with the pin and the own position. On Windows the tiles stay empty until its picture helper exists |
| `--day`, `--night` | ignores the appearance of the system |
| `--share <files>` | opens the share window with these files, in the running copy if there is one. "Send to" on Windows and "Send files with Telegram" on Linux start it so. A file path as the first argument does the same: that is how Windows starts a program when a person drops files on its icon |
| `--remove-data` | opens no window: removes the folder of the accounts and the key of its databases, and for the usual folder the settings and what web pages keep, such as logins, too. It refuses while Telegram runs with that folder, and in a folder that Telegram didn't make |

`TelegramStart` hands the animations of stickers and of the pages to `LottieRenderService` (`frames:app.` names of bundled animations through `LocalBundleResources.installFrames`, menu icons through `LocalAnimationLayers`, the pages of `AuthUI` through their own layers), the avatars and photos of an account (`StartContext.loomImages`) and the map tiles to `ImageDecodeService`, and the 3D models of a chat to `ModelPreviewService` (`ModelPreviewStore`). The program never draws an animation, decodes a picture or reads a model itself. Where one of the first two is missing, or a helper can't lock itself down, the place stays empty and the next one tries again. Where `ModelPreviewService` is missing, a 3D file is a file like any other. Where `CallAudioService` or `CallVideoService` is missing or can't lock itself down, a call connects but stays silent or without pictures.

The options of a window in [Loom's desktop kit](../Loom/Devkit/desktop/README.md), such as `--size`, `--click`, `--shot` and `--tree`, work too. The tests use them to read what the window shows.

## From a fresh clone on Linux

`packages/TelegramHost/build.py` names everything that is missing on the machine before it starts, with the command that installs it, so it can be run first and after each step. On Ubuntu 24.04:

```sh
sudo apt-get install -y ca-certificates curl git python3 clang-18 lld-18 llvm-18 cmake ninja-build meson nasm gperf make patch perl pkg-config gcc \
    libasound2-dev libpulse-dev libpipewire-0.3-dev libglib2.0-dev libgbm-dev libdrm-dev libegl-dev libgl-dev zlib1g-dev \
    libx11-dev libxcomposite-dev libxdamage-dev libxext-dev libxfixes-dev libxrandr-dev libxtst-dev \
    libfontconfig-dev libfreetype-dev libxkbcommon-dev libxkbcommon-x11-dev libxcb1-dev libwebkit2gtk-4.1-dev
```

Debian 12 has the same names, but no LLVM 18 of its own: add it from [apt.llvm.org](https://apt.llvm.org). On Fedora:

```sh
sudo dnf install -y ca-certificates curl git python3 clang18 lld18 llvm18 cmake ninja-build meson nasm gperf make patch perl pkgconf-pkg-config gcc \
    alsa-lib-devel pulseaudio-libs-devel pipewire-devel glib2-devel mesa-libgbm-devel libdrm-devel libglvnd-devel zlib-ng-compat-devel \
    libX11-devel libXcomposite-devel libXdamage-devel libXext-devel libXfixes-devel libXrandr-devel libXtst-devel \
    fontconfig-devel freetype-devel libxkbcommon-devel libxkbcommon-x11-devel libxcb-devel webkit2gtk4.1-devel
```

On Arch Linux and CachyOS, the speech library needs the `patch` package when it is built or rebuilt.

Then Swift 6.2 or newer from [swift.org](https://swift.org/install) and Rust from [rustup.rs](https://rustup.rs). The Linux and Windows packages are built with Swift 6.4.4, the version of the CI and of `ubuntu-22.04.Dockerfile`. The submodules are listed with SSH addresses; the setting on the command line takes them over HTTPS, without a key:

```sh
git clone --branch loom https://github.com/TelegramMessenger/telegram-macos.git
cd telegram-macos
git -c url.https://github.com/.insteadOf=git@github.com: submodule update --init -- packages/Loom third-party/widget-sandbox submodules/tlottie submodules/tinyasr submodules/libprisma submodules/tg_owt submodules/tgcalls
git clone --filter=blob:none --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git submodules/telegram-ios
git -C submodules/telegram-ios submodule update --init -- third-party/mtproto-engine third-party/td/td
python3 -B tools/engine/stage.py ../telegram-engine
packages/TelegramHost/build.py --engine ../telegram-engine
packages/TelegramHost/.build/debug/Telegram
```

A build that was stopped while it built FFmpeg or the call library leaves their folder behind; `build.py` names it, remove it and run again.

## Package for Linux and Windows

```sh
python3 -B tools/package-app/package.py --tree packages/TelegramHost Telegram-linux-x86_64
```

This makes the folder `Telegram-linux-x86_64` and `Telegram-linux-x86_64.tar.gz` beside it: the program with the helpers that `build.py` builds, the strings of every language (the English ones as a binary property list, which the app reads without parsing it at the start), the animations, the data and the libraries, all as real files. Unpack it anywhere and start `Telegram`; the machine needs a glibc and a libstdc++ at least as new as those of the build machine, a Vulkan driver and fonts. `./add-to-menu` puts it into the menu of the desktop, for the place where the folder lies. When the folder was moved, the next start corrects the entry. `./uninstall` takes the program and its menu entry away; the accounts stay, as after deleting the folder of Telegram Desktop or the Mac app, and go too with `--remove-data`. [`package.py`](../../tools/package-app/README.md) stages the engine in `.build/engine`, or in the folder that `TELEGRAM_ENGINE` names, and runs `build.py`. `package.json` here names what else goes in.

Embedded pages need the system's WebKitGTK 4.1 and the other runtime dependencies of the packaged `loom-webkit` helper; see the [Linux runtime requirements](../../tools/package-app/README.md) for versions and package names. Telegram starts without these dependencies, but embedded pages cannot open.

### For older systems

A package built on Ubuntu 24.04 needs glibc 2.39, which Debian 12 and Ubuntu 22.04 don't have. Build the package that you give to others on Ubuntu 22.04, with the image of [ubuntu-22.04.Dockerfile](../../tools/package-app/ubuntu-22.04.Dockerfile). It has Swift for Ubuntu 22.04, clang 18 from apt.llvm.org, newer CMake and Meson than the system's, and Rust. The package must not require symbol versions newer than `GLIBC_2.35` from glibc or `GLIBCXX_3.4.30` and `CXXABI_1.3.13` from the system libstdc++. Ubuntu 22.04 and Debian 12 provide these versions.

The PipeWire headers in the image come from Ubuntu 24.04: the call library doesn't compile against those of PipeWire 0.3.48 in 22.04. No PipeWire library goes into the package; the calls load the one of the system when they need it, and every function they ask it for is in 0.3.48.

The image also declares `memmem` in `string.h` the way glibc 2.36 and newer do, because `widget-sandbox` calls it.

A debug package built this way was started with `--sample` on an X server in containers of Debian 12, Ubuntu 22.04 and 24.04, Fedora 44, Arch and openSUSE Tumbleweed.

After the submodule steps above, in a checkout without build folders of another system:

```sh
docker build -t telegram-linux - < tools/package-app/ubuntu-22.04.Dockerfile
docker run --rm --user $(id -u):$(id -g) -e HOME=/tmp -v "$PWD:$PWD" -w "$PWD" telegram-linux python3 -B tools/package-app/package.py --tree packages/TelegramHost --oldest-system Telegram-linux-x86_64
```

`--oldest-system` stops the packaging and names each file that needs a newer glibc or libstdc++ than `oldest` in `package.json`. It also stops at a library without a licence; without the option that is only printed.

On Windows run the same command with `python` and the folder `Telegram-windows-x86_64`. It makes the zip with the Swift and Visual C++ runtimes inside, so `Telegram.exe` starts on a machine without Swift or Visual Studio. With `--setup` it also makes `Telegram-windows-x86_64-setup.exe` from `telegram.iss`. That installs the app for one user, without administrator rights, into `%LOCALAPPDATA%\Programs\Telegram`, adds it to the Start menu and to the installed apps, closes a running copy first and lets the isolated helpers read the folder. Uninstalling removes the installed files, the `tg:` links that open this copy, its entry in "Send to" and the one that starts it with the computer, once Telegram has quit; other files in the folder stay. The accounts, messages and settings go too, as with Telegram Desktop, through `Telegram.exe --remove-data`, but only when there were none before the first installation.

`--feed <address>` makes a package that updates itself. `StartUpdates` then looks into that signed feed at the start and every 20 minutes, downloads a newer build for this system and shows it where the Mac app does: on the sign-in, in `settings.appupdate` and in the window after a crash at the start. A download that is cut off goes on where it stopped, for as long as the feed offers that build. The files are replaced after the program has quit, and the previous build comes back if the new one doesn't start ([APP-M4a](../../docs/STATE_MACHINES.md)). Without the option the program asks for nothing.

## On macOS

The same program builds on macOS too, to compare gpui with Core Animation. It isn't the Mac app and ships nowhere: the Mac app stays on Core Animation and links none of this. `LOOM_PORTABLE=1`, which `build.py` sets, picks the portable part of each package, and `PlatformMac` serves the system. It needs the submodules and the native libraries of steps 1 to 3 in [INSTALL.md](../../INSTALL.md) first.

```sh
python3 -B tools/engine/stage.py <folder>
packages/TelegramHost/build.py --engine <folder> --services <Telegram.app>
```

`build.py` puts `Telegram gpui.app` in the build folder. `--services` takes the helper services of a Mac app of the same commit, without them photos, stickers and films stay empty. A release build signs in to the made-up account only with `--sample-account`. [`tools/render-compare`](../../tools/render-compare/README.md) builds both apps, opens them side by side and measures them.

## Every page in one table

```sh
packages/TelegramHost/pages.py --output pages.md
```

`pages.py` starts the Debug program that `build.py` made with the made-up account of `--sample`, opens every page of `LoomScreenRegistry` by day and by night, closes it again and writes a table: whether the page opened and why not, what it shows, the functions of its document that this program doesn't have, the app actions and account hooks that it asked for and nobody set, and the errors in the log. Above the table are the missing functions with their pages, the texts that speak of the Mac, and the hooks and app actions that are never set. A text gets its own words for Linux and Windows under its key with `_computer` in `Localizable.strings`. It needs no window and no network, and runs the same way on Linux and Windows. A page that hangs or stops the program is written down as such, and a new program goes on with the next one. A page whose answers by day and by night differ is opened again, up to twice, before the table says so. The opening status and visible content come from the last attempt. The report keeps missing functions, Mac-specific text, unanswered actions and log findings across attempts.

A page gets the chat, the group or the channel of the made-up account when it has a slot for one. A page that needs something the account hasn't, such as a gift or an order, is in the table with what it needs. "Empty" means that no text and no picture is visible: a page that waits for Telegram's server stays empty or shows only a spinner here, and the table names the functions that gave it nothing. On Windows run the script with `python`. If the `.build/debug` link is missing, it looks for a single Windows Debug program for the machine's architecture. If it cannot find one unambiguously, or the program was built in another folder, give it the program that `build.py` printed with `--program`. `--only <page> …` opens only these pages, `--limit` is the time after which a page counts as hanging, and `--jobs` says how many programs run at once.

For CI, add `--fail-on-crash-or-hang` to either survey. It finishes the remaining pages and writes the full report, then exits with status 1 if a page crashed or hung in either appearance, even if a later attempt succeeded. A worker that times out or exits with a nonzero status between pages also triggers this status. The survey reports that interruption on standard error and resumes at the next page. A clean restart or a page refusing the sample account does not trigger this status. Without the flag, the survey still reports these findings.

`packages/TelegramHost/pages.py --click --output clicks.tsv` presses the controls and first-level menu items it finds separately by day and by night. A row with `-` in the Control column reports a failure while finding the controls or a page with no controls. The survey still presses any controls it found. The table shows matching answers once. If a control appears in only one theme or the answers differ, the page name includes `(day)` or `(night)`. In this mode `--jobs` limits the total number of programs across both themes.
