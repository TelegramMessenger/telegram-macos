# Telegram on Core Animation and Telegram drawn by gpui

The Mac app shows Loom on Core Animation. `packages/TelegramHost` also builds on macOS, there one Metal layer of gpui draws the whole window, as on Linux and Windows. Both run the same documents, libraries and TelegramCore. The tools here put them side by side.

## Try both

```sh
tools/render-compare/open-both
```

Builds both apps from this checkout in Release and opens them, Core Animation on the left and gpui on the right. The first build takes long, later ones only build what changed. Everything stays in `.build/render-compare`. The Mac app must build in this checkout ([START_HERE](../../docs/START_HERE.md)), and the drawing library needs `cargo`.

Both windows show the same made-up account, which talks to no server, on test profiles that are deleted when you quit. Nothing touches the profile of the installed Telegram.

| Option | Effect |
|---|---|
| `--sign-in` | sign in to a real account instead. Each app gets a session of its own on a test profile and keeps it for the next start |
| `--no-build` | opens what the last run built |
| `--configuration debug` | builds faster, but neither app shows its real speed |
| `--chats <number>` | chats of the made-up account, 400 by default. Its first long chat has 1,000 messages. The films and photos of another one are drawn by `films.m` |
| `--pack <folder>` | puts both finished apps and these tools into a new folder instead of opening them. On another Mac `<folder>/open-both` and `<folder>/render-compare` run without the checkout, Xcode or a build |

## Use the gpui app every day

```sh
tools/render-compare/gpui-app
tools/render-compare/gpui-app --back
tools/render-compare/gpui-app --remove
```

The first command builds both apps like `open-both`, installs `Telegram gpui.app` to `~/Applications` and opens it. The second one quits it and opens the installed Telegram again. The third one deletes the app with everything it keeps on the Mac. Without them nothing changes: the Mac app draws with Core Animation and has no gpui in it.

It signs in to a real account with a QR code or a number, as a session of its own that you see in Settings, Devices. Everything it keeps is in `~/Library/Application Support/Telegram gpui`, with the database key in the keychain under a name of its own, so the installed Telegram can run beside it. `tg:` links keep opening there. Before `--remove`, log out in the app: otherwise its session stays in your list of devices.

`--sign <identity>` signs it with an identity of this Mac. Without one, macOS asks after each new build whether it may read its key.

A crash leaves a report named `Telegram-…ips` in `~/Library/Logs/DiagnosticReports`. The file `Telegram gpui.dSYM` beside the built app turns its addresses into lines of code.

### What doesn't work in it yet

Seen on the made-up account:

| You notice | State |
|---|---|
| the tip beside the chat list has buttons but no text, and Settings shows an empty list at the side. The general settings beside it work | most of the settings package is left out outside the Mac app, in work for all systems |
| a click on a photo or a film doesn't open it in full size | in work for all systems |
| a click on the name above a chat doesn't open the profile | the profile isn't linked yet |
| the entries of menus have no icons | open |
| there is no menu bar with File, Edit and Window. ⌘Q, ⌘H, ⌘F, ⌘K, ⇧⌘F and ⌘/ work without it | open |
| ⌘M hides the app instead of putting its window in the Dock | open |
| a click on a notification brings the window forward but doesn't open the chat | in work for all systems |

Not linked either: the wallet, the assistant, plugins and mini programs of Loom, and previews of 3D models. A PDF has no preview and an article shows no formulas. The app doesn't update itself, run `gpui-app` again for that.

Nobody has tried these with a real account yet: signing in, scrolling to the end of the chat list, starting again without a new sign-in, sending a photo that arrives, opening links and notifications, and calls. The call button asks for the microphone; no call has been made.

## Measure both

```sh
tools/render-compare/render-compare
```

Builds the same two apps, or takes them from `--ca <app> --gpui <app>`, and plays the same input in both: five runs a side in the order A B B A, after one run that isn't counted. A scene takes about a minute. `--scenes` picks some of them, `--help` names them. The tables are printed and saved with pictures of each scene in `--out`.

The display must be unlocked and awake, and both windows must stay uncovered. Quit other instances running from either app bundle first: the tool cannot tell their helpers apart. Close what else draws: the share of WindowServer is its use during a run less its use with both windows hidden, so another busy app makes it noise.

What the numbers mean:

- **Processor, GPU, instructions and energy** cover the app with its helper services. Core Animation also works in WindowServer, so its processor and GPU time and its instructions stand beside the app's and in the sum.
- **For each new picture** divides that cost by the pictures shown, so an app that shows more of them doesn't look worse for it. Instructions and cycles hardly depend on what else the Mac does. Processor time, GPU time and energy do, so compare them only on a quiet Mac.
- **Frame times and delays** are left out when the load of the Mac is above 6.
- **New pictures** come from photographing a part of the window four times per refresh. They tell when the contents changed, before the display shows them. That can favour Core Animation by up to one refresh, because its picture still has to be put together in WindowServer.
- **From input to its picture** starts when the event is posted into the app and ends at the first change of the watched part.

What it can't measure: the memory and energy of WindowServer (only root may read them) and the moment a picture appears on the display.

The apps differ in these points, which aren't corrected: the shipped Mac app builds rarely used packages for size and both sides are built for speed here, and after a fling the Mac app glides by its own rule while gpui follows the events of the trackpad.

The gpui window doesn't do these things yet, so it has less work there or shows less:

| Missing | Effect on the numbers |
|---|---|
| drawing a picture of a film without copying it first | `chat-media` costs more |

A scene where the first input changes nothing within 0.7 seconds on every watch is marked in bold, because the numbers then aren't for the same work. The table keeps the measurements but leaves the ratios blank for such scenes, or if either app has a watch with no change or fewer than two pictures. A failed capture is not a measurement of zero changes. `idle` compares costs without watching for changes.

The report lists the window settings before the first scene and again when they change. If the windows differ in size, scale or refresh rate, the ratios stay blank for every scene using that pair, including `idle`.
