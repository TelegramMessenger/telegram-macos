# Making a skin

The step-by-step guide for a Telegram skin: a checked-in official skin, a local skin file, or a draft an agent edits live. The rules are in [architecture.md](architecture.md); the engine's model is `loom docs skins`; every field, token and palette key is `loom docs telegram-skins`.

## 1. Decide what changes

| The change | Use |
|---|---|
| Spacing, radii, row heights, font sizes | `style.tokens` |
| Colours of Loom screens | `style.day`, `style.night` |
| Colours of the whole app: bubbles, message text, lists, chat background | `style.palette` |
| An icon's colour everywhere | `theme.icons` (icon key to a palette role) |
| Title bar, menus, scroll indicators, wallpaper; drawer, box, page and menu timing | The window keys in `style` (`motion` for timing) |
| The shape or layout of a part: bubbles, modal footers, alert buttons, chat list rows | A contract implementation in `components` |
| A part with no contract | Add the contract first (section 6) |

Start with tokens and colours. Write a component only when they can't express the design. A literal size in a core document (a row height, an avatar, a margin) becomes a token when a skin needs it different: a `let` at the top of `prelude.loom`, its default in `LoomPrelude.styled` (the only lets a skin's `style.tokens` replace), its range in `LoomSkinPackage.ranges` and a row in `skins.md`; the document then reads the `let` (`pickerRowHeight`, `menuIconGap`). Message history rows are measured off the main thread, so their geometry (gaps, userpics, button and media sizes, the wide layout) is a key of `chat.history.metrics` instead: its default in that document's `row` record, a field in `ChatHistoryMetrics`, a range in `LoomSkinPackage.ranges` and a row in `skins.md`; a token with the same name replaces it (`bubbleGap`, `wideAvatars`, `stickerSize`). A token reaches a document through its `stripMetrics`, so a token that changes behaviour (`selectionInHeader`) is read in every document that decides it and in every handler that takes the affected state (the composer's transition, editor, input access and line measure); a plan document a host runs in a bare runtime (`chat.input.accessory.policy`) sees no tokens.

Bundled documents accept up to 64 top-level `meta` entries. Group related defaults in a record and read its fields when applying the validated overrides. The app build decodes each compiled document with the bundled limits. A standalone Loom test can pass even when that decode would fail.

For translucent backgrounds made of overlapping paths, combine the opaque paths in a mask and apply the fill once. Check the joins in both day and night modes.

## 2. Find the contract

- On the screen: find the element id with `tools/tgdev/tgdev tree` in the running Debug app or `loom tree <screen>` offline, then search the contracts for it.
- By words: `loom skin-contracts --markdown | grep -i bubble`, or `loom_skin_contracts {"query": "bubble"}` from an agent.
- Read the default implementation and its exact signature: `loom docs BubbleFrame` (or `loom_component {"name": "BubbleFrame"}`). It lives in `packages/LoomTelegram/Sources/LoomTelegram/Resources/families/<family>.loom` or `prelude.loom`.
- Check `protected` in `contracts.json`: only official skins implement protected contracts, and they reach protected screens only through the protected prelude.

## 3. A checked-in skin

1. Create `skins/<id>/manifest.json` (format 2): `formatVersion`, `id`, `name`, `author`, `platform: "macos"`, a semantic `version`, `extends` (usually `desktop-base`), and the build and Loom ranges. Copy `skins/tdesktop/manifest.json` and change `id`, `name` and `version`.
2. Add tokens to `style.json`, colours to `palette.json` (day and night side by side) and icon roles and slots to `theme.json`. Pack and verify before writing any component:
   ```sh
   python3 -B skins/pack.py skins/<id> --check
   tools/skins/verify <id>
   ```
   `--check` runs the app's own validation (`tools/loom/loom skin-check skins/<id>`, `--user` for the limits of an imported skin): what it refuses, the app refuses at launch and falls back to the built-in design.
3. For each contract you change, add `skins/<id>/components/<Name>.loom` with the exact signature; the packer takes its version from `contracts.json`. Start from `BuiltIn()` and change one case:
   ```loom
   component AlertActions(ok, confirm = nil, enabled = true, destructive = false, monochrome = false, destructiveTint = "red", glass = nil, secondaryColor = "darkGrayText", stacks = false, width = 280, okTextWidth = nil, exactWidePrimary = false, cancel = "") {
       if stacks { BuiltIn() } else { HStack(spacing: 8) { Spacer(); BuiltIn() }.padding(h: 10, v: 10).fillWidth() }
   }
   ```
   Avoid using engine view names for local screen components. A local name can shadow a primitive used by a skin even when the component validates alone. Render the consuming document with each implementation.
4. Read the composition: `tools/loom/loom skin-report skins/<id>` prints the chain, the implementations and every failure with its `line:column:`. An empty `failures` is the goal.
5. Run the gates and record goldens once the shots look right:
   ```sh
   tools/skins/verify <id>             # composition, contract checks, core screen tests with the skin, golden shots
   tools/skins/verify <id> --update    # after reading every changed shot, day and night
   python3 -B tools/lint-skin-coverage --ci
   python3 -B tools/lint-skin-branches --ci
   ```
   The shots draw the skin's palette, components and tokens but not its `fontFamily`: `loom shot` and `text.measure` keep the system font under a skin profile. A height that follows the skin font (a `text.measure` row, a caption) is only proven in the app (step 6).
   Goldens hold the last landing, so other sessions' screens can already differ, and `--update` records nothing while any core test fails. To see only your change, hash every shot before and after it with verify's own `prepare` and `check_shots` (load `tools/skins/verify` with `runpy`), then copy only your screens' new hashes into `skins/goldens/<skin>.json`. A screen without a `.mock.json` has no shots, so give a changed view a mock scenario that shows it.
6. Look at the result in an isolated Debug app (`TG_ISOLATED_PROFILE=<name>`): choose the skin in Settings → Appearance → More → Skin and take day and night shots with `tools/tgdev/tgdev shot`. Editing `skins/<id>` and packing again (`python3 -B skins/pack.py --official`, which the app build also runs) re-renders the open windows (the checkout monitor in Debug builds).

   If `tools/tgdev/tgdev windows` shows only a 1×1 window with ID −1, check that the isolated app has a logged-in graphical session before taking a shot. Run `tools/skins/verify --changed <screen.loom>` for day and night fixture checks while the display is unavailable. Native slots are empty in those shots. Test the parent slot bounds and each child separately, then check their composition in the running app.

## 4. A local skin file

A user or a designer without a checkout writes the same folder by hand, starting from a copy of `skins/<id>`, and imports the folder (or a packed `.tgskin`) in Settings → Appearance → More → Skin → Add. It is an imported skin: the probe runs, protected contracts and locked screens stay out of reach, and a failing component falls back alone. `python3 -B skins/pack.py <folder> --output <file>.tgskin` packs a folder.

## 5. With an agent, live

Turn on Allow AI Tools (Settings → General → Connect AI Tools) and pair the agent. The agent creates a draft, edits it, previews it in every window and keeps editing while the app re-renders. The tools and a worked session are in [loom-dev-mcp.md](../tools/loom-dev-mcp.md#skins). In short:

```
loom_skin_create     {"skin": "square-desk", "template": "desktop-base"}
loom_skin_contracts  {"query": "bubble", "skin": "square-desk"}
loom_skin_set_tokens {"skin": "square-desk", "style": {"palette": {"day": {"accent": "#7347BE"}, "night": {"accent": "#C3A4FF"}}}}
loom_skin_override   {"skin": "square-desk", "component": "BubbleFrame", "source": "component BubbleFrame(b, m, flip = true, torn = false, fly = nil, selected = false) { … }"}
loom_skin_preview    {"skin": "square-desk"}
loom_skin_screenshot {"skin": "square-desk", "screens": ["settings.root", "chatlist.list"]}
loom_skin_reset      {}
loom_skin_export     {"skin": "square-desk"}
```

To turn a good draft into an official skin, write the export's files into `skins/<id>/` as they are, and follow section 3 from step 4.

### Inspect an offline lab with the selected skin

A lab starts before normal account setup. In a signed Debug build, enable the inspector on an isolated profile and list the screen IDs the scene actually mounts. Include embedded screens. The lab compiles those documents with the selected skin in memory and logs the origin of each one. An unsigned XPC helper can time out during this step.

```sh
export TG_ISOLATED_PROFILE=skin-lab
TG_LOOM_LAB="$TMPDIR/skin-lab" TG_LOOM_LAB_OFFLINE_ACCOUNT=1 \
TG_LOOM_LAB_SCENE=chat.history TG_LOOM_LAB_VARIANT=list-unread-last \
TG_LOOM_LAB_SCREENS=chat.history.list.drawn,chat.screen \
"$APP" -DevInspectorEnabled YES -Telegram.Skins.skin-lab.selected tdesktop
```

Set `APP` to the Debug executable. Use `TG_LOOM_LAB_DARK=1` for night. While the scene is open, use [Dev Inspector](../tools/dev-inspector.md) with the same profile. To compare the packaged documents against the checkout, set `TG_LOOM_SOURCE_ROOT=` for the packaged run. A host observing live changes should use the same resolver when loading and reloading a document.

## 6. When the visual has no contract

Don't branch on the skin in a core screen. Name the part, add the contract to its family with the built-in look as the default, register it in `contracts.json` (signature, sample, events, ids, roles, protection), call it from the core screen, add an implementation to `skins/desktop-base/components/` when the desktop look differs, repack, and prove the built-in and skinned shots pixel-identical ([architecture.md](architecture.md), section 10).

Give a component a single root when callers position it with a frame or offset. A top-level conditional can leave modifiers on a group while the visible text draws at the origin. Check the rendered positions as well as the element frames.

For an unsigned local Debug build, sign the bundled Loom XPC services with their project entitlements before signing the app. The compiler refuses to start without its sandbox. This can surface as an invalid skin response even when the CLI accepts the same package.

## 7. What an imported skin can't change

An imported skin may restyle every contract that `contracts.json` doesn't mark `protected` (1,321 of 1,587 on 2026-12-26). The rest stays closed on purpose:

| Closed | Why |
|---|---|
| The 266 `protected` contracts: wallet, stars and payment parts, sign-in fields and codes, alerts, toasts, confirmations, the modal box, the navigation bar, plugin prompts, session, call key and update notices | They show an amount, a recipient, a warning or a permission. A changed one could hide or fake what the user agrees to. An official parent's versions stay |
| Protected and locked screens (`LoomSkinPolicy.isProtected`, `LoomScreenResolver.lockedScreen`): sign-in, passcode, proxy, recovery, payments, wallet, privacy, sessions, blocked users, export, plugin permissions, AI access, app updates, Appearance and Skins | The same reason. Under an imported skin they keep the built-in components, tokens and icons, or an official parent's `protected` contracts. That also keeps the way back to another skin out of the skin's reach |
| Ten open screens that call a refused function themselves: `chatlist.list`, `chat.screen`, `chat.history.empty.view`, `chat.edit_post_suggestion`, `quick.switcher`, `invite.edit`, `affiliate.start`, `settings.editAccountInfo`, `settings.selectcolor` and `settings.selectcolor.parent` | A skin recompiles the screen it styles, and a recompiled copy may not buy Stars, open a gift auction, review a session, add an account or change paid settings. The bundled screen shows instead. To open one, move the call into a document of its own |
| `MemberPickerCard` | Its search field sends an event that the contract doesn't list, and a skin can't draw a text field of its own |
| Screens marked `meta sensitive` | They call functions that move money or change the account. No skin, official or not, reaches them |
| Logic: state, handlers, functions, imports, library calls, timers, network, new events | A skin draws. The core screen decides and acts |
| A contract's parameters, events, ids, roles and single root | The screens, tests and VoiceOver rely on them |
| Text input controls, `Media`, `Svg`, shaders, `.onDrop`, rich text with links and view masks in the skin's own screens | They could read typed text, account media or dropped files, open links past the checks, or use unbounded memory. Frames around fields are open through `FieldFrame` and its slots |
| Screens and settings without a contract, plan documents, native views | Nothing to replace yet: add the contract first (section 6) |
| Tokens, theme keys and palette keys outside the documented lists and ranges | The app validates each value, so a skin can't make a control unusable |
| More than 64 icons, 32 KiB per SVG or 512 KiB of SVG, 32 screens, 32 assets | Limits of the import, unchanged |
| Importing from files on Linux and Windows | Off until the compiler process has a sandbox there as strong as on the Mac |

## 8. Checklist

- [ ] Tokens and colours first; components only where they can't express the design.
- [ ] Every component keeps the contract's signature, events, ids and roles; `manifest.contracts` names its version.
- [ ] `skin-report` lists no failures; `tools/skins/verify <id>` passes.
- [ ] Day and night shots read well: contrast, accent on both themes, bubbles readable with the user's wallpaper.
- [ ] No protected contract in an imported skin; no change expected on locked or sensitive screens.
- [ ] Performance: no extra containers, shadows or blur in list rows; Release numbers for anything on a hot path.
