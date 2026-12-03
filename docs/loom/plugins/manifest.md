# Plugin manifest and package

`plugin.json` is required at the package root. The format version and plugin engine version both start at `1` and `1.0.0`, respectively.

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
| `version`, `minimumEngineVersion` | Three unsigned decimal components with no padding or suffix. An installed release updates only to a higher version. |
| `documents` | Up to 24 entry document IDs mapped to distinct source paths inside `documents/`. Multiple extensions may reference one entry. A document can also import relative `.loom` modules from `documents/`. |
| `permissions` | Each entry has a unique supported `id`, a Boolean `required` flag and a non-empty `reason` of at most 400 UTF-8 bytes. See [Permissions](permissions.md). |
| `assetHashes` | Optional map from bundled asset paths to lowercase SHA-256 hex digests. Model and sound assets require a matching asset hash or a verified package integrity file. |
| `extensions` | Up to 24 contributions. Each has a unique `id`, a `point`, a document ID, and a `title`. Link and command entries require a `trigger`. Timer entries require an `interval` in seconds. Widget entries accept an optional `size` (`"compact"` or `"medium"`). |

Declare each network domain as its own `network:<host>` permission and each link destination as its own `links:<destination>` permission. Allow up to 16 entries of each kind. Use exact lowercase DNS hostnames, `links:telegram` for Telegram username links or `links:*` for any supported public web host. Give each entry a reason that explains what feature needs it. For localized reasons, add keys such as `Permission.store` and `Permission.links:help.example.com` to the plugin’s `l10n/<locale>.json`. Telegram falls back to the manifest reason when no translation matches.

A release package is a single-root `.loomplugin` ZIP with regular files under `documents/`, `assets/`, and `l10n/`. Keep `.loom` sources under `documents/` and use the author runner to pack the ZIP. Telegram rejects `.loomb` entries, symlinks, path escapes, duplicate members, and archives larger than 8 MiB either compressed or expanded. The limit is 128 files and 64 KiB per source, and up to 32 plugins may be installed per account. Telegram compiles sources in the sandboxed LoomCompilerXPC service on install and startup (no on-disk bytecode cache).

To bundle glTF (`.glb`, or `.gltf` with embedded buffers), USDZ or OBJ models or use `Model(...)`, declare `assets.3d` with a reason such as “Show the bundled animated character.” Set `required` to `false` if the plugin works without its models. Telegram shows the reason and the model capability in the install review. See the [3D model asset limits](../engine/3d-models.md#plugin-packages-loomplugins).

To play sounds, declare `audio` with a reason such as “Play the game’s sound effects.” Bundle `.wav`, `.caf`, `.m4a` (AAC or Apple Lossless) or `.aac` (ADTS) files under `assets/`: at most 32 files, 2 MiB each and 6 MiB together, up to 60 seconds, 8–192 kHz and 8 channels (decoded to at most stereo at 48 kHz). The bytes must match the extension, and each file needs an asset hash or a package integrity file. Telegram decodes them on install and startup in the sandboxed AudioDecodeService and checks the decoded PCM again in the app. Refer to a sound by its file name, with or without the extension: `audio.play("jump.wav")`, `.sound("engine", loop: true)`. Built-in `builtin:` sounds need the grant too. See [Loom audio](../engine/audio.md).

Put the Settings icon at `assets/icon.png`. Use `Image("icon.png")` for top-level bundled assets, or pass tokenized `peer:`, `photo:`, and `sticker:` keys returned by `telegram.*` records to delegate to the sandboxed host image provider (downscaled to at most `128×128` px, gated on `isPeerVisible` and read grants). Each decoded PNG or JPEG asset is limited to 1024 pixels on each side and 512 KiB of encoded data, with a total decoded pixel budget of one megapixel per view. Localize a string with `l10n("Key")` and declare it in a JSON string map such as `l10n/en.json`. Lookup overlays the primary language and exact locale on the English table, then uses the key for missing strings.

`integrity.sha256` optionally records the lowercase SHA-256 digest, with an optional trailing newline. The hashed stream starts with `LoomPluginPackage1` and a NUL byte. In ascending path order, append each path's big-endian 64-bit UTF-8 length, its UTF-8 bytes, the file's big-endian 64-bit length, and its bytes. The digest covers all files except `integrity.sha256` and `signature.json`. The `pack` command generates the integrity file.

New installations require `signature.json` with a `keyID` and base64 `signature`. For the official key ID, `telegram-plugins-v1`, the signature is Ed25519 over the binary 32-byte package digest. For the developer key ID, `app-developer-cms-v1`, the signature is attached CMS SignedData with a single signer and the binary 32-byte digest as the content. The signer must use SHA-256 with an RSA or ECDSA key, with or without signed attributes. A sandboxed helper parses the CMS and returns only the signature, its algorithm and the signed attributes; Telegram then checks that signature itself with the public key of the running app's exact leaf certificate, and with signed attributes also checks their content type and the SHA-256 message digest of the package digest. The signer identity displayed in Settings includes the app's signing team when available.

## Repository format

Set `LOOM_PLUGIN_REPOSITORY_URL` to the HTTPS base URL and `LOOM_PLUGIN_PUBLISHER_KEY` to the base64 raw 32-byte Ed25519 **public** key in the Telegram target's build settings. The app reads them from its signed Info.plist. Repository installs require both settings. Local files require the running app's developer certificate. Keep plugin signing keys separate from app update keys.

- `GET <base>/index.json` returns a JSON envelope with `payload` (base64-encoded UTF-8 JSON) and `signature` (a `keyID` and base64 `signature`). Sign the ASCII bytes `LoomPluginRepositoryIndex1` followed by NUL and then the decoded payload bytes. Use `telegram-plugins-v1` as the key ID.
- The payload has `format: 1` and `entries`. Each entry has `id`, `name`, `author`, `version`, and lowercase hexadecimal `digest`. Publish at most one current release for each ID. The client caps the index response at 1 MiB and accepts at most 2,048 entries.
- `<base>/plugins/<id>` is the link users paste. `GET <base>/packages/<id>/<version>.loomplugin` supplies the archive. Its package signature and the digest, version and identity from the signed index must agree. Serve both endpoints without redirects.

## Signing a local developer package

Pack the source folder with `loom-plugin pack`, convert the printed hexadecimal digest to its 32 binary bytes, and sign those bytes with the certificate used to sign your running app. On macOS, `security cms -S -u 6 -H SHA256 -N "<certificate name>" -i digest.bin -o signature.cms` produces an attached CMS signature. Base64-encode the CMS file, put it in `signature.json` with key ID `app-developer-cms-v1`, and add that file at the root of the ZIP. Select it with **Open Signed File…**. An unsigned or ad-hoc app build has no certificate it can use for this route.
