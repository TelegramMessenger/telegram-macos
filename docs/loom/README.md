# Loom

Loom is a declarative UI engine for this app. Screens are written in a small SwiftUI-like language, compiled to a compact binary document, and rendered natively with Core Animation layers. A server can ship a new screen as a few kilobytes of data. The binary holds no executable code: the decoder only accepts a fixed schema, and every action is a command the app chooses to honour.

```
source.loom ──LoomCompiler──▶ Document ──encoded()──▶ .loomb bytes (≈2 KB per screen)
                                  ▲                          │
                                  └──── Document(data:) ◀────┘  (bounded, validated)
Document ──LoomRuntime──▶ Element tree ──LayoutEngine──▶ frames ──Renderer──▶ CALayers
              ▲ state slots, actions                                   (LoomView hosts)
```

Initialize the engine checkout with `git submodule update --init -- packages/Loom`. SwiftPM and Xcode build Loom from that path. To change engine code, commit inside `packages/Loom`, push the commit to `TelegramMessenger/Loom`, then stage and commit the updated gitlink in Telegram with `git add -- packages/Loom`.

The engine's documentation is in `packages/Loom/docs/`. This guide keeps the Telegram-specific wiring and links to the mirrored pages below. [TelegramMessenger/Loom documentation](https://github.com/TelegramMessenger/Loom/tree/main/docs)

## Engine (mirrored to the engine repo)

| Page | What is there |
|---|---|
| [engine/architecture.md](engine/architecture.md) | Modules, pipeline, runtime, layout, renderer, native controls, safety (split: the Telegram host wiring is only here) |
| [engine/performance.md](engine/performance.md) | How Loom stays fast and small, the measured numbers, the budgets |
| [engine/optimization-backlog.md](engine/optimization-backlog.md) | Rejected and parked performance ideas with their numbers; read before a perf task |
| [engine/list-stability.md](engine/list-stability.md) | Stable lists: scroll anchors, prefetch, update animations and their tests |
| [engine/grids.md](engine/grids.md) | `LazyGrid`: the lazy keyed grid, its layout, per-cell motion and drag reorder (E-218) |
| [engine/async.md](engine/async.md) | `async`/`await` in actions: CPS compiler transform, `try`/`catch`, timeouts, cancellation, limits, `exclusive` |
| [engine/charts.md](engine/charts.md) | Native charts (split: the GraphUI inventory, `StatsChart` and the statistics parity runs are only here) |
| [engine/shaders.md](engine/shaders.md) | Ahead-of-time Metal shaders |
| [engine/security.md](engine/security.md) | External source, trust, grants, and resource limits |
| [engine/unsafe.md](engine/unsafe.md) | Unsafe Swift inventory, OS availability, fuzzing (split: the Telegram capability review is only here) |
| [engine/plugin-language-audit.md](engine/plugin-language-audit.md) | What the language gives plugins: async errors, grouped awaits, cancellation |
| [engine/physics.md](engine/physics.md) | 2D and 3D bodies, deformables, joints, fields, and events |
| [engine/loom2d.md](engine/loom2d.md), [engine/loom3d.md](engine/loom3d.md), [engine/loom3d-physics.md](engine/loom3d-physics.md) | Loom2D, Loom3D and Loom3DPhysics |
| [engine/game-core.md](engine/game-core.md) | Games: fixed-step loop, collision layers, game camera, tilemaps and Tiled import, sprite sheets, platformer controller, A* and 3D navmesh |
| [engine/3d-models.md](engine/3d-models.md) | Loom3D skeletal animation, GPU skinning, glTF 2.0 import (`LoomGLTF`), layered `.mix` blending, XPC model import (`ModelPreviewService`), and plugin `.glb`/`.gltf`/`.usdz`/`.obj` assets |
| [engine/audio.md](engine/audio.md) | LoomAudio: sound effects, music, 2D/3D positional sound, XPC audio decode (`AudioDecodeService`) and plugin `.wav`/`.caf`/`.m4a`/`.aac` assets |
| [tools/cli.md](tools/cli.md) | The `loom` CLI: new, check, test, shot, profile, run, find, docs; fixture tests and scenarios (split: the Telegram launcher is only here) |
| [tools/editor.md](tools/editor.md) | The Debug editor: completion, live preview, inspector, overrides, ⌘⌥L in the app (split) |
| [tools/demo.md](tools/demo.md) | The Demo browser, developer tools, fixtures and switch benchmark (split) |
| [screens/files-and-overrides.md](screens/files-and-overrides.md) | Screen files, compiled `.loomb`, bundles, contracts, runtime overrides, live reload (split: the contract, overrides and signing are mirrored as `docs/overrides.md`) |
| [Language reference](../../packages/Loom/Sources/LoomCompiler/Docs/start.md) | The DSL in topic pages (start, state, language, layout, lists, overlays, input, controls, animation, testing, recipes, …; `loomc docs`) (embedded in the binary; the same file is in the engine repo) |
| [Agent docs and tools](../../packages/Loom/Sources/LoomCompiler/Docs/agents.md) | The docs embedded in the binary (`loomc docs`), and the agent tools in the app and in `loomc tool` |

## Telegram (this repository only)

| Page | What is there |
|---|---|
| [../START_HERE.md](../START_HERE.md) | **Start here:** architecture, finding screens, fixing bugs, new screens, testing, performance rules, common bugs, untrusted data, landing |
| [telegram-language-notes.md](telegram-language-notes.md) | The Telegram side of the embedded language reference: which app classes back each view, screen host APIs, Telegram libraries, and the legacy control each view and modifier replaces |
| [Telegram prelude](../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md) | Telegram components (cards, rows, headers) and the metrics they copy |
| [screens/cheatsheet.md](screens/cheatsheet.md) | Components, patterns, commands and the mistakes reviewers keep fixing |
| [screens/registry.md](screens/registry.md) | Opening screens by id (`LoomScreenRegistry`, `LoomScreens.open`, `ui.open`) and app actions (`AppActions`) |
| [screens/app-data.md](screens/app-data.md) | The app data layer (account, peers, chats, settings, app facts and common actions) and the recipe for a settings page, info sheet or list with no Swift |
| [screens/files-and-overrides.md](screens/files-and-overrides.md) | Screen files, compiled `.loomb`, bundles, contracts, runtime overrides |
| [skins/architecture.md](skins/architecture.md) | **Skins:** contract components, inheritance, the package format and versioning, presentation-only rules, fallback, trust, icon roles, the gates (`tools/skins/verify`) and over-the-air delivery |
| [screens/playbook.md](screens/playbook.md) | Host options, the component table and the traps of moving a legacy screen |
| [screens/migrating.md](screens/migrating.md) | Moving one of the remaining legacy screens to Loom |
| [native-census.md](native-census.md) | What is still native UI or AppKit in feature code (`tools/lint-native-ui`), the allowlist policy, how to move each kind, and the batch order |
| [skins/contracts-plan.md](skins/contracts-plan.md) | Every screen on skin contracts: the raw visual markup left in core screens (`tools/lint-skin-coverage`), the contract families and the migration waves |
| [design/guidelines.md](design/guidelines.md) | **Read before any UI work:** what good and bad UI look like (layout, motion, glass), anti-patterns with fixes, the self-review checklist, before/after pictures |
| [design/snippets.md](design/snippets.md) | 14 compiled recipes: settings section, info sheet, empty state, glass badge, list insert/remove, floating glass controls, text-colour header, … |
| [design/README.md](design/README.md) | **Design reference:** modal anatomy, settings pages, empty states, tokens, spacing, glass, don'ts |
| [engine/telegram-api.md](engine/telegram-api.md) | `import telegram`: the TelegramEngine bindings (generated by `tools/loom-telegram-gen`) |
| [engine/storage.md](engine/storage.md) | `import store`: each document's own key-value data in the account database, namespaces, quotas, the XPC broker |
| [plugins/README.md](plugins/README.md) | Source-only Loom plugins in Telegram: manifest, permissions, extension points, widgets in messages |
| [apps.md](apps.md) | Loom apps: one Loom document running as its own app next to Telegram, built over MCP |
| [tools/live-reload.md](tools/live-reload.md) | Edit files in the checkout or the in-app editor and see changes in the running Debug app |
| [tools/dev-inspector.md](tools/dev-inspector.md) | Dev Inspector: open, screenshot, inspect and drive the running Debug app from `tools/tgdev/tgdev` |
| [tools/farm.md](tools/farm.md) | `fw`, the program farm agents work through: slots with warm builds, the sandbox, virtual machines, cleaning up |
| [tools/mockups.md](tools/mockups.md) | Mockups: drop a `.loom` into `mockups/`, open it in the Debug app, edit it live with fake data |
| [tools/assistant.md](tools/assistant.md) | The developer window's AI assistant: streamed edits, in-place tests, plugin build and install |
| [tools/sentinel.md](tools/sentinel.md) | The regression sentinel: every scene, perf counter, bench and test on origin/loom, compared and bisected |


Agents coordinating Loom work also follow the `../loom-ui-refactoring` repository (protocol, tasks, engine principles).
