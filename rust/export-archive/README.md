# telegram-export-archive

Writes an exported chat as one folder of encrypted files that opens in any browser with its password, with the same bytes as the Swift module `ExportArchive`. No dependencies, no unsafe code.

```rust
use telegram_export_archive::{Outcome, Settings, new_password, run};

let password = new_password(&mut |bytes| host.fill_random(bytes))?;
let settings = Settings::new("Telegram Export 2026-11-14 03.50", &password);
let outcome = run(&private_folder, &downloads, "ChatExport_Name", &settings, &mut host, |folder, host| {
    write_the_chat_into(folder, host)
});
if let Outcome::Exported(folder) = outcome {
    show(&folder);
}
```

| Function | What it does |
| --- | --- |
| `run` | The whole job: a private folder, the caller's files in it, the archive, and nothing left behind after a failure or a cancel |
| `write` | Encrypts a folder that is already there |
| `create_staging`, `sweep_staging` | The private folder, and the removal of those that a crash left |
| `remove_leftover_partials` | The same for unfinished archives beside the finished ones |
| `required_space`, `chunk_count` | How much room an archive needs |
| `new_password` | Ten letters with every kind in them, each drawn evenly |

## What the caller gives

`Host` has the four things that the standard library doesn't: random bytes, free space, whether the person cancelled, and where progress goes. They are called on the caller's thread only.

- The password has to be composed (NFC). Those of `new_password` always are.
- `Settings::sync` is called for every finished file. The default is `File::sync_all`, which on the Mac also empties the cache of the disk. Swift calls plain `fsync` there.
- The base name with the local date, and keeping the private folder out of backups on the Mac, are left to the caller.

## What the caller can rely on

- Files are written as `.Telegram Export.<id>.partial` and get their name in one step at the end. A name that is taken is never replaced, the next number is used.
- Up to eight threads encrypt, four files or parts at a time in each. Every thread keeps about 500 KB, and at most 64 files are open. Progress, checks of free space, removal of read files and the first error come in the order of one thread.
- A file that changed its size since the folder was listed is an error. Links are never followed.
- A folder that another running export holds is left alone, so is one of another person, and one without a lock for ten minutes.
- Keys and the key stream are overwritten after use.

## Tests

`tests/swift.txt` holds the answers of Swift for 400 random folders: the result, how often it asked for a cancel and for free space, the progress, and one hash of every written byte. `tests/swift.rs` makes the same folders from the same seeds. Every fourth has names that Windows doesn't allow and is left out there. `SWIFT_ANSWERS` names a longer file.

```sh
cargo test -p telegram-export-archive
cargo run --release -p telegram-export-archive --example export_speed -- FOLDER DESTINATION 600000 5
```
