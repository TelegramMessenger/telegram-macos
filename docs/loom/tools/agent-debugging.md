# Debugging a Loom screen

Use the [screen driver](dev-inspector.md#screen-driver) first. Run `tools/loom/loom drive chatlist.list --steps '[{"press":"chat-1"}]'` to check the mock row's action. Never click coordinates. Use screenshots for appearance only.

For your own project use the [offline MCP server](loom-dev-mcp.md#check-a-project-offline). Try `loom_drive({"screen":"main.loom","steps":[{"press":"save"}],"motion":true})` or `loom_survey` for the whole project.

## Explain a frame

Run `tools/loom/loom tree input.text --element text --question "why here" --json`.
For the Create Skin mock at 340 pt the field reports `[20,23,300,28]`.
The leading VStack uses top, leading, bottom and trailing padding of
`[8,20,10,20]`. The field fills the remaining 300 pt. The PromptInput call
is at `input.text.loom:49:5`. With `LOOM_SKIN_SOURCE=skins/desktop-base`, follow
`desktop-base/components/PromptFieldFrame.loom` to its `infoInset` token.

Use `loom_tree({"screen":"input.text","tokens":2000})` over MCP or pass
`project` for a project preview. Use an element id or the returned @ path
to restrict the subtree. Paths are specific to the rendered structure.
`loom_why({"screen":"input.text","element":"text","question":"why here"})`
returns one row. Ask about color for resolved sRGB values and tokens or
truncation for plain text measurements in points. Screen MCP previews
use initial state. The CLI also plays mock scenarios. Budgets estimate
three UTF-8 bytes per token, from 256 to 64000. A trailing `more` marks
a partial result.

`loom_inspect_app` accepts the same element, question and tokens fields.
For a Debug window use `tools/tgdev/tgdev tree --element text --question here`.
Symbols depend on compilation. A stripped document without a source map
has frames but no file links. Keep running-app and inspector data local.

## Compare versions

Capture two `loom tree input.text --json` results and run
`loom diff old.json new.json --points 1 --color 2`. Replaying the source
before ae8ff0861d with the same 340×76 viewport shows
`{"element":"text","moved":[[34,22],[20,23]],"resized":[[252,28],[300,28]]}`.
The old FormPage added 14 pt inside the outer 20 pt inset.

MCP `loom_diff({"id":"s","version":0,"to":1})` compares history entries.
`loom_edit_screen` returns changes even for dry runs. The skin screenshot
result includes `changesFromBuiltin` for host screens. Geometry and
per-channel tolerances default to zero. Matching uses ids, then structural
paths. Anonymous rows can change identity on insertion. Incomplete results
are marked. Snapshot verification caches mock trees locally by PNG digest.
Unchanged trees with changed hashes are pixel-only candidates for manual
review. A missing cached baseline stays unknown. Both still fail the gate.

For a fresh checkout use `tools/skins/verify builtin --base origin/beta --changed packages/SettingsUI/Sources/SettingsUI/Loom/settings.developer.loom`. It renders the earlier mock scenarios using that revision’s prelude, theme, strings and skins with the same compiler. `tools/tgprecommit` uses the fork point with `--base` and HEAD for local edits. New layout findings fail separately from golden hash drift. The comparison identifies pixel-only differences and prints up to eight element changes per changed image. Against batch 81, the new Debug recording setting made the stack 41 pt taller in both themes on built-in and desktop-base, and 40 pt on tdesktop. A Git comparison never approves a new golden.

`loom_goto({"id":"s","version":0,"element":"title","property":"frame"})`
restores just the frame and records a new version. Omit property for the
whole node. This requires a unique literal id and an unambiguous modifier.
Omit both fields for the original whole-version navigation.

## Query a screen

`loom query input.text 'kind=textField and x > 20' --json` finds the
nested field in the old Create Skin dialog and returns zero matches after
the inset fix. Use `loom_query({"screen":"input.text","selector":"ancestor=scroll and id=text"})`
for a compact frame and call chain. Filters run before the reply budget.

Combine predicates with ` and `. Compare x, y, width or height in points.
Use `=`, `!=` or case-insensitive substring `~` with kind, role, id, path,
text, label or style fields. Examples include `color=#2481cc`,
`style.background=#ffffff`, `role=button and width < 24` and
`component=Row and label=""`. State flags include `state.disabled=false`,
`focused`, `pressed`, `offscreen`, `truncated` and `clipped`.
`overlaps` tests visible siblings. Filter by sibling or ancestor name, id
or path with `overlaps=title`, `parent=vstack` or `ancestor=FormPage`.

## Validate a layout

`loom validate input.text --json` plays the mock in light and dark. Use
`--scenario duplicate`, `--width 320` or a safe-area inset in points with
`--inset 8`. The old Create Skin returns `fieldInsets` for 34 pt on the
left and 54 on the right in both themes. The current dialog has equal
insets. The light label also raises a contrast warning. Contrast uses
resolved solid colors composited over the estimated canvas. Check imagery,
glass and the actual window background before changing the design.

The checker looks for visible adjacent stack siblings that overlap, leading
edges, spacing outside the design scale, clipping, truncation, overflow,
tappable frames below 24 pt and text contrast. Intentional exceptions
need review. MCP design review includes findings per render.
`python3 -B tools/loom/layout_gate.py --base origin/beta` checks changed
fixture screens against their base sources for built-in, desktop-base and
tdesktop. This also runs from `tgcheck --changed`. Snapshot verification
compares recorded cases against `layout-baseline.json`. Use
`--update-baseline` to lower existing counts after fixes.

## Transactional editing

`loom_edit_screen` and `loom_write_screen` stage changes in memory. They
compare mock previews in both themes, check the preview time limit and
run the sibling fixture when available. A failed transaction returns
`installed:false` with the checks and leaves both the draft and version
cursor alone. A successful installed edit creates one undoable version.
Pass `dry_run:true` to inspect without writing. A test count of zero
means the fixture was unavailable. Modules use importer compilation.

For Create Skin, adding `.padding(leading: 14)` before the final
`.fillHeight()` fails both previews and one of six tests. At x=34 the
fixture expects 272 pt and measures 286. No override is written.

A skin edit validates the composed package first. Before saving, the
bridge renders the contract sample, the added screen or a representative
label for token edits. It compares day and night against the previous
draft. `loom_skin_override` with a broken component returns
`valid:false` and `transaction.passed:false`. A render regression leaves
the draft untouched even when compilation passed. Skin samples do not
exercise every consuming screen.

## Performance gates

Run `loom budget input.text --json` or use
`loom_budget({"screen":"input.text"})`. After a warm-up the runner takes
the median of three mock runs. It reports the peak sampled footprint
increase in MiB, process CPU time, preparation through source activation,
first frame through layer flush, slowest scripted frame and the number
over 16.67 ms. These are headless timings. They exclude compilation and
display scanout. Scroll uses twelve steps when possible. The switch uses
the mock update or opens a second instance. Output identifies skipped
scrolls and the chosen switch.

| Limit | Modal, sheet, popover | Other |
|---|---:|---:|
| memoryMB | 12 | 32 |
| cpuMs | 80 | 200 |
| prepareMs | 25 | 50 |
| firstFrameMs | 50 | 100 |
| frameMs | 33.34 | 33.34 |
| hitches | 1 | 1 |

Override just the needed keys in a sibling `input.text.budget.json`,
for example `{"firstFrameMs":35,"hitches":0}`. Unknown keys fail.
`tgcheck --changed` runs the gate. The lander can run
`python3 -B tools/loom/layout_gate.py --budget-only --base origin/beta`.
A regression such as `firstFrameMs 41.200 > 35.000` exits nonzero.
Use the Release CLI on the same machine when comparing results.

## Project graph

Run `tools/tgdocs/tgdocs graph input.text --json` or `loom_graph({"query":"input.text"})`. Compiler calls identify PromptInput and the PromptFieldFrame contract. Action bytecode identifies writes to edited, finished and valid. The result separates source subscriptions, host actions, libraries, state, functions and handlers. A stripped document reports `symbols:false` when component links are missing.

Use `loom graph PromptInput --limit 1 --json` to find input.text in the reverse direction. A library or qualified function works too. Follow `next` with `offset` until absent. MCP scans up to 32 screens per reverse page, including pages with no matches. Check unavailable screens before concluding there are no callers.

## Local time travel

Run `loom record input.text --scenario typed --width 420 --element text --json`. The last step reports `matched=true`, size 420×76 and field [20,23,380,28]. With `--step 0` the size is 340×76 and the field [20,23,300,28]. Both insets stay at 20. Use `--anonymize true` for masked output.

In one MCP session use `loom_record_start({"screen":"input.text","scenario":"typed","seconds":15})`, `loom_record_stop({"screen":"input.text"})`, `loom_replay({"screen":"input.text","step":0,"element":"text"})` and `loom_step({"screen":"input.text","direction":"forward"})`. Use back to step backwards. Mock capture finishes after the script. For live capture in Debug, turn on Dev Inspector and Allow Local Screen Recording in Developer Settings and pass mode live. The corresponding local commands are `tgdev record_start input.text`, `tgdev record_stop input.text`, `tgdev replay input.text --step 0` and `tgdev step input.text --direction forward`.

Recording is off by default. Each of up to four screens has a memory ring of 1–60 seconds, up to 600 frames and 8 MiB of charged values and geometry. Events include VM action arguments, source deliveries, timer firings and explicit random seeds. Check dropped for overflows. Replay rebuilds the VM from each frame’s slot checkpoint, layout size, direction and primary scroll position with subscriptions disabled and actions stubbed. It can seek after eviction. Matched compares visible identities, order, text, values, tap affordances and frames. Above 512 elements the reply marks complete and matched false. geometryMatched reports just the sampled rectangles. Reloading a different document clears the recording. It does not promise pixel identity, play native media or rerun network calls.

Raw live data can contain account information. It stays in process and is never uploaded. Live inspections mask strings and omit text from element dumps. Secure views are refused. Turning off capture clears local recordings. Use discard=true on stop to erase one. Only explicit `loom_record_stop({"screen":"input.text","anonymize":true})` or `tgdev record_stop input.text --anonymize` saves a file under Application Support/Loom/Recordings. This diagnostic export replaces text and names with equal character counts of x and omits the document. Numbers, lengths and geometry may still identify people. Treat it as private and delete it after use.

## Structural edits

Run `loom ast input.text '[{"op":"set","element":"text","parameter":"limit","value":"32"}]' --json` to compile and inspect a unified diff. Use `--output <new.loom>` for a copy, or the original file to replace it after compilation. The CLI never writes by default. In MCP send `loom_ast({"id":"input.text","edits":[{"op":"removeModifier","element":"text","modifier":"padding"}],"dry_run":true})`. The same operations work alongside exact replacements in loom_edit_screen. The compiler service parses edits in the app. Compilation and the screen transaction run before installation.

For an exact old/new edit of a complete view, loom_edit_screen asks the compiler to match the original call at its UTF-16 offset and replace one node. Text fragments retain the exact-match path. The final document must compile and pass the transaction before installation.

Target a unique literal ID, @Kind or @line:column. All fields are strings. Set or remove a parameter by label or zero-based position, optionally within a named modifier. For addModifier pass value such as `frame(width: 100)`. For removeModifier or reorderModifier pass modifier, with a zero-based index for ordering. Wrap takes container, unwrap takes a single-child container, move takes before or destination, replace takes one call as value, and extract takes component. Rename a state and its bindings with from and toName. Ambiguity, conflicting names and unsupported interpolation renames are refused.

On the historical Create Skin fixture, replacing @FormPage with a ScrollView containing PromptInput changed the field from [34,22,252,28] to [20,23,300,28]. In a separate copy removing an injected leading padding restored the current file byte for byte.

## Parallel previews

Run `loom previews @PromptFieldFrame '[{"skin":"all","theme":"both","width":340,"height":100}]' /tmp/fields.png --json` from the repository. The sheet contains six labeled tiles for the built-in, desktop-base and tdesktop implementations. Each result has changes relative to the first. Independent CLI candidates compile on up to three workers. Isolated views render on the main thread.

Use `loom_previews({"screen":"input.text","variants":[{"label":"Base"},{"label":"Narrow","width":280,"scale":2,"scenario":"typed"}]})`. Supply component in place of screen for a contract sample. Variants also accept height and an edits array in the loom_edit_screen format. No candidate is installed. Limit the expanded sheet to 12 variants and 16 million source pixels. Comparing the historical FormPage with the PromptInput edit returned moved [[34,22],[20,23]] and resized [[252,28],[300,28]] for text.

## Rendered contract tests

Run `loom contract-test SettingsScaleSlider --json`. The slider sample fires three events including scalePreview at scrub start and scaleCancel at scrub end. Use `loom_contract_test({"component":"PromptFieldFrame","skin":"desktop-base"})` for a skin. Results include fired events and measured frames of required IDs. The field frame has no declared events. Use previews to compare its insets.

Without a name, the CLI runs every sample and its optional variants. A VStack allows intrinsic height. The runner checks finite layout, IDs, roles, size expressions evaluated in Loom, action delivery and arity. It dispatches VM handlers directly with simulated gesture phases. Slots supplied by callers and inactive branches can leave events unexercised. The conditional list reports those gaps against the built-in sample. `skins/pack.py --check` and `tools/skins/verify` reject additional gaps against tools/skins/contract-coverage.json as well as failed checks or a crashed runner. Shrink the recorded gaps when adding cases. Keep existing contract permissions intact.

## Bounded layout tasks

Try `loom task news.settings.hidden "fix spacing" 3 --tokens 2000 --json`.
The headless CLI uses a temporary host with the repository's mock libraries and returns a diff without installing it. The MCP equivalent is
`loom_task({"screen":"news.settings.hidden","goal":"fix spacing","budget":3,"tokens":2000,"dry_run":true})`.
Omit dry_run to install one undoable version after success. Use `loom_undo` to restore the previous version. A dirty editor, protected screen or missing source prevents installation.

The loop targets one validation rule, optionally restricted by element ID or path. It tries nearby spacing values or removes a conflicting frame, line limit or padding. Supply alternatives as `variants:[{"edits":[{"op":"set","element":"@60:13","parameter":"spacing","value":"4"}]}]` for a different strategy, including rules like contrast that need a design choice. Each candidate compiles, renders in both themes, runs the fixture if available and checks performance. Failed candidates are discarded. Improvements stay in memory until the target clears. The transcript records tests, remaining findings and rejection reasons. A step is one attempt, up to 12. The token estimate counts the goal, transcript and diff at three UTF-8 bytes per token. Exhaustion or no progress leaves the original untouched.

New Agent returned `before:10, remaining:0, stop:success` after setting the repeated stack at 30:9 from 2 to 4 pt. Hidden Channels at 60:13 cleared six findings and passed three tests. Community creation with `--element @0.0.5.0.0.0.0.2` cleared two findings and passed two tests. A historical Create Skin candidate fixed both insets but introduced light text contrast of 2.85, so the loop rejected it. All four runs used isolated copies or dry runs.

## Private skin drafts

Use `loom_skin_history({"skin":"desk"})`, `loom_skin_undo({"skin":"desk"})`, `loom_skin_redo({"skin":"desk"})` or `loom_skin_goto({"skin":"desk","version":0})`. A successful edit returns a history cursor with version, versions, canUndo and canRedo. History is local to a paired client's private draft for this session. The first observed draft is version zero. It expires after an external change, deletion or eviction. The cache holds up to 32 drafts and 32 MiB in total, with up to 50 edits and 16 MiB per draft.

Restores go through package compilation and preview validation again. The bridge compares the changed sample in both themes and includes measured budgets per theme. A failed check or disk write leaves the cursor alone. Installed skins opened in the editor do not share the private draft history.
