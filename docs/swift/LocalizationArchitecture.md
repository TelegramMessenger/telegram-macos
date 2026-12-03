# Package-local localization

## Dependencies

```mermaid
flowchart TB
    subgraph build [Generation and validation]
        swiftSource["Swift references in a target"]
        loomSource["Loom keys in a target"]
        english["English catalog (UTF-16)"]
        generator["tools/l10n gen"]
        output["Generated Swift file"]
        inventory["Loom key inventory"]
        swiftSource --> generator
        loomSource --> generator
        english --> generator
        generator -->|"Write on change"| output
        output -->|"Loom-only target"| inventory
    end

    subgraph runtime [Application runtime]
        accessor["Internal L accessors"]
        loomHost["Loom localization host"]
        localization["Localization runtime"]
        languageTables["Active language tables"]
        englishTable["Bundled English catalog"]
        accessor -->|"Key and precomputed hashes"| localization
        loomHost -->|"Key by name"| localization
        localization -->|"Primary, then secondary"| languageTables
        localization -->|"English fallback"| englishTable
    end

    output -->|"Swift references"| accessor
    loomSource -->|"Compiled document"| loomHost
    english -->|"App resource"| englishTable
```

The English source is `Telegram-Mac/en.lproj/Localizable.strings`. A generated `Strings+<Target>.swift` file belongs to the consuming target. `L.profile.editTitle` is a property and plural accessors such as `L.chat.messagesCount(count)` take an `Int` count. Positional and named arguments follow the catalog signature. The generator computes the runtime table’s 64-bit hashes for ASCII keys, including every plural form of an accessor. The original key verifies exact equality if hashes collide. Non-ASCII keys use named lookup to preserve Swift’s canonical equivalence. Adding an unrelated catalog entry preserves existing accessor identities.

A Loom-only target gets a private key inventory without a `Localization` import. Static references include literal keys, metadata, and finite local choices, such as the calendar’s plural keys. Runtime-computed names keep the named lookup. For example, the proxy host can return `ProxySettings.IncorrectSecret` or `ProxySettings.Web.InvalidHost` at run time.

## Lookup states

`translate` handles generated accessors and formatted Loom lookups. The Loom host also resolves plain keys by name.

```mermaid
stateDiagram-v2
    direction TB
    state "Language snapshot" as snapshot
    state "Plural variant" as plural
    state "Candidate lookup" as lookup
    state "Resolved format" as format
    state "Formatted result" as result

    [*] --> snapshot: translation requested
    snapshot --> plural: _other with an Int count
    snapshot --> lookup: no plural count
    plural --> lookup: first candidate
    lookup --> lookup: next candidate
    lookup --> format: value found
    lookup --> format: final miss uses key
    format --> result: substitute arguments
    result --> [*]
```

Every candidate is tried against the primary language, the secondary language, and the bundled English catalog in that order. With a plural count of zero, the first candidate is `_ZeroValueHolder`. The selected language form follows when it differs from `_other`, which serves as the final fallback. `applyUILocalization` publishes a new language snapshot. An in-flight call completes with the snapshot it already read.

## Adding or changing a string

1. Add the key to `Telegram-Mac/en.lproj/Localizable.strings`. The file is UTF-16 little-endian with a BOM; never append UTF-8 bytes. This appends a key and leaves every other byte as it was (check that `git diff` shows only your line):
   ```
   python3 -I -c 'import sys; p="Telegram-Mac/en.lproj/Localizable.strings"; s=open(p, encoding="utf-16", newline="").read(); open(p, "w", encoding="utf-16", newline="").write(s + sys.argv[1] + "\n")' '"My.Key" = "My text";'
   ```
2. Use it. In Swift, the accessor is `L.<namespace>.<member>` from the key's first component and the rest in camel case: `Account.Confirm.AskQuestion` is `L.account.confirmAskQuestion`, and `Archive.Title` is `L.archive.title`. Formatted keys take their arguments, and `_other` plural keys take an `Int` count first. Argument labels come from an `l10n-params` annotation on the entry (`tools/l10n_catalog.py`). In a `.loom` document, use `l10n("Key", args…)`.
3. Regenerate: `python3 -B tools/l10n gen`, or `python3 -B tools/l10n gen <Target>` for one target (`tools/l10n list` prints the selectors and output paths). It rewrites only the `Strings+<Target>.swift` files whose keys changed, including the Loom key inventory of Loom-only targets. Run it with `-B`, not `-I`: the tool imports its sibling modules.
4. Commit the generated files with your change. `python3 -B tools/l10n gen --check --check-translations` runs in the pre-commit hook (`.githooks/pre-commit`) and in the CI `localization` job, and it fails on missing, stale or orphaned output. `tools/l10n lint` lists unused keys and placeholder errors.

Strings that are not ready for translation can stay inline in Swift with a `//TODOLANG` marker.
