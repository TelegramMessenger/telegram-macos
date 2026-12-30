# Package the app for Linux and Windows

`package.py` builds a SwiftPM app, in release mode unless `--configuration debug` asks otherwise, collects a folder that runs on a machine without Swift and packs it beside that folder:

```sh
python3 -B tools/package-app/package.py --tree <package> <new folder>
```

Use `--jobs N` with a positive integer to set the parallel job count for the app and helper builds. When omitted, each build step uses its usual default.

- **Windows** makes `<new folder>.zip` with the Swift and Visual C++ runtimes inside. It checks that every program and library is built for the machine's processor and that each DLL they import is in the package or part of Windows, and names the one that is missing.
- **Linux** makes `<new folder>.tar.gz`, started with `Telegram`. The third-party libraries are in `lib`; the machine provides glibc and a Vulkan driver. `Telegram` uses the machine's ALSA library, which knows its sound server, and the bundled one only when there is none. Embedded pages use the packaged `loom-webkit` helper with the system WebKitGTK 4.1 (2.40 or newer), bubblewrap and xdg-dbus-proxy. On Ubuntu install `libwebkit2gtk-4.1-0 bubblewrap xdg-dbus-proxy`, and `gstreamer1.0-plugins-bad` for MP4 and streamed films in them. Telegram starts without them, but embedded pages cannot open. The other programs and libraries look for libraries only in the package: `package.py` rewrites the folders that the linker wrote into them. A link, or a library that would come from outside, stops the packaging. With `--oldest-system` it also stops when a program or library of the package needs a newer glibc or libstdc++ than the app promises in `package.json`, and names the file and the version. A package needs what its build machine has, so build one for older systems on an older system, as [the app of TelegramHost](../../packages/TelegramHost/README.md#for-older-systems) does with [ubuntu-22.04.Dockerfile](ubuntu-22.04.Dockerfile).

The new folder, its symbols, its archive and, with `--setup`, its setup program must not exist yet. Everything is made in a folder `unfinished-…` beside them and takes its name only when the run succeeded, with `--smoke` only when the package also started. So a run that fails, is interrupted or is killed leaves nothing that looks like a package, and the same command can be run again. A killed run can leave its `unfinished-…` folder behind: delete it.

The package holds an `Info.plist` next to the program, where `Bundle.main` finds it on Linux, so that the app knows its version. `app_information` reads the values where the Mac app keeps them: `CFBundleVersion` in `Telegram-Mac/Info.plist`, `CFBundleShortVersionString` as `MARKETING_VERSION` of the Telegram target in `Telegram.xcodeproj` and `SOURCE` in `Telegram-Mac/Release.xcconfig`, or `Debug.xcconfig` for a debug build. The files are looked for in the nearest folder at or above `--tree`. A value that is missing, or that differs between two configurations, stops the packaging. `packages/TelegramHost/build.py` uses the same function, and on Windows `windows_resource`, which gives `Telegram.exe` the icon of the Mac app and this version: Explorer shows them, and an installer can compare them.

Beside the package, `package.py` leaves `<new folder>-symbols` with what it stripped from the programs that it builds: on Linux a `.debug` file for each, on Windows a copy of each program and its `.pdb`. Keep it as long as the package is in use: a [crash report](../../docs/CRASH_REPORTS.md#reports-of-the-linux-and-windows-app) of that package can't be read without it. It holds the paths of the sources on the build machine.

`--feed <address>` writes the address of the signed update feed and the public key of `Telegram-Mac/Info.plist` into this `Info.plist`. The app then looks there for a newer build every 20 minutes. Without the option it asks for nothing.

`--smoke` unpacks the finished package into a temporary folder, starts it with an empty data folder and `--shot` and fails when the screenshot is missing or blank. On Windows only the system folders are on `PATH`. On Linux the app starts without the builder's `LD_LIBRARY_PATH` or `LD_PRELOAD` and, where `unshare` allows it, without a network. It never signs in. A package that fails is deleted like any failed run: the error message ends with what the app printed. The package holds the folder's name as its top folder, so name it like `Telegram-linux-arm64`. It is built for the machine's own processor and isn't signed.

`--setup` also makes `<new folder>-setup.exe` on Windows, from the Inno Setup script that `package.json` names. It needs [Inno Setup 6](https://jrsoftware.org/isinfo.php). `test_setup.py` installs, replaces and removes a stand-in for the app; it is skipped where Telegram is installed already.

On Windows the helpers run in a sandbox that must be able to read the package. The app gives it that right itself in a folder its user owns, and Program Files has it already. When an administrator unpacked the folder for another user, pictures and films stay unavailable until `icacls <folder> /grant *S-1-15-2-1:(OI)(CI)(RX)` ran there once as administrator.

## Describe an app

A `package.json` in `--tree` names what goes in:

| Key | What it is |
|---|---|
| `programs` | The products to build. The first one is the app, the others are its helpers |
| `script` | For an app with its own build script, instead of `crates`, `window`, `assembled`, `rust` and `resources`: the script takes `--configuration` and `--engine`, and receives `--jobs N` when supplied to `package.py`. Its `HELPERS`, the products of each package, are packed with the resources of their packages. Its optional `helper_files()` lists the bundles and data files of the completed build. Without it, the packager takes them from `build_helpers(folder, jobs)`. On Linux the links it leaves beside the app to files of the repository are packed as those files. If a restored build has regular copies in place of links, the optional `resources()` lists the source files and folders to pack by name. On Windows `products(configuration, **variables(engine))` gives the folder with the programs. The packager calls `package_files(products)` when available, otherwise `files(engine)`, to list the files and libraries that belong beside the app |
| `engine` | With `script`: the script that stages the engine, in `.build/engine` of `--tree` or in the folder that `TELEGRAM_ENGINE` names |
| `data` | More files and folders, as patterns relative to `--tree`. A file of a `.lproj` folder keeps that folder |
| `sourceData` | Files and folders copied like `data`, with paths checked before the build |
| `desktop` | The `.desktop` file and the icon. The package gets `add-to-menu`, which writes the menu entry for the place where the folder lies. With `--moved`, as the start of the app calls it, it corrects only an entry whose program is gone. `uninstall` removes the files that `package-files` lists, never others in the folder, and with `--remove-data` it first starts the app with that option. Linux only |
| `crates` | Rust static libraries: the variable that tells `Package.swift` where one is, and its folder |
| `window` | Loom's window library: its variable, its crate and its name. It is linked dynamically and lies beside the app |
| `assembled` | The crate that needs `nasm` on x86-64 |
| `rust` | The `Cargo.toml` whose `rust-version` the toolchain on Windows has to reach |
| `resources` | The folder with the screens. The app compiles them with `--compile <folder>` |
| `licenses` | Files to add: the name in the package and the source, which may hold `*`. `file#marker` takes the first comment after the marker of a source file |
| `ffmpegLicenses` | Licence files to add from the selected FFmpeg build cache. Each package filename maps to a codec name. The build saves the licences and their build stamp beside the libraries |
| `libraries` | Linux. With this key each library that goes into `lib` needs a licence, or the packaging stops: the files of `licenses` named here for the app's own libraries, the Debian copyright file or the installed Arch package notices for a system library, and the toolchain's licence for Swift's. They are copied to `licenses/` |
| `rustCrates` | With `libraries`: the Cargo folders whose crates are linked into the app, `engine:` for one of the staged engine. An entry can set `cwd`, an optional `manifest`, and an optional `cwdEnv` variable that overrides `cwd` before appending `subdir`. Relative `cwd` and `cwdEnv` paths start at the app's package folder. The licence files of those crates go to `licenses/rust` with the list `CRATES.txt` |
| `prebuilt` | Libraries that come along when their variable names a folder, and under `linux` the ones and the programs only Linux has |
| `setup` | The Inno Setup script for `--setup`. It gets `Version`, `Architecture`, `Folder`, `Name`, `Package` and `Icon`. Windows only |
| `smoke` | The arguments for `--smoke` |
| `oldest` | Maximum required symbol versions (such as `GLIBC`, `GLIBCXX` and `CXXABI`) allowed by `--oldest-system`. Linux only |

The app has to understand `--compile <folder>`, `--root <folder>` and `--shot <file>`.

## Release a build

`release.py` signs the packages of one build and writes the feed that updates the installed apps:

```sh
python3 -B tools/package-app/release.py Telegram-windows-x86_64.zip Telegram-linux-x86_64.tar.gz --key <private key> --address https://<folder of the packages> --notes notes.txt
```

It signs with `buildbox/ed25519-sign.swift`, like the Mac build, so it runs on a Mac. The packages have to be made with `--feed`. It stops before it signs anything when their build, version, feed or public key differ, when two are for the same system, when two archive names would give the same download URL (even from different local folders), or when the private key is not the one that the packages expect. It uploads nothing: upload the packages first and `versions.xml` last.

Tests: `python3 -B tools/package-app/test_package.py`, `python3 -B tools/package-app/test_symbolicate.py` and `python3 -B tools/package-app/test_release.py`. The last one signs with a new key on a Mac and with a stand-in elsewhere.
