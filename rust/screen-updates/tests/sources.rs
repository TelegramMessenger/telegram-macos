#[path = "disk/mod.rs"]
mod disk_support;

use disk_support::{archive, folder, unhex};
use telegram_screen_updates::sources::{
    Bundled, Kept, SourceFile, Sources, Target, keep, read_record, record_text, source_file, source_of,
};
use telegram_screen_updates::{SourcesKind, disk};
use telegram_zip_archive::crc32;

#[test]
fn records_and_paths_are_the_ones_of_swift() {
    let abi = "ab".repeat(32);
    let mut seen = [0; 4];
    for line in include_str!("swift/sources.txt").split_terminator('\n') {
        let mut fields = line.split('\t');
        let mut next = || fields.next().unwrap();
        match next() {
            "K" => {
                let (path, expected) = (next(), next());
                let found = match source_file(path) {
                    Some(SourceFile::Document) => "d",
                    Some(SourceFile::Companion) => "c",
                    None => "-",
                };
                assert_eq!(found, expected, "{path}");
                seen[0] += 1;
            }
            "B" => {
                let (binary, list, expected) = (next(), next(), next());
                let paths: Vec<String> = list.split(',').filter(|path| !path.is_empty()).map(String::from).collect();
                assert_eq!(source_of(binary, &paths).unwrap_or("-"), expected, "{line}");
                seen[1] += 1;
            }
            "W" => {
                let (abi, signature, revision, expected) = (unhex(next()), next(), next().parse().ok(), unhex(next()));
                let text = record_text(std::str::from_utf8(&abi).unwrap(), signature, revision);
                assert_eq!(text.as_bytes(), expected, "{line}");
                seen[2] += 1;
            }
            _ => {
                let (input, expected) = (unhex(next()), next());
                let found = read_record(&input, &abi).map_or("-".to_owned(), |record| {
                    let signature: String = record.signature.bytes().map(|byte| format!("{byte:02x}")).collect();
                    let revision = record.revision.map_or("bad".to_owned(), |revision| revision.to_string());
                    format!("{signature} {revision}")
                });
                assert_eq!(found, expected, "{line}");
                seen[3] += 1;
            }
        }
    }
    assert!(seen.iter().all(|&count| count > 0), "{seen:?}");
}

#[test]
fn sources_unpack_beside_a_fresh_copy_and_pair_with_the_bundle() {
    let root = folder("unpack");
    let binary = root.join("A_A.bundle/Loom/a.loomb");
    std::fs::create_dir_all(binary.parent().unwrap()).unwrap();
    std::fs::write(&binary, b"compiled").unwrap();
    std::fs::create_dir_all(root.join(".staging-left/inside")).unwrap();
    std::fs::create_dir_all(root.join("sources/old")).unwrap();
    let digest = |data: &[u8]| format!("{:064}", crc32(0, data));
    let abi = "ab".repeat(32);
    let manifest = format!(
        r#"{{"format":"telegram-loom-sources-v1","kind":"baseline","flavour":"beta","appBuild":"1","abi":"{abi}","commit":"c0ffee","files":[{{"id":"a","sha256":"{}","size":8}}]}}"#,
        digest(b"compiled")
    );
    let zip = archive(&[
        ("manifest.json", manifest.as_bytes()),
        ("sources/packages/A/Sources/A/Loom/a.loom", b"page"),
        ("sources/packages/A/Sources/A/Loom/a.mock.json", b"{}"),
        ("sources/packages/A/Sources/A/Loom/a.test.loom", b"test"),
    ]);
    let binary = binary.to_str().unwrap();
    let bundled = [Bundled { id: "a", binary }];
    let sources = Sources {
        folder: &root,
        name: "sources",
        kind: SourcesKind::Baseline,
        revision: 0,
        target: Target { flavour: "beta", app_build: "1", abi: &abi },
        bundled: &bundled,
    };
    let unpacked = sources.unpack(&zip, |_, _| None, digest).unwrap();
    assert_eq!((unpacked.commit.as_str(), unpacked.revision), ("c0ffee", 0));
    let paths: Vec<&str> = unpacked.digests.iter().map(|(path, _)| path.as_str()).collect();
    assert_eq!(paths, ["packages/A/Sources/A/Loom/a.loom", "packages/A/Sources/A/Loom/a.mock.json"]);
    assert_eq!(unpacked.screens.len(), 1);
    assert!(unpacked.screens[0].is_match);
    assert_eq!(std::fs::read(root.join("sources").join(paths[0])).unwrap(), b"page");
    assert!(!root.join("sources/old").exists() && !root.join(".staging-left").exists());
    assert!(!root.join("sources/packages/A/Sources/A/Loom/a.test.loom").exists());
    let other = Sources { target: Target { flavour: "beta", app_build: "2", abi: &abi }, ..sources };
    let refused = other.unpack(&zip, |_, _| None, digest).err().unwrap();
    assert_eq!(refused.to_string(), "the sources are for beta 1, not beta 2");
    let files = Kept { archive: "archive.zip", record: "baseline.json" };
    keep(&root, files, &zip, &record_text(&abi, "c2ln", None)).unwrap();
    assert_eq!(std::fs::read(root.join("archive.zip")).unwrap(), zip);
    disk::remove_other_builds(&root, "sources", "packages");
    assert!(root.join("sources/packages").exists() && !root.join("archive.zip").exists());
    disk::remove(&root);
}
