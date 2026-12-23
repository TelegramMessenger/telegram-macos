# Translations of the macos pack

`tools/translations/tl` brings the `macos` language pack on translations.telegram.org to the languages the `ios`
pack has. It reuses existing approved translations of the same English, translates the remaining strings with Claude
across several Macs, checks every value against the platform's rules, and posts it through the Translations Platform
API v1.

Python standard library only. The work folder is `~/.translation-shots/macos` (`TL_WORK`), outside the repo. The
token file is `~/.translation-shots/token-macos` (`TL_TOKEN`) and holds `tlt<user_id>:<token>`. The token is sent
over https only, and never to a redirect.

## Steps

```sh
tools/translations/tl pull                     # languages, exports of both packs, glossary, rulings
tools/translations/tl plan [--langs ru,ja]     # reuse decisions and the strings left for the model
tools/translations/tl jobs [--langs …]         # jobs of about 80 strings with their context
tools/translations/tl farm [--hosts atlas,…]   # runs the jobs on the hosts in hosts.json
tools/translations/tl merge [--langs …]        # reuse plus model output, checked, into translations.json
tools/translations/tl submit --lang ru [--sources ios-key,ios-same,mac-same|model] [--limit N] [--dry-run]
tools/translations/tl status
```

- **pull** reads the language lists of both packs (`GET /api/v1/{pack}/languages`) and downloads the public exports
  (`/{lang}/{pack}/export`) of English and of every `ios` language for both packs. It also fetches the glossary
  (`/api/v1/kb/glossary`) and each language's rulings (`/api/v1/kb/rulings/{lang}`). A language that the `macos` pack
  doesn't list yet can still be written. It needs an operator to enable it before it ships.
- **plan** treats a key as missing when the language's `macos` export lacks it and it wasn't already posted (the
  submit log). It reuses a value in this order:
  1. `ios-key`: the iOS string with the same key and the same English.
  2. `ios-same` / `mac-same`: when every approved iOS or macOS translation of the same English agrees.
  English is compared with placeholders normalized (`%@`, `%1$@`, `%d` by argument and kind). A reused value gets the
  macOS placeholder forms of its argument. It is dropped when its unnumbered placeholders would change order, or when
  it lacks one of the language's plural forms.
  Everything else goes to the model, with:
  - candidates (`c`) when translations of the same English disagree;
  - approved translations of the most similar iOS and macOS English (`h`);
  - approved strings with the same key prefix (`x`);
  - matching rulings (`r`);
  - the `@max_en_length` width budget (`w`, `hard`).
- **farm** sends each job to a free slot. It runs `tl_worker.py` locally or over ssh on the hosts in
  `~/.translation-shots/macos/hosts.json`:
  `[{"name", "slots", "ssh": [ssh args…, "user@host"], "env": "shell prefix"}]`. The worker runs `claude -p` with no
  tools and checks the answer with `tl_check.py`. It asks again, up to twice, for the strings that fail.
  - A usage limit pauses that host for 10 minutes.
  - Results land in `out/<lang>/<job>.json`, and a stopped farm continues where it was.
  - Model and effort come from `TL_MODEL` and `TL_EFFORT` (default `claude-opus-5-5`, `medium`).
- **check** mirrors the platform's validation:
  - the value is not empty;
  - its placeholders are the same multiset as the English (each plural form against some English form);
  - unnumbered placeholders keep the English order;
  - plural values have exactly the language's categories.
  A hard width budget is only estimated locally, and the platform has the last word.
- **submit** downloads English and the language again. It posts only keys that are still missing with unchanged
  English, in batches of up to 200 strings and 60 KiB. A 429 waits for `Retry-After`. Every result goes to
  `lang/<lang>/submit-log.json`, so a rerun posts nothing twice.
  Missing keys are applied at once, but they stay `unreleased` until the language's next deployment. Deployment,
  enabling a language for the macos pack and changes to approved strings are owner decisions, and this tool makes
  none of them.
