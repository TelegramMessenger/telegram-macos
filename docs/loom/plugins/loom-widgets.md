# Loom widgets in messages

Dictator (the AI Assistant's harness) sends widgets into the AI Assistant chat as Loom source. This is the payload both sides follow. Dictator's implementation is `tools/agent-harness/Sources/LoomWidgetKit/LoomWidget.swift`; its tests (`tools/agent-harness/Tests/HarnessCoreTests/LoomWidgetTests.swift`) pin the format.

## Payload

The harness action that delivers a widget (`params["widget"]`, read by `AIAssistantRecord.Widget`) carries Loom only. Dictator no longer sends HTML widgets; the app keeps showing old HTML widget messages already in history.

```json
{
  "chat": 123,
  "text": "",
  "widget": {
    "loom": "<the widget's .loom source, UTF-8, at most 65536 bytes>",
    "loomVersion": 1,
    "width": 0,
    "height": 0,
    "name": "weather",
    "state": { "city": "Berlin" }
  }
}
```

| Key | Meaning |
|---|---|
| `loom` | The source. Required. |
| `loomVersion` | `1`. A version the app doesn't know shows the "not supported" state. |
| `width` | 0 = the bubble's width, else 200-600 pt. |
| `height` | 0 = the content's height (preferred), else a fixed height up to 16384. |
| `name` | Optional: the widget's folder in the VM; `request` events go to its handler (the widget handler pipeline). |
| `state` | Optional JSON object, at most 16 KB: initial values for the document's state slots, applied after compiling. Unknown slots are ignored. |

There is no `html` key and never a bytecode key. The app must ignore (or refuse) any compiled form and must not decode `loom` as a `Document`.

## Compiling and running

- Compile `loom` with `LoomCompilerClient.shared.compilePlugin` (the XPC compiler, `.user` trust, `LoomPluginLibraries.declarations()`, the add-on components from `LoomAddonPrelude`) with a module resolver that refuses every import, `sourceID` `"widget"`.
- Validate with `LoomPluginRuntime.validate` against a manifest with no permissions, no network domains and no link destinations. Additionally refuse any document whose `functions` contains a name starting with `plugin.`, `network.`, `store.` or `telegram.`. A message widget has no grants and no plugin identity.
- Run it in a `LoomView` with `trust = .user`, the chat's theme (`LoomTheme` tokens), the bubble's width, and the `state` values as `initialState`.
- On a compile or validation failure show the "not supported" state with the reason.

## Dictator's send gate

Dictator never sends a widget it hasn't verified: it compiles the source with the same libraries, trust and limits (64 KB source, 16 KB state), runs `LoomPluginRuntime.validate` and the call rules above, treats compiler warnings as errors, and renders it headlessly in the light and dark themes at the requested width and height with no runtime errors (`LoomWidget.verify`). A failure goes back to the model with line and column; after five failed attempts in a row it stops and the model answers in text. The app still recompiles the source in its XPC service and never trusts Dictator's result.

## Events

The widget talks to the app only through `emit`:

| Event | Arguments | App does |
|---|---|---|
| `ask` | text, 1-60 bytes, not starting with `/` | Posts the text as the user's next message in the AI Assistant chat (one every 3 s per widget, refused while the assistant is answering). |
| `request` | data, 1-64 bytes | Only for widgets with a `name`: runs the widget's handler through the harness. Writes the handler's output (at most 1024 bytes) as a string into the `response` slot, or the error into `responseError`, when the document declares those slots. One request at a time. |

Every other event is ignored. Dictator's preview reports other events to the model so they never ship.

## Limits

`LoomWidgetProfile.validate` applies: 1024 views, 4096 expressions, 512 actions, 128 state slots, 12 sources, 512 KiB compiled, no vectors. Source at most 64 KB; `state` at most 16 KB. The views and modifiers come from [the add-on view list](README.md#views-and-native-components); widgets also get `Particles` and the capped game profile.

## In the app

- `AIAssistantRecord.Widget` (`tools/agent-harness/Packages/LocalAgent`) keeps `loom`, `loomVersion` and `state` (as `loomState`, re-serialized JSON) next to the record. A widget with `loom` needs no `html`. A payload with a key naming a compiled form (`loomb`, `bytecode`) is stored with version 0, so it shows the failure state and is never compiled.
- `ChatCustomContentsProtocol.widgetRequest(messageId:data:completion:)` (`packages/ChatModeTypes`) carries widget requests (`ask:` + text, or the data) to the custom chat contents; `ChatCustomContentsProtocol.loomWidget(_:)` gives `ChatCompactLoomWidgetItem` (`packages/ChatUI`) the widget of a message; the legacy `ChatLoomWidgetRowItem` was removed alongside the legacy `ChatRowItem` hierarchy.
- `packages/LoomWidgets` does the rest and has no Telegram dependencies:
  - `LoomWidgetPayload.parse` checks the version, the 64 KB source and 16 KB state limits, refuses source that starts with the `LOOM` bytecode magic or contains NUL, and turns `state` into Loom values.
  - `LoomWidgetCompiler` compiles through `LoomCompilerClient.compilePlugin` in the XPC service with a resolver that refuses every import, then runs `LoomPluginRuntime.validate` with an empty manifest and refuses `plugin.`, `network.`, `store.` and `telegram.` calls. It caches up to 32 outcomes by source and doesn't cache transient service failures.
  - `LoomWidgetSession` runs the document in a `LoomView` at `.user` trust with only the standard libraries (no plugin, store, network or Telegram implementations), the chat theme's tokens and `state` applied to the slots the document declares. `ask` needs a direct click, 1-60 bytes, no leading `/`, one per 3 s; `request` needs a named widget, 1-64 bytes, one at a time, and writes at most 1024 bytes into `response` or a reason (`notAllowed`, `busy`, `tooLarge`, `timeout`, `failed`) into `responseError`. Other events are ignored.
- Compared with HTML widgets a Loom widget gets less: no account identity, wallet, clipboard, public data polling or per-message storage.
- Tests: `swift test --package-path packages/LoomWidgets` (a widget renders with its state and answers a request, bytecode and oversized payloads are refused, plugin/store/network/Telegram/account imports and smuggled plugin calls are refused).
