# Loom Demo tools

> The engine parts of this page are mirrored to the engine repo as [docs/tools/demo.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/tools/demo.md). Edit them there first, then copy the change here. The Telegram parts (the app's Settings entry, LoomLab verification and its measurements) live only here.

Open **Settings → Developer → Loom → Loom Developer**, pick the Demos navigator ([loom-developer.md](loom-developer.md#loom-demos)), and open a demo: its preview shows beside the code, with State, Events and Tree in the debug area. The developer toolbar and tool panes below belong to the Loom editor window, which LoomLab still uses. The preview toolbar has **Inspect**, width, theme, a tool picker, and **Reset state**. The picker displays the current pane’s name. The sidebar’s **Developer tools** section contains a working page for every pane. The sidebar filter also searches those descriptions.

| Pane | Demo page | Try it |
|---|---|---|
| Properties | Properties | Turn on Inspect and click the colored card. Check its frame and style, and look for the corresponding source selection. |
| State | State | Click Increment, then edit `count` in the pane. Toggle the binding from either the pane or the preview. |
| Events | Events | Click Increment or Clear count to watch the emitted event and arguments. |
| Element tree | Element tree | Expand the tree and select a node. Toggle the details to see a conditional child appear. |
| Journal | Journal | Click Increment and follow the ordered runtime state and event records. |
| Profile | Profile | Click **Measure preview** to profile 500 lazy rows in a separate session. |
| Preview settings | Preview settings | Use the toolbar for Day and Night. Choose a locale, switch RTL, and compare 1× and 2×. **Keys** shows localization keys, **Bounds** outlines rendered elements, and **Perf** shows the display-frame interval, latest update time and layer count plus the main-thread instructions for a sampled forced render. |
| Accessibility | Accessibility | Read the native AX hierarchy and click the star to see its label change. |
| Live store | Live store | Click **Write to store**, then set `tools.count` to a JSON number in the pane. The preview updates through `store.watch`. |
| Sources & network | Sources & network | Change the clock interval and watch the source arguments and last slot value. On Telegram data pages the pane also displays the host’s Telegram read limits. |
| Timers & async | Timers & async | Schedule a timer and start an await. The pane shows pending work and can cancel it. |
| Bytecode | Bytecode | Read the expression and action instructions and export or open a `.loomb` file. |
| Diagnostics | Diagnostics | Select the fixed-frame padding warning and click **Apply quick fix** to replace padding with margin. A uniquely matched single-character view or modifier typo also offers a fix. |
| Snapshots | Snapshots | Capture the card, use that capture as the golden, and change its color. Capture again and compare. Goldens can also be loaded from PNG. |
| Record & replay | Record & replay | Record two increments, stop, and replay. **Export test** writes a `.test.loom` next to the matching `.loom` document. Run it with `loom test`. |
| Agent console | Agent console | Run `loom_docs` with `{}` to list topics, then try `{"topic":"language"}`. **Use source** fills in the current editor source for commands such as `loom_check`. |

The locale control uses the host’s translations where available. RTL sets native layout direction and the example switches its leading and trailing content explicitly. Other Loom documents can adapt their content with a `loomDemoRTL` Boolean state slot. The raster-scale control changes the preview’s layout and raster scale and the pixel dimensions of snapshots.

Snapshot comparison covers the Loom preview’s rendered layers. GPU-only and hosted surfaces may need a window capture. Recordings capture identified taps, scrolling, supported keys, and edits to identified nonsecure bound fields. They replay the interaction sequence from its recorded state. Timing-dependent workflows may need explicit scenario data and `advance()` in the exported test.

## Page switching

The browser keeps the four most recently used editors warm, including their text selection, runtime, scroll position and rendered preview. It keeps up to 16 recent successful compilations per browser. Edits invalidate the compiled entry and retain the draft for the life of the window. A cold browser page compiles on a background worker while the current preview remains visible. LoomLab and the XPC service reuse the parsed prelude when its source matches. An unsuccessful edit leaves the warm editor’s last working preview in place.

Inactive pages stop live source subscriptions and cancel timers and awaits. Returning to a warm page restarts its sources with the retained runtime. Account changes invalidate the app Demo cache on selection.

## Standalone verification

Build and run LoomLab from the checkout.

```sh
tools/loom-lab/build.sh
LAB=tools/loom-lab/.build/out/Products/Release/LoomLab
"$LAB" --demo-switch-bench --check
"$LAB" --editor-perf-bench --check
"$LAB" --editor-shot browser:tools-preview preview-day.png bounds perf
"$LAB" --editor-shot browser:tools-preview preview-night.png dark locale:3 rtl keys
"$LAB" --editor-shot browser:tools-replay replay.png record tap:tools.increment tap:tools.increment stop replay
```

The switch benchmark measures sidebar selection in the actual browser over Layout, Text, Controls and Visuals. Use `--programmatic` to measure calls through `browser.select`. **Main** is the synchronous selection and AppKit layout segment. **Ready** includes the compile, subsequent main-thread work and any run-loop work before the destination preview is ready. `--check` enforces 16 ms p95 for repeat selection on main and 100 ms p95 first-visit readiness.

`--editor-perf-bench --check` measures Release typing latency on a 2,003-line document (`< 8 ms` p95), preview update latency across Layout, Controls and Visuals (`< 16 ms` p95), and verifies that closing a tab releases its `LoomEditorView`, `LoomView` and `LoomRuntime`.

Each benchmark prints its own gate (`--check` fails when one is missed); compare against the base binary before claiming a change ([START_HERE §8](../../START_HERE.md#8-performance-rules)).

