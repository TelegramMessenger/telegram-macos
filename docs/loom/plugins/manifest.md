# Plugin manifest and package

`plugin.json` is required at the package root. The format version is `1`; `minimumEngineVersion` names the oldest [plugin engine](#engine-versions) the plugin runs on.

```json
{
  "format": 1,
  "id": "org.example.notes",
  "name": "Notes",
  "version": "1.0.0",
  "author": "Example",
  "minimumEngineVersion": "1.0.0",
  "documents": { "notes": "documents/notes.loom" },
  "permissions": [
    { "id": "store", "required": true, "reason": "Keep your notes between sessions." },
    { "id": "links:help.example.com", "required": false, "reason": "Open the notes help guide when you request it." }
  ],
  "extensions": [{ "point": "sidePanel", "id": "notes", "document": "notes", "title": "Open Notes" }]
}
```

| Field | Contract |
| --- | --- |
| `format` | Integer `1`. |
| `id` | Stable dotted ID, at most 100 bytes. Each segment starts with a lowercase ASCII letter and permits lowercase letters, digits, hyphens and underscores. |
| `name`, `author` | Display values, each at most 100 UTF-8 bytes. |
| `version`, `minimumEngineVersion` | Three unsigned decimal components with no padding or suffix. An installed release updates only to a higher version. Telegram refuses a plugin whose `minimumEngineVersion` is above its own engine with an alert that names the needed and current engine and offers **Update Telegram** (the app's updater, or its App Store page), and an update that needs a newer engine leaves the installed version in place. |
| `documents` | Up to 24 entry document IDs mapped to distinct source paths inside `documents/`. Multiple extensions may reference one entry. A document can also import relative `.loom` modules from `documents/`. |
| `permissions` | Each entry has a unique supported `id`, a Boolean `required` flag and a non-empty `reason` of at most 400 UTF-8 bytes. See [Permissions](permissions.md). |
| `bot` | Optional `{username, origin, key}` for [`bot.call`](#calling-the-plugins-bot): the bot's Telegram username without `@` (4–32 letters, digits or underscores, starting with a letter), its Telegram Serverless origin `https://app<digits>.tgcloud.ai`, and a shared signing key of 32–128 hex characters. Optional `longPoll`: 1 to 4 endpoint names that `bot.call` waits up to 30 seconds for instead of 15, for [long polling](realtime.md#long-poll-through-the-bot) (engine 1.9.0). Requires the `bot.call` permission, and `bot.call` requires a `bot`. The `payments` permission also requires a `bot`: `plugin.pay` accepts only invoices this bot issued. |
| `updates` | Optional `{"repository": "https://github.com/<owner>/<repo>", "path": "<folder>"}`: where Telegram looks for [automatic updates](#automatic-updates-from-github). Only `github.com` repositories; `path` (optional, up to 8 folders of letters, digits, `.`, `-` and `_`) names the folder that holds `index.json`. Apps before this field ignore it, so declaring it needs no newer engine. |
| `assetHashes` | Optional map from bundled asset paths to lowercase SHA-256 hex digests. Model and sound assets require a matching asset hash or a verified package integrity file. |
| `extensions` | Up to 24 contributions. Each has a unique `id`, a `point`, a document ID, and a `title`. Link and command entries require a `trigger`. Timer entries require an `interval` in seconds. Widget entries accept an optional `size` (`"compact"` or `"medium"`). Page, modal, tab, side panel, floating panel, settings, `chatListMenu` and `emptyChat` entries accept `header`: `"app"` (the default) or `"plugin"` for a [full-height surface](extension-points.md#full-height). Page and `chatListMenu` entries accept `keepInNavigation: true` to stay in the navigation stack while a chat they open sits on top ([Keeping a page in navigation](extension-points.md#keeping-a-page-in-navigation)). A plugin declares at most one `emptyChat` entry ([The empty chat area](extension-points.md#the-empty-chat-area)). Tab entries accept an optional `icon`: an SF Symbol name such as `"star.fill"` (lowercase letters, digits and dots, at most 64 bytes) for the tab bar; Telegram shows the puzzle piece when it's missing, malformed or not available on the user's macOS. `chatHeader` entries accept an optional `chats` list that limits the button to some chats ([Chat header scope](extension-points.md#chat-header-scope)). |

Declare each network domain as its own `network:<host>` permission and each link destination as its own `links:<destination>` permission. Allow up to 16 entries of each kind. WebSocket hosts are `socket:<host>` permissions, at most 4 ([Real-time plugins](realtime.md)). Use exact lowercase DNS hostnames, `links:telegram` for Telegram links (`tg://` and `t.me`) or `links:*` for any supported public web host. Give each entry a reason that explains what feature needs it. For localized reasons, add keys such as `Permission.store` and `Permission.links:help.example.com` to the plugin’s `l10n/<locale>.json`. Telegram falls back to the manifest reason when no translation matches.

### Engine versions

The app's plugin engine is `LoomPluginVersion.current`. Declare the lowest version that has every feature the plugin uses; `loom-plugin check` prints what the package needs, and `check` and `pack` fail when `minimumEngineVersion` is lower. Every app up to beta 283692 accepts only `1.0.0`, so any higher number keeps those apps from installing a plugin they would run wrong.

| Version | Added |
| --- | --- |
| `1.0.0` | Plugins as shipped up to beta 283692 |
| `1.1.0` | `emptyChat` entries, `keepInNavigation`, developer-signed packages |
| `1.2.0` | One-shot Physics, `p2d` and Particles in pages, panels and tabs |
| `1.3.0` | While no chat is attached, every composer line goes to `on composerInput` and `on composerCommand`; the composer follows the chat's send rights |
| `1.4.0` | `bot.call` and the manifest's `bot` |
| `1.5.0` | `Physics(continuous: true)` game worlds in pages, tabs and emptyChat panes, several `Physics` containers per document, `p2d.steer`, `Sprite` over `pixels` art, `on tick` and `on fixedTick` next to a continuous container |
| `1.6.0` | `haptic.tap` and `haptic.pattern`: Force Touch trackpad feedback as the result of a user action |
| `1.7.0` | `Scene3D(…).ascii(…)`: the scene redrawn every frame as SF Mono glyphs on the GPU, and `.ascii(.water \| .grass \| .glow \| .plain)` on 3D nodes, under the `Scene3D` budgets |
| `1.8.0` | Twice the package limits: 128 KiB per source file, 16 MiB per package, 2,048 nodes, 8,192 expressions, 1,024 actions, 64 sources, 512 state slots and 2 MiB compiled per document, 32 models with up to 64 clips each, 64 sounds in 12 MiB (96 MiB decoded), 128 `assetHashes` entries. Character animation on `Model`: `.footIK`, `.lookAt`, `.springBones`, `.locomotion` and additive `.mix` layers with footstep events; `Model(…).part(name)` draws one node of a model; `g3d.time()` reads the scene clock; `on hover3d` and `.hoverable`; `.material(.glyphs(…))`, `.material(.water(…))`, `GlyphGrass`, `Scene3D(vignette:, tiltShift:, shadowStrength:, shadowAmbient:, contactShadows:)`, `.hoverPaused`, `.footIK(dust:)`, `.sway` and `GlyphGrass(push:)`; `Particles3D` and `loom:weather`; `Model .meshes(hide:, show:)`; up to 4 `Scene3D` views drawn in one page (more than one `Scene3D`, or one inside `for`), each with its own camera; `Scene3D(wetness:, mist:, frost:, gust:, cloudShadows:)`; `NavGrid` with `g3d.path`, `g3d.reachable` and `g3d.nearestFree`; readable ASCII: `.ascii(quiet:, outline:, focus:, groundDim:, aerial:, aerialRange:, crisp:, levels:)` on a `Scene3D`, `.ascii(.hero)` and `.ascii(style, exposure:, fill:, edges:, detail:, tint:, tintMix:)` on 3D nodes; the `share` permission with `plugin.snapshot` and `plugin.share` ([Sharing](permissions.md#sharing)) |
| `1.9.0` | The `payments` permission with `plugin.pay(link)`: Telegram's own Stars payment sheet for an invoice link of the plugin's own bot ([Payments (Stars)](permissions.md#payments-stars)); `socket:<host>` permissions with `socket.connect`, `socket.send` and `socket.close`, and the manifest bot's `longPoll` endpoints ([Real-time plugins](realtime.md)) |

### Calling the plugin's bot

`await bot.call(name, input)` posts `input` (a record, at most 64 KiB as JSON) to `<origin>/api/<name>` and resolves with the endpoint's `result`. `name` matches `[A-Za-z_][A-Za-z0-9_]{0,63}`. Telegram signs the user in with the init data Telegram issues to this user for the bot (`Authorization: TMA <base64 init data>`, cached for 50 minutes and fetched again once on a 401) and sends `{payload, ts, plugin, version, sig}`, where `payload` is the input's JSON text, `ts` is Unix seconds and `sig` is the lowercase hex HMAC-SHA256 keyed with the UTF-8 bytes of the manifest's `key` text over `name + "\n" + ts + "\n" + payload`. The document never sees the key. A failure is `{type, message, parameters}` with `type` `ENDPOINT_ERROR` or `UNAUTHORIZED` (from the endpoint's `{ok: false, description, error_type, parameters}`), `NETWORK`, `DENIED` (no grant, a background entry), `LIMIT` or `INVALID`. Calls run only in foreground entries, 4 at a time and 20 in 10 seconds per plugin, with a 512 KiB answer and a 15 second deadline (30 seconds for the bot's `longPoll` endpoints); the answer is parsed in the sandboxed asset service. The install review names the bot (“Call @name”) and treats it like a network destination. To sell things for Stars, an endpoint creates the invoice with `createInvoiceLink` and the plugin passes the link to `plugin.pay` ([Payments (Stars)](permissions.md#payments-stars)). `loom-plugin run` and `page-shot` take `--bot-fixtures <dir>` to answer from `<dir>/<name>.<input.action>.json` or `<dir>/<name>.json` instead (a file holding `{"ok": false, ...}` answers like a failed endpoint; a missing file fails with `ENDPOINT_ERROR` and `parameters.code` `NO_FIXTURE`).

A release package is a single-root `.loomplugin` ZIP with regular files under `documents/`, `assets/`, and `l10n/`. Keep `.loom` sources under `documents/` and use the author runner to pack the ZIP. Telegram rejects `.loomb` entries, symlinks, path escapes, duplicate members, and archives larger than 8 MiB either compressed or expanded. The limit is 128 files and 64 KiB per source (every file outside `assets/`), and up to 32 plugins may be installed per account. A plugin that declares `"minimumEngineVersion": "1.8.0"` gets twice the room: 16 MiB per package and 128 KiB per source. The same declaration doubles the per-document budget (1,024 → 2,048 nodes, 4,096 → 8,192 expressions, 512 → 1,024 actions, 32 → 64 sources, 256 → 512 state slots, 1 → 2 MiB compiled), the asset counts (16 → 32 models, 32 → 64 clips per model, 32 → 64 sounds, 6 → 12 MiB of sounds and 48 → 96 MiB decoded) and `assetHashes` (64 → 128 entries). A package over the old limits that declares a lower version is refused with a message that names the limit and asks for 1.8.0, so older Telegram versions refuse it with "Update Telegram" instead of failing on its size; `loom-plugin check` prints the budget each document gets. Telegram compiles sources in the sandboxed LoomCompilerXPC service on install and startup (no on-disk bytecode cache).

To bundle glTF (`.glb`, or `.gltf` with embedded buffers), USDZ or OBJ models or use `Model(...)`, declare `assets.3d` with a reason such as “Show the bundled animated character.” Set `required` to `false` if the plugin works without its models. Telegram shows the reason and the model capability in the install review. See the [3D model asset limits](../engine/3d-models.md#plugin-packages-loomplugins).

To play sounds, declare `audio` with a reason such as “Play the game’s sound effects.” Bundle `.wav`, `.caf`, `.m4a` (AAC or Apple Lossless) or `.aac` (ADTS) files under `assets/`: at most 32 files, 2 MiB each and 6 MiB together (64 files and 12 MiB with engine 1.8.0), up to 60 seconds, 8–192 kHz and 8 channels (decoded to at most stereo at 48 kHz). AAC and Apple Lossless must be mono or stereo (3 to 8 channels are refused); only PCM may have more. HE-AAC plays only its core, at half its sample rate. The bytes must match the extension, and each file needs an asset hash or a package integrity file. Telegram decodes them on install and startup in the sandboxed AudioDecodeService and checks the decoded PCM again in the app. Refer to a sound by its file name, with or without the extension: `audio.play("jump.wav")`, `.sound("engine", loop: true)`. Built-in `builtin:` sounds need the grant too. See [Loom audio](../engine/audio.md).

Put the Settings icon at `assets/icon.png`. Use `Image("icon.png")` for top-level bundled assets, or pass tokenized `peer:`, `photo:`, and `sticker:` keys returned by `telegram.*` records to delegate to the sandboxed host image provider (downscaled to at most `128×128` px, gated on `isPeerVisible` and read grants). Each decoded PNG or JPEG asset is limited to 1024 pixels on each side and 512 KiB of encoded data, with a total decoded pixel budget of one megapixel per view. Localize a string with `l10n("Key")` and declare it in a JSON string map such as `l10n/en.json`. Lookup overlays the primary language and exact locale on the English table, then uses the key for missing strings.

`integrity.sha256` optionally records the lowercase SHA-256 digest, with an optional trailing newline. The hashed stream starts with `LoomPluginPackage1` and a NUL byte. In ascending path order, append each path's big-endian 64-bit UTF-8 length, its UTF-8 bytes, the file's big-endian 64-bit length, and its bytes. The digest covers all files except `integrity.sha256` and `signature.json`. The `pack` command generates the integrity file.

New installations require `signature.json` with a `keyID` and base64 `signature`. For the official key ID, `telegram-plugins-v1`, the signature is Ed25519 over the binary 32-byte package digest. For the developer key ID, `app-developer-cms-v1`, the signature is attached CMS SignedData with a single signer and the binary 32-byte digest as the content. The signer must use SHA-256 with an RSA or ECDSA key, with or without signed attributes. A sandboxed helper parses the CMS and returns only the signature, its algorithm and the signed attributes; Telegram then checks that signature itself with the public key of the running app's exact leaf certificate, and with signed attributes also checks their content type and the SHA-256 message digest of the package digest. The signer identity displayed in Settings includes the app's signing team when available.

## Repository format

Set `LOOM_PLUGIN_REPOSITORY_URL` to the HTTPS base URL and `LOOM_PLUGIN_PUBLISHER_KEY` to the base64 raw 32-byte Ed25519 **public** key in the Telegram target's build settings. The app reads them from its signed Info.plist. Repository installs require both settings. Local files require the running app's developer certificate. Keep plugin signing keys separate from app update keys.

- `GET <base>/index.json` returns a JSON envelope with `payload` (base64-encoded UTF-8 JSON) and `signature` (a `keyID` and base64 `signature`). Sign the ASCII bytes `LoomPluginRepositoryIndex1` followed by NUL and then the decoded payload bytes. Use `telegram-plugins-v1` as the key ID.
- The payload has `format: 1` and `entries`. Each entry has `id`, `name`, `author`, `version`, and lowercase hexadecimal `digest`. Publish at most one current release for each ID. The client caps the index response at 1 MiB and accepts at most 2,048 entries.
- `<base>/plugins/<id>` is the link users paste. `GET <base>/packages/<id>/<version>.loomplugin` supplies the archive. Its package signature and the digest, version and identity from the signed index must agree. Serve both endpoints without redirects.

## Automatic updates from GitHub

A signed plugin that declares `updates` is checked 30 seconds after launch (at most once every 15 minutes across relaunches), then every hour while Telegram runs, and from **Check for Updates** in its details. **Update Automatically** in the details turns background updates off for one plugin, and **Update Plugins Automatically** under the plugin list turns them off for all; a manual check still works. Nothing is checked while plugins are unavailable (Lockdown Mode, passcode lock, private mode) or when the runtime has no network. Unsigned packages, Loom Developer projects and edited copies never update this way.

Telegram reads `https://raw.githubusercontent.com/<owner>/<repo>/HEAD/<path>/index.json` from the default branch:

```json
{
  "format": 1,
  "plugins": [{
    "id": "org.example.notes",
    "version": "1.2.0",
    "minimumEngineVersion": "1.5.0",
    "url": "https://github.com/example/notes/releases/download/v1.2.0/org.example.notes-1.2.0.loomplugin",
    "sha256": "<lowercase SHA-256 of the .loomplugin file>",
    "size": 48213
  }]
}
```

- The index is at most 256 KiB with at most 256 entries and distinct ids; one invalid entry rejects the whole file. `url` must be a release asset of the same repository: `https://github.com/<owner>/<repo>/releases/download/<tag>/<file>.loomplugin`, with the tag and file name made of letters, digits, `.`, `-` and `_`. `size` is the exact file size, at most the package cap (8 MiB, or 16 MiB for a plugin that declares engine 1.8.0).
- Requests go only over HTTPS to `github.com`, `raw.githubusercontent.com`, `objects.githubusercontent.com` and `release-assets.githubusercontent.com`, follow at most 5 redirects within those hosts, and carry no cookies or credentials. The index is parsed by the sandboxed metadata service and the package by the asset service, like every other plugin input.
- An update installs only when the file's size and SHA-256 match the entry, its signature verifies, its signer is the installed plugin's signer, its id and version match the entry, its version is higher than the installed one and its `minimumEngineVersion` is within the app's engine. An update that keeps the plugin's permissions (and its `bot`) installs silently and shows “<Name> updated to version <version>”. An update that asks for a new permission, or a new required one the user turned off, waits in the plugin's details under **Review Update**, which opens the normal review sheet. An entry that needs a newer engine shows “requires a newer Telegram” with **Update Telegram**.

To publish an update: raise `version` in `plugin.json`, pack and sign the package, create a GitHub release in the repository named by `updates` and attach the `.loomplugin` file, then commit `index.json` (in `path`, on the default branch) with the release asset's URL, `sha256` (`shasum -a 256 file.loomplugin`) and `size` (`stat -f %z file.loomplugin`). Debug builds read `TG_PLUGIN_UPDATE_FEED=<index.json path, file:// URL or GitHub https URL>` instead of each plugin's feed; a local index may name packages by paths relative to itself.

## Signing a local developer package

Pack the source folder with `loom-plugin pack`, convert the printed hexadecimal digest to its 32 binary bytes, and sign those bytes with the certificate used to sign your running app. On macOS, `security cms -S -u 6 -H SHA256 -N "<certificate name>" -i digest.bin -o signature.cms` produces an attached CMS signature. Base64-encode the CMS file, put it in `signature.json` with key ID `app-developer-cms-v1`, and add that file at the root of the ZIP. Select it with **Open Signed File…**. An unsigned or ad-hoc app build has no certificate it can use for this route.
