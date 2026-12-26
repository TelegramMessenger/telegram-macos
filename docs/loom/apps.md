# Loom Apps

A Loom app is one Loom document that runs as its own app next to Telegram: its own process, its own window and its own Dock icon. A developer builds it over MCP, with the Loom Developer tools, and sees every edit live. Like plugins, Loom apps aren't public yet: the feature is in direct-download builds only and has no catalog. They need macOS 10.15 or later, like everything that runs Loom code at `user` trust; on 10.13 and 10.14 Telegram refuses to start them and the host quits.

Code: `packages/LoomApps` (`LoomAppsCore`, `LoomAppsHost`, `LoomAppsBridge`), the helper target `LoomAppsHost` (`Telegram-Mac/LoomAppsHost`), and `packages/AppWiring/Sources/AppWiring/LoomAppsWiring.swift`, which connects the apps to the open account in the Mac app and in the app for Linux and Windows. `Telegram-Mac/packages-integration/hooks/LoomAppsInstall.swift` keeps the Mac's menu, its alert and the tools of Loom Developer.

## Process model

- **Telegram** owns everything that is trusted: the app's files, compiling, permissions, the data and every write. `LoomAppsManager` starts and stops apps, and one `LoomAppSession` serves each running app.
- **The host** is `Telegram.app/Contents/Helpers/Telegram Apps.app`, signed with Telegram's team and sandboxed with only `com.apple.security.app-sandbox`: no network, no user files, no app group. Telegram starts one host process per running app (`Telegram Apps --app <id>`), so a fault in one app stays in that app.
- **On Windows** the host is `loom-app-host.exe` beside the program that starts it. `IsolatedProgram` (`packages/PlatformIsolation`) starts it in an app container with no capabilities, inside a job that allows no child processes, 1 GB of memory and no clipboard, and ends it when Telegram ends. The channel is a pair of pipes of its own, not standard input and output. The host refuses to run outside the container. It gets read access to its own program, its DLLs and the `Loom*.resources` folders beside it. Its window is a `LoomHostProgram` window on the user's desktop. With `--headless` it stays on a hidden desktop and draws nothing. The window needs `loom_gpui.dll` from `packages/Loom/Devkit/gpui`: build it, copy `loom_gpui.dll.lib` to `loom_gpui.lib` beside it, name that folder in `LOOM_HOST_LIBRARY` and put the DLL beside `loom-app-host.exe`. Without `loom_gpui.lib` the package still builds, and an app that needs a window ends with exit code 69.
- **On Linux** the host is `loom-app-host` beside the program that starts it, without a window so far: an app that needs one is refused with `unavailable`. `IsolatedProgram` starts it with an empty environment and one socket. The host loads the library declarations it needs, then gives up files, network, new processes and executable memory with Landlock and seccomp, and quits if any of that fails. Telegram reads the state of the process from `/proc` before it sends the first message, and ends a host that isn't locked down. It has 1 GB of address space and ends when Telegram ends.
- **The host only renders.** It links the Loom engine (`LoomCore`, `LoomUI`), the `telegram.*` declarations and the plugin library profile, never TelegramCore, Postbox or the app's hubs, so it can't open Telegram's database even by mistake. It never compiles: Telegram compiles `main.loom` in the existing compile XPC service (`LoomCompilerClient.compilePlugin`, the plugin profile, `user` trust) and sends the compiled document. The host decodes it with `DecodeLimits` and rejects it if `LoomLibraries.violation(document, trust: .user)` finds a function above `user` trust. Nothing else runs: no external `.loomb`, no native code, no imports.
- **Files** live per account in `<account>/loom-apps/<id>/`: `manifest.json`, `main.loom`, an optional `icon.png` and `approved.json`. The folder is mode 0700. Reads refuse symlinks and oversized files; writes are atomic. Limits: 64 apps, 256 KiB of source, a 16 to 1024 pixel PNG icon up to 256 KiB, 16 permissions, a 240×160 to 1600×1200 window.

## IPC

Telegram creates two anonymous pipes when it starts the host and passes them as the host's standard input and output. The channel has no name in any namespace, so no other process can connect to either side or pretend to be one. The host moves its standard output off descriptor 1 and points descriptor 1 at `/dev/null`, so stray prints can't corrupt the stream, and closes any inherited file or directory descriptors. The environment is an allowlist (`HOME`, `USER`, `LANG`, `TMPDIR`, …).

A frame is two little-endian lengths, a `LoomStoreCodec` record `{m: message, f: fields}` and an optional blob (icon bytes, a compiled document). Headers and blobs are capped at 4 MiB and a frame has at most 16 fields. A malformed frame, a message meant for the other direction or more than 24 MiB of queued output ends the session, and Telegram terminates the host.

| Direction | Messages |
|---|---|
| Telegram → host | `hello` (id, title, size, grants, theme, icon), `document`, `diagnostic`, `emit`, `complete`, `reply`, `theme`, `probe`, `tap`, `quit` |
| Host → Telegram | `ready`, `subscribe`, `unsubscribe`, `call`, `cancel`, `probeResult`, `log` |

**Why not XPC.** An XPC service inside Telegram.app can be reached only by Telegram itself. For a separate app to reach Telegram over XPC, Telegram would need a launchd-registered Mach service (an `SMAppService` agent, which macOS lists in Login Items and asks the user to approve), or a broker to pass an anonymous `NSXPCListenerEndpoint`. The pipes give the same private one-to-one channel with no registration, and the host learns when Telegram dies (the pipe closes). When the protocol needs more than values and blobs, the upgrade is an `SMAppService` agent with a Mach service whose listener checks each peer's code signing requirement (`setCodeSigningRequirement`, macOS 13).

## Permissions

The model is the plugins' `telegram.*` model, enforced in Telegram:

- The manifest lists permissions with the plugin names (`chats.read`, `messages.read`, `messages.write`, …). The first run, and any run after the manifest asks for more, shows a consent alert in Telegram. Approvals are stored per app, and a manifest that drops a permission drops its approval.
- Every `subscribe` and `call` is checked again in Telegram by `LoomAppPolicy`: the function must exist, need a permission the user approved, and take valid arguments (the same `TelegramReadArguments` validators). Limits: 16 subscriptions, 8 pending calls, 8 arguments and 2 MiB per emitted value. The host's own library enforces the grants too, but only Telegram's check counts.
- **Reads** go through Telegram's read backend, with hidden chats and secret chats filtered out exactly as for plugins. While Telegram is locked with a passcode, every app quits and none can start. The app for Linux and Windows has no lock screen yet, so there an account with a passcode counts as locked.
- **Writes** go through `TelegramWriteBroker` in Telegram. Every write shows a confirmation alert in Telegram with the exact preview, and only Telegram's approval (`TelegramWriteHostAuthority`) can complete it. The host can't confirm anything.
- **The questions** go through one check in `TelegramLoomApps`: without an open account, or while Telegram is locked, the answer is no without a question, and a yes given after the account changed or Telegram was locked counts as no. The Mac shows an `NSAlert`, the app for Linux and Windows the Loom alert.
- `plugin.openChat(peerId)` asks Telegram to open a visible chat and bring its window forward.

## Lifecycle

- **Launch.** From the **Loom Apps** submenu, in the app menu on the Mac and in the menu of the tray icon in the other app, or `loom_run_app`. The Windows program has no tray icon yet. Telegram asks for consent if needed, starts the host, waits for `ready`, sends `hello` and the compiled document. The host sets the Dock icon, opens the window and renders.
- **Live code.** Telegram checks `main.loom` twice a second, recompiles a changed file off the main thread and sends the new document. The host reloads it in place (`LoomView.reload`), so state with the same slots survives. A compile error keeps the old document on screen with a red notice and returns the error to the tool.
- **Quit.** Closing the window or ⌘Q quits the app. **Loom Apps** or `loom_stop_app` sends `quit` and terminates the process after 2 s. Quitting Telegram, switching accounts or locking Telegram stops every app. If Telegram crashes or is killed, the host reads end-of-file on its pipe and exits.
- **Crash isolation.** The host shares no memory, files or locks with Telegram. Telegram watches the process: a crash is logged (`crashed (signal 11)`), the app can be started again, and Telegram keeps running.

## Dock icon and name

The icon is set at run time (`NSApp.applicationIconImage`) from the app's `icon.png` and shows in the Dock and the app switcher. The Dock label, the bold app menu title and Activity Monitor come from the bundle's `CFBundleName`, which macOS reads from the bundle on disk, so every app shows as **Telegram Apps** in the MVP. The window title and the menu items (`Quit <title>`) use the app's own title.

Per-app names need a per-app bundle. The later option is a wrapper, as Chrome does for web app shims: Telegram writes `<Title>.app` with its own `Info.plist` (name, bundle id `ru.keepcoder.Telegram.Apps.<id>`, icon) and a copy of the host executable, signed ad hoc on the user's Mac with the same single sandbox entitlement. The cost: the wrapper no longer carries our team signature, macOS sees each app as a new application (its own sandbox container and Login Items identity), and Telegram must remove the wrapper when the app is deleted.

## MCP development flow

Open **Settings → Developer → Loom Developer** and connect a tool ([loom-dev-mcp.md](tools/loom-dev-mcp.md)). The app tools work while the window is open:

1. `loom_create_app {app: "chats-glance", title: "Chats Glance", permissions: "chats.read", icon: <base64 PNG>}` creates the app with a starter document.
2. `loom_write_app {app, source}` compiles the source in Telegram's compile service. Errors come back with line and column, and nothing is installed.
3. `loom_run_app {app}` asks the user for consent the first time and starts the app.
4. Every further `loom_write_app` reloads the running app at once; an edit to `main.loom` on disk does too.
5. `loom_inspect_app {app}` returns the element tree (kind, id, text, frame), live subscriptions, the last compile error and the log. `loom_read_app`, `loom_list_apps` and `loom_stop_app` do what they say.

**Install Chats Glance** in the **Loom Apps** menu installs and runs the demo: the top unread chats, with a click opening the chat in Telegram.

The **Loom Apps** menu appears in Debug builds, once an app exists, or after `defaults write <Telegram bundle id> LoomAppsEnabled -bool YES`. The rows come from `TelegramLoomApps.menu` on every system.

## App Store

The feature is out of App Store builds: the installer is `#if !APP_STORE`, and the **Strip Loom Apps Helper** build phase removes the helper from the bundle. An App Store build would need:

- the host started through LaunchServices (`NSWorkspace.openApplication`), not as a child process, because a child of a sandboxed app must inherit its sandbox (`com.apple.security.inherit`), which would give the host Telegram's network and file access;
- a channel the App Store sandbox allows between two separate apps: an application-group Mach service owned by an `SMAppService` agent, with peer code signing checks;
- an App Review answer for running locally written Loom code (guideline 2.5.2).

## What's next

- Per-app Dock names (the wrapper above) and the Loom alert of Linux and Windows instead of `NSAlert` on the Mac.
- An app list in Loom Developer instead of the menu, with logs and a stop button.
- More of the plugin surface where it makes sense: `store.*` with a per-app quota, notifications, `plugin.request` for adding permissions at run time.
- Share an app: export `manifest.json`, `main.loom` and the icon, and install with the same consent; signing and review if apps ever become public.
- Window state, multiple windows and menu bar extras.
