# Loom developer window × AI assistant

The Loom developer window pairs the live code editor and preview with the existing AI assistant (`AssistantStudio` / `LocalAgent` and Dictator model routing). You can describe a plugin or UI change in plain Russian or English, watch the assistant stream edits live into the editor while the preview updates, run `.test.loom` tests and day/night captures in place, let the assistant self-repair compile or test failures, test the plugin at its extension point in a sandbox stage, and build and export a `.loomplugin` package.

## Captures

| Streaming edit | Tests | Sandbox |
| --- | --- | --- |
| ![Streaming edit](screenshots/assistant/assistant-streaming-day.png) | ![Tests tab](screenshots/assistant/assistant-tests-tab.png) | ![Stage badge](screenshots/assistant/assistant-stage-badge.png) ![Stage panel](screenshots/assistant/assistant-stage-panel.png) |

## Opening it

- **In Debug Telegram:**
  - Press **⌘⌥L** and choose **AI assistant…** from the menu.
  - Open the plugin gallery from the Loom editor's **Demo** button in LoomLab and pick an entry in the **Plugins** sidebar section.
  - Click **AI Assistant** in the top bar of any open Loom editor window.
- **Standalone (no Telegram build required):**
  - Interactive window: `swift run --package-path packages/AssistantStudio assistant-lab [--assistant-script script.json]`
  - Headless captures: `swift run --package-path packages/AssistantStudio assistant-lab --shot <out-dir> [onscreen]`
- **In LoomLab:**
  - Interactive: `LoomLab [--assistant-script script.json]` includes the **Plugins** section in the sidebar and wires the top-bar **AI Assistant** button.
  - Headless captures: `LoomLab --assistant-shot <out-dir> [onscreen]`.

## Workflow in one window

### 1. Prompt → streamed edits → hand edit → continue

- Type a plain-language request in English or Russian in the floating assistant bubble (for example, `"Сделай панель с непрочитанными чатами, заголовок синим"`, `"сделай кнопку синей"`, `"добавь график"`).
- The standalone assistant bubble shows a compact **Plan** checklist, assistant replies and compact tool call rows (`addon_new`, `addon_read`, `addon_write`, `addon_check`, `addon_test`, `addon_preview`).
- Every `addon_write` is diffed line-by-line (`StudioDiff`) and streamed into `LoomEditorView` by `StudioEditStreamer`: removed lines are highlighted in red with strikethrough, then replacement text streams in with green insertion highlighting and a live purple `AI` cursor badge (`EditorAssistantOverlay`).
- Click **Stop** at any time to cancel the model turn, finish applying the already-committed draft write so the editor and draft stay in sync, and unlock the editor.
- Edit the code directly in `LoomEditorView`; hand edits sync back to the draft (`AssistantStudio.writeByUser`) and are recorded in the undo ledger (`actor: "user"`). Subsequent prompts include your current file and any active diagnostics or test failures.

### 2. Test in place, Day/Night captures & self-repair

- **Live preview:** `LoomEditorView` compiles the current `.loom` document via the studio's isolated `.user`-trust compiler as code streams and updates the preview canvas.
- **One-click tests & captures:** **Run tests** executes `tests/<doc>.test.loom` (with `tests/<doc>.mock.json`) against the mocked engine (`LoomDeveloperTools.test`) plus a sandbox smoke run of every declared extension entry, displaying per-test results with file/line/error in the **Tests** tab and chat timeline. **Day / Night** renders both themes with the offline fixture account and displays side-by-side thumbnails.
- **Self-repair loop:** After a model turn that wrote files, `StudioDeveloperSession` automatically compiles (`addon_check`) and runs tests (`addon_test`), recording an **Attempt N** card for each cycle. On compile or test failures, it sends the exact file/line/column diagnostics or failing test names back to the model for up to `maxRepairAttempts` (default `3`) attempts. Failing tests in the **Tests** tab also offer a one-click **Fix with AI** button.

### 3. Plugin projects, manifest form, sandbox stage, build, export & install

Open the bottom panel's **Plugin** tab to manage the full plugin project in the same window:

- **Start from a starter or prompt:** Pick any starter (`panel`, `side_panel`, `menu_action`, `header_button`, `chat_badge`, `widget`, `settings_page`, `automation`, `watcher`, `command`, `chart`, `confirmed_action`) or describe what you want in the assistant bubble.
- **Project files:** Click any file (`documents/*.loom`, `plugin.json`, `l10n/*.json`, `tests/*.test.loom`, `tests/*.mock.json`) to open it in the editor. Plain files switch the editor into validation mode and pause the preview. Use **+ l10n** to add `l10n/en.json` / `l10n/ru.json` and **+ Asset…** to import PNG/JPEG images into `assets/` (clicking an asset shows its size and `Image("…")` usage without overwriting the code view).
- **Manifest form (`StudioManifestForm`):** Edit `name` and `version`, choose required or optional permissions, give each a user-facing reason and add exact HTTPS hosts as individual `network:<host>` permissions, add or remove extension points, and see live validation matching `LoomPluginManifest.validate()`.
- **Sandboxed extension-point preview (`StudioStageWindow`):** Click **Run** next to any extension point (`floatingPanel`, `sidePanel`, `widget`, `chatListBadge`, `messageMenu`, `chatMenu`, `chatHeader`, `chatInputAccessory`, `command`, `link`, `settings`, or background `timer`/`newMessage`) to open it in a dedicated sandbox stage against the offline fixture account (`StudioFixtureBackend`). The stage has no Telegram write backend and blocks external URLs.
- **Build & Export `.loomplugin`:** **Build** compiles and validates the package, reporting its SHA-256 content digest, permissions, extension places and budgets (`StudioBuild`). **Export .loomplugin…** writes a source-only ZIP via `LoomPluginArchive.export` containing `plugin.json`, `documents/`, `assets/`, `l10n/`, and `integrity.sha256` (never `tests/` or `.loomb`), with an optional `Sign` hook (`signature.json`) and `VerifySignature` verification.
- **Install:** Export the draft, then publish it to the official repository or sign it with the running app's developer certificate. Start installation from **Settings → General → Plugins**. The app reviews the package and asks for permission grants before it installs.

## Safety

- **Untrusted `.user` source compiled in XPC:** In Telegram, `AssistantStudioEnvironment.compile` defaults to `LoomPluginPackage.compileIsolated` (`LoomCompilerXPC`), and `StudioWorkbench` configures `LoomEditorConfiguration.trust = .user` with `isolatedCompiler` so live editor previews compile through the same isolated compiler and `LoomPluginRuntime.validate` rules.
- **Permissions and writes:** Telegram asks the user to grant permissions in its consent sheet. Telegram writes require app-owned confirmation (`plugin.writeConfirm`). The sandbox preview and stage have no write backend.
- **Undo & rollback ledger:** Every draft change (`addon_new`, `addon_write`, hand edits, manifest form edits, asset imports) records a pre-change snapshot in `StudioEditLedger` (`assistant-studio/edits/`). Every `addon_write` row in the standalone assistant bubble shows an **Undo** button that restores the snapshot and records a reversible undo entry. Applied plugin versions are snapshotted in `BuildLedger` (`assistant-studio/history/`) for **Rollback**.
- **Tool inputs:** The developer window sends text-only requests to Dictator and executes only allowlisted tool calls locally through `StudioToolGuard`. The guard checks the project ID, tool arguments, control characters, taint and call limits. Telegram's regular assistant path still uses Dictator's `InjectionGuard` for its own tool calls.
- **Preview isolation:** Draft reads stay inside the project. The editor validates documents before rendering. The editor preview and sandbox stage use fixture data and deny network requests.

## Backend & offline scripted mode

`StudioHostedModel` uses `LocalAgentClient.completeLoomDraft` to call Dictator's tool-free completion endpoint. The model returns JSON with one draft operation or a final reply. The app validates each operation, applies draft edits locally and streams their diffs in the editor. Live mode requires a Dictator build that supports `/v1/loom/draft`.

For tests and offline demos, `StudioScriptedModel` accepts Swift steps or a JSON script:

```json
{
  "turns": [
    [
      { "plan": ["Start from the panel starter", "Make the title blue"] },
      { "say": "Starting a panel." },
      { "call": "addon_new", "args": { "kind": "panel", "name": "Unread" } },
      { "write": "documents/main.loom", "replace": [".id(\"title\")", ".color(.blue).id(\"title\")"] }
    ]
  ]
}
```

## Architecture

| Piece | File |
| --- | --- |
| Editor streaming marks, AI caret, plain-file mode | `packages/Loom/Sources/LoomTools/Editor/EditorAssistantSupport.swift` |
| Source-only `.loomplugin` archive writer, integrity hash & signing hook | `packages/LoomPlugins/Sources/LoomPlugins/PluginArchive.swift` |
| Line diff & 60 Hz edit streamer | `packages/AssistantStudio/Sources/AssistantStudio/StudioDiff.swift` |
| Draft edit undo ledger (`StudioEditLedger`) | `packages/AssistantStudio/Sources/AssistantStudio/StudioEditLedger.swift` |
| Tool input guard (`StudioToolGuard`) | `packages/AssistantStudio/Sources/AssistantStudio/StudioToolGuard.swift` |
| Hosted (`LocalAgentClient`) & scripted models (`StudioModel`) | `packages/AssistantStudio/Sources/AssistantStudio/StudioModel.swift` |
| Developer session, verification & self-repair loop | `packages/AssistantStudio/Sources/AssistantStudio/StudioDeveloperSession.swift` |
| Manifest form & validation (`StudioManifestForm`) | `packages/AssistantStudio/Sources/AssistantStudio/StudioManifestForm.swift` |
| Panel, bubble & stage Loom documents (`StudioPanelDocuments` loads them) | `packages/AssistantStudio/Sources/AssistantStudio/Loom/studio.plugin.panel.loom`, `studio.bubble.loom`, `studio.stage.loom`; loader `StudioPanelDocuments.swift` |
| Plugin panel (`StudioPluginPanel`), standalone assistant bubble (`StudioFloatingBubble`), shared Loom host (`StudioLoomScreen`) & editor workbench | `packages/AssistantStudio/Sources/AssistantStudio/StudioPluginPanel.swift`, `StudioFloatingBubble.swift`, `StudioLoomScreen.swift`, `StudioWorkbench.swift` |
| Sandboxed extension-point stage (`StudioStage`, `StudioStageWindow`) | `packages/AssistantStudio/Sources/AssistantStudio/StudioStage.swift` |
| Standalone lab & headless captures (`StudioDeveloperLab`, `assistant-lab`) | `packages/AssistantStudio/Sources/AssistantStudioLab/StudioDeveloperLab.swift` |
| App Debug wiring (⌘⌥L, Demo, Editor button, `LocalAgentClient`) | `Telegram-Mac/packages-integration/hooks/LoomDebugPreview.swift`, `LoomPluginsInstall.swift` |

## Verification

```sh
swift test --package-path packages/LoomPlugins -j 4 -Xswiftc -num-threads -Xswiftc 4 --filter PluginArchiveTests
../loom-ui-refactoring/tools/testcache.sh "$PWD" -- --filter "EditorAssistantSupportTests|LoomEditorTests"
swift test --package-path packages/AssistantStudio -j 4 -Xswiftc -num-threads -Xswiftc 4
swift run --package-path packages/AssistantStudio -j 4 -Xswiftc -num-threads -Xswiftc 4 assistant-lab --shot /tmp/assistant-shots
```
