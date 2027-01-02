#[path = "disk/mod.rs"]
mod disk_support;

use disk_support::{archive, folder, unhex};
use std::path::Path;
use telegram_screen_updates::json::{Document, Value};
use telegram_screen_updates::sources::Target;
use telegram_screen_updates::store::{self, Install};
use telegram_screen_updates::{ArchiveKind, archive_files, archive_names, disk, names};
use telegram_zip_archive::crc32;

fn lines(kind: &str) -> impl Iterator<Item = Vec<&'static str>> {
    let lines = include_str!("swift/store.txt").split_terminator('\n');
    let lines = lines.map(|line| line.split('\t').collect::<Vec<_>>());
    lines.filter(move |fields| fields[0] == kind)
}

fn digest(data: &[u8]) -> String {
    format!("{:064}", crc32(0, data))
}

fn no_inflate(_: &[u8], _: usize) -> Option<Vec<u8>> {
    None
}

fn target(app_build: &'static str) -> Target<'static> {
    Target { flavour: "beta", app_build, abi: "a" }
}

fn entry(id: &str, data: &[u8]) -> String {
    format!(r#"{{"id":"{id}","sha256":"{}","size":{}}}"#, digest(data), data.len())
}

fn update(skin: &[u8]) -> Vec<u8> {
    let manifest = format!(
        r#"{{"format":"telegram-loom-update-v1","flavour":"beta","appBuild":"1","abi":"a","revision":12,"strings":{{"k":"v"}},"files":[{},{}],"skins":[{}]}}"#,
        entry("chat.info", b"info"),
        entry("chat.row", b"row"),
        entry("desktop", b"skin")
    );
    archive(&[
        ("manifest.json", manifest.as_bytes()),
        ("chat.info.loomb", b"info"),
        ("chat.row.loomb", b"row"),
        (&names::skin_name("desktop"), skin),
        (&names::skin_signature_name("desktop"), b"sig"),
    ])
}

fn put(folder: &Path, name: &str, data: &[u8]) {
    let path = folder.join(name);
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(path, data).unwrap();
}

fn load(folder: &Path, archive: &[u8]) -> Result<store::Loaded, String> {
    store::load(folder, 12, &target("1"), archive, no_inflate).map_err(|error| error.to_string())
}

fn texts(value: Value) -> Vec<String> {
    value.items().unwrap().map(|item| item.text().unwrap().into_owned()).collect()
}

#[test]
fn the_kept_sequence_is_the_one_swift_read() {
    let root = folder("sequence");
    for fields in lines("S") {
        let record = unhex(fields[1]);
        let kept: i64 = fields[2].parse().unwrap();
        put(&root, "index.json", &record);
        assert!(!store::note_index(&root, kept - 1), "{}", fields[1]);
        assert!(store::note_index(&root, kept));
        assert_eq!(std::fs::read(root.join("index.json")).unwrap(), record);
        if let Some(next) = kept.checked_add(1) {
            assert!(store::note_index(&root, next));
            let written = format!("{{\"sequence\":{next}}}");
            assert_eq!(std::fs::read_to_string(root.join("index.json")).unwrap(), written);
        }
    }
    disk::remove(&root);
}

#[test]
fn accepted_records_are_read_as_swift_read_them() {
    let root = folder("accepted");
    let zip = update(b"skin");
    let (mut read, mut refused) = (0, 0);
    for fields in lines("A") {
        put(&root, "12/accepted.json", &unhex(fields[1]));
        if fields[2] == "-" {
            assert!(load(&root, &zip).is_err(), "{}", fields[1]);
            refused += 1;
            continue;
        }
        let expected = unhex(fields[2]);
        let expected = Document::read(&expected).unwrap();
        let mut parts = expected.root().items().unwrap();
        let (served, added) = (texts(parts.next().unwrap()), texts(parts.next().unwrap()));
        let rejected = parts.next().unwrap().members().unwrap();
        let rejected = rejected.map(|(id, problem)| (id.into_owned(), problem.text().unwrap().into_owned())).collect();
        let loaded = load(&root, &zip).unwrap();
        let ids: Vec<&str> = loaded.served.iter().map(|file| file.id.as_str()).collect();
        let new: Vec<&str> = loaded.served.iter().filter(|file| file.is_added).map(|file| file.id.as_str()).collect();
        assert_eq!((ids, new), (served.iter().map(String::as_str).collect(), added.iter().map(String::as_str).collect()));
        assert_eq!(loaded.rejected, rejected, "{}", fields[1]);
        read += 1;
    }
    assert!(read > 0 && refused > 0, "{read} {refused}");
    disk::remove(&root);
}

#[test]
fn a_crash_while_opening_is_recorded_as_swift_wrote_it() {
    let root = folder("crash");
    let zip = update(b"skin");
    for fields in lines("O") {
        let list = unhex(fields[1]);
        let list = texts(Document::read(&list).unwrap().root());
        let ids: Vec<&str> = list.iter().map(String::as_str).collect();
        store::write_opening(&root, 12, &ids);
        assert_eq!(std::fs::read(root.join("opening.json")).unwrap(), unhex(fields[2]));
        if !ids.iter().all(|id| names::is_valid_screen_id(id)) {
            continue;
        }
        disk::remove(&root.join("12"));
        put(&root, "12/accepted.json", br#"{"accepted":["chat.info","chat.row"]}"#);
        let loaded = load(&root, &zip).unwrap();
        assert_eq!(loaded.fresh, ids);
        assert!(ids.iter().all(|id| loaded.rejected[*id] == "the app quit while it was opening"));
        assert_eq!(loaded.served.len(), 2 - ids.len());
        assert_eq!(std::fs::read(root.join("12/crashed.json")).unwrap(), unhex(fields[3]));
        assert!(!root.join("opening.json").exists());
        assert_eq!(load(&root, &zip).unwrap().fresh, Vec::<String>::new());
    }
    store::write_opening(&root, 12, &["chat.row"]);
    store::write_opening(&root, 12, &[]);
    assert!(!root.join("opening.json").exists());
    disk::remove(&root);
}

#[test]
fn an_installed_update_loads_again_and_old_revisions_go() {
    let root = folder("install");
    let zip = update(b"skin");
    let (manifest, files) = store::open(&target("1"), 12, &zip, no_inflate, digest).unwrap();
    assert_eq!((manifest.files.len(), files.len()), (2, 5));
    let install = Install {
        revision: 12,
        signature: "c2ln",
        accepted: vec!["chat.row"],
        skins: vec!["desktop"],
        added: vec!["chat.row"],
        rejected: [("chat.info", "bad / page")].into(),
    };
    store::write_opening(&root, 11, &["chat.row"]);
    assert_eq!(store::active(&root).unwrap(), None);
    assert!(!root.join("opening.json").exists());
    install.store(&root, &zip, no_inflate).unwrap();
    assert_eq!(store::active(&root).unwrap(), Some((12, "c2ln".to_owned())));
    assert_eq!(std::fs::read(root.join("12/screens/chat.row.loomb")).unwrap(), b"row");
    assert!(!root.join("12/screens/chat.info.loomb").exists());
    assert_eq!(std::fs::read(root.join("12/skins/desktop.tgskin.sig")).unwrap(), b"sig");
    let loaded = load(&root, &zip).unwrap();
    assert_eq!((loaded.served.len(), loaded.skins.len(), loaded.strings["k"].as_str()), (1, 1, "v"));
    assert_eq!(loaded.rejected["chat.info"], "bad / page");
    for name in ["11/x", ".staging-left/x", "junk", "index.json"] {
        put(&root, name, b"x");
    }
    store::remove_old_revisions(&root, 12, true);
    assert!(root.join(".staging-left").exists() && !root.join("11").exists() && !root.join("junk").exists());
    store::remove_old_revisions(&root, 12, false);
    assert!(!root.join(".staging-left").exists());
    assert!(root.join("12").exists() && root.join("index.json").exists() && root.join("active.json").exists());
    std::fs::remove_file(root.join("12/signature")).unwrap();
    let refused = store::active(&root).unwrap_err().to_string();
    assert_eq!(refused, "the installed archive's signature does not verify");
    disk::remove(&root);
}

#[test]
fn an_update_that_is_not_its_manifest_is_refused() {
    let refusal = |zip: &[u8], app_build| {
        let opened = store::open(&target(app_build), 12, zip, no_inflate, digest);
        opened.map(|_| ()).unwrap_err().to_string()
    };
    assert_eq!(refusal(&update(b"skip"), "1"), "the desktop skin does not match its manifest entry");
    assert!(refusal(&update(b"skin"), "2").contains("beta 1"));
    assert_eq!(refusal(&archive(&[("a.loomb", b"x")]), "1"), "the archive has no manifest");
    let zip = archive(&[("manifest.json", br#"{"format":"telegram-loom-update-v1","flavour":"beta","appBuild":"1","abi":"a","revision":12,"files":[]}"#), ("a.loomb", b"")]);
    assert_eq!(refusal(&zip, "1"), "the archive's files are not the manifest's");
}

#[test]
fn a_target_is_this_flavour_abi_and_revision() {
    let refusal = |flavour, abi, revision, what, is_plural| {
        let found = Target { flavour, app_build: "100", abi };
        target("100").verify(found, revision, 5, what, is_plural).unwrap_err().to_string()
    };
    let this = Target { flavour: "beta", app_build: "100", abi: "a" };
    assert!(target("100").verify(this, 5, 5, "update", false).is_ok());
    assert_eq!(refusal("stable", "a", 5, "sources", true), "the sources are for stable 100, not beta 100");
    assert_eq!(refusal("beta", "b", 5, "update", false), "the update was built for another Loom ABI");
    assert_eq!(refusal("beta", "a", 4, "update", false), "the update is revision 4, not 5");
}

#[test]
fn source_archives_take_only_source_paths() {
    let named = |name: &str| archive(&[(name, b"x")]);
    let good = "sources/packages/A/Sources/A/Loom/a.loom";
    assert_eq!(archive_names(&named(good), ArchiveKind::Sources).unwrap(), [good]);
    assert_eq!(archive_files(&named(good), ArchiveKind::Sources, |_| true, no_inflate).unwrap()[good].as_ref(), b"x");
    assert!(archive_names(&named(good), ArchiveKind::Update).is_err());
    let bad = ["sources/../a.loom", "sources/packages//a.loom", "sources/.hidden/a.loom", "sources/a\\b.loom"];
    for name in bad.into_iter().chain(["a.loomb", "sources/a b.loom"]) {
        assert!(archive_names(&named(name), ArchiveKind::Sources).is_err(), "{name}");
    }
}
