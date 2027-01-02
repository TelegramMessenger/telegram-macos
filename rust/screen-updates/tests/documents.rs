use telegram_screen_updates::json::Document;
use telegram_screen_updates::{
    ArchiveKind, Index, Manifest, SourcesKind, SourcesManifest, archive_files, archive_names, names, signed_content,
};

const DIGEST: &str = "ABCDEFabcdef0123456789ABCDEFabcdef0123456789ABCDEFabcdef01234567";
const SIGNATURE: &str = "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyAhIiMkJSYnKCkqKywtLi8wMTIzNDU2Nzg5Ojs8PT4/QA==";

fn signed(content: &str) -> Vec<u8> {
    let size = content.len();
    let trailer = format!("<!-- telegram-loom-signature:\nedSignature: {SIGNATURE}\nlength: {size}\n-->\n");
    [content, &trailer].concat().into_bytes()
}

fn signed_file(message: i32, more: &str) -> String {
    format!("{{\"message\":{message},\"size\":9,\"sha256\":\"{DIGEST}\",\"signature\":\"{SIGNATURE}\"{more}}}")
}

fn index(more: &str, build: &str) -> Vec<u8> {
    signed(&format!("{{\"format\":\"telegram-loom-index-v1\"{more},\"builds\":[{build}]}}"))
}

fn build(flavour: &str, more: &str) -> String {
    format!("{{\"flavour\":\"{flavour}\",\"appBuild\":\"283600\",\"abi\":\"a1\"{more}}}")
}

fn manifest(more: &str) -> String {
    format!(
        "{{\"format\":\"telegram-loom-update-v1\",\"flavour\":\"beta\",\"appBuild\":\"1\",\"abi\":\"a\",\"revision\":4{more}}}"
    )
}

fn refusal<T: std::fmt::Debug>(result: Result<T, telegram_screen_updates::Error>) -> String {
    result.unwrap_err().to_string()
}

#[test]
fn an_index_gives_its_builds() {
    let sources = signed_file(3, ",\"revision\":7");
    let update = signed_file(2, &format!(",\"revision\":7,\"sources\":{sources}"));
    let build = build("beta", &format!(",\"update\":{update},\"baseline\":{}", signed_file(4, "")));
    let document = index(",\"flavour\":\"beta\",\"sequence\":12", &build);
    let index =
        Index::parse(&document, |content, signature| content.starts_with(b"{") && signature[63] == 64, Some("beta"));
    let index = index.unwrap();
    assert_eq!(index.sequence, 12);
    let build = index.matching_build("beta", "283600", "a1").unwrap();
    let update = build.update.as_ref().unwrap();
    assert_eq!((update.revision, update.file.message, update.file.size, update.is_revert), (7, 2, 9, false));
    assert_eq!(update.file.sha256, DIGEST.to_lowercase());
    assert_eq!(update.sources.as_ref().unwrap().file.message, 3);
    assert_eq!(build.baseline.as_ref().unwrap().message, 4);
    assert!(index.build("beta", "283601").is_none());
    assert!(index.matching_build("beta", "283600", "a2").is_none());
}

#[test]
fn an_unverified_index_is_not_read() {
    let document = signed("not JSON");
    assert_eq!(refusal(Index::parse(&document, |_, _| false, None)), "the index signature does not verify");
    let refused = refusal(Index::parse(&document, |_, _| true, None));
    assert_eq!(refused, "not a JSON object of at most 1048576 bytes");
}

#[test]
fn an_index_belongs_to_one_flavour() {
    let read = |more, flavour| refusal(Index::parse(&index(more, &build(flavour, "")), |_, _| true, Some("beta")));
    assert_eq!(read("", "beta"), "the index names no flavour, so it is not beta's");
    assert_eq!(read(",\"flavour\":\"stable\"", "beta"), "the index is stable's, not beta's");
    assert_eq!(read(",\"flavour\":\"beta\"", "beta"), "the beta index has no sequence");
    assert_eq!(read(",\"flavour\":\"beta\",\"sequence\":1", "stable"), "the beta index lists a stable build");
}

#[test]
fn a_wrong_baseline_or_wrong_sources_are_left_out() {
    let other = signed_file(3, ",\"revision\":8");
    for (more, has_sources) in [
        (format!(",\"revision\":8,\"sources\":{other}"), true),
        (format!(",\"revision\":7,\"sources\":{other}"), false),
        (format!(",\"revision\":8,\"revert\":true,\"sources\":{other}"), false),
        (",\"revision\":8,\"sources\":{}".to_owned(), false),
    ] {
        let more = format!(",\"update\":{},\"baseline\":{{\"message\":1}}", signed_file(1, &more));
        let index = Index::parse(&index("", &build("beta", &more)), |_, _| true, None).unwrap();
        assert!(index.builds[0].baseline.is_none());
        assert_eq!(index.builds[0].update.as_ref().unwrap().sources.is_some(), has_sources);
    }
}

#[test]
fn the_signature_names_the_length_of_the_content() {
    let document = signed("{}");
    assert_eq!(signed_content(&document).unwrap().0, b"{}");
    for size in 0..document.len() {
        assert!(signed_content(&document[..size]).is_err());
    }
    assert_eq!(refusal(signed_content(b"{}")), "the index is not signed");
    let longer = [b" ", &document[..]].concat();
    assert_eq!(refusal(signed_content(&longer)), "the index signature is malformed");
}

#[test]
fn numbers_are_read_as_foundation_reads_them() {
    let revision = |number: &str| {
        let more = format!(",\"files\":[],\"x\":[{number}]}}");
        let text = manifest(&more).replace("\"revision\":4", &format!("\"revision\":{number}"));
        Manifest::parse(&text.as_bytes()[..text.len() - 1]).map(|manifest| manifest.revision)
    };
    for (number, expected) in [
        ("0", 0),
        ("1", 1),
        ("42", 42),
        ("127", 127),
        ("7.0", 7),
        ("1e3", 1000),
        ("-0", 0),
        ("5000000000", 5_000_000_000),
        ("9007199254740993", 9_007_199_254_740_992),
        ("1.00000000000000000000001", 1),
    ] {
        assert_eq!(revision(number).unwrap(), expected, "{number}");
    }
    for number in ["true", "false", "-1", "1.5", "\"1\"", "null", "9223372036854775807", "-1e999", "[]"] {
        assert_eq!(refusal(revision(number)), "revision is not a whole number", "{number}");
    }
    for number in ["01", "1.", ".5", "+1", "1e", "1e999", "NaN", "1e00005"] {
        assert_eq!(refusal(revision(number)), "not a JSON object of at most 1048576 bytes", "{number}");
    }
}

#[test]
fn the_first_of_two_equal_keys_counts() {
    let document = Document::read(b"{\"a\":1,\"\\u0061\":2,\"b\":3,}").unwrap();
    let [a, b, c] = document.root().fields(["a", "b", "c"]).unwrap();
    assert_eq!((a.unwrap().number(), b.unwrap().number(), c.is_none()), (Some(1.0), Some(3.0), true));
}

#[test]
fn texts_with_two_spellings_of_a_key_keep_the_first() {
    let text = manifest(",\"files\":[],\"strings\":{\"e\\u0301\":\"1\",\"é\":\"2\",\"a\":\"3\",\"a\":4}");
    let strings = Manifest::parse(text.as_bytes()).unwrap().strings;
    assert_eq!(strings.into_iter().collect::<Vec<_>>(), [("a".into(), "3".into()), ("e\u{301}".into(), "1".into())]);
}

#[test]
fn a_screen_is_listed_once() {
    let screen = format!("{{\"id\":\"a.b\",\"sha256\":\"{DIGEST}\",\"size\":5,\"added\":true}}");
    let once = Manifest::parse(manifest(&format!(",\"files\":[{screen}],\"skins\":[{screen}]")).as_bytes()).unwrap();
    assert_eq!((once.files[0].is_added, once.skins[0].is_added), (true, false));
    assert_eq!(once.files[0].sha256, DIGEST.to_lowercase());
    let duplicate = manifest(&format!(r#","files":[],"skins":[{screen},{screen}]"#));
    assert_eq!(refusal(Manifest::parse(duplicate.as_bytes())), "the manifest lists a skin twice");
    for size in [telegram_screen_updates::MAX_FILE, telegram_screen_updates::MAX_FILE + 1] {
        let entry = format!(r#"{{"id":"chat.row","sha256":"{DIGEST}","size":{size}}}"#);
        let text = manifest(&format!(r#","files":[{entry}]"#));
        assert_eq!(Manifest::parse(text.as_bytes()).is_ok(), size == telegram_screen_updates::MAX_FILE);
    }
    let twice = manifest(&format!(",\"files\":[{screen},{screen}]"));
    assert_eq!(refusal(Manifest::parse(twice.as_bytes())), "the manifest lists a screen twice");
}

#[test]
fn a_sources_manifest_keeps_forty_letters_of_the_commit() {
    let sources = |kind: &str| {
        let text = manifest(&format!(",\"files\":[],\"kind\":\"{kind}\",\"commit\":\"{}\"", "e\u{301}".repeat(50)));
        SourcesManifest::parse(text.replace("update-v1", "sources-v1").as_bytes())
    };
    let revision = sources("revision").unwrap();
    assert_eq!((revision.kind, revision.revision), (SourcesKind::Revision, 4));
    assert_eq!(revision.commit, "e\u{301}".repeat(40));
    assert_eq!(sources("baseline").unwrap().revision, 0);
    assert_eq!(refusal(sources("Baseline")), "not a Loom sources manifest");
}

#[test]
fn names_and_paths_stay_inside_their_folder() {
    for byte in 0..=127u8 {
        let name = format!("a{}b", char::from(byte));
        let allowed = byte.is_ascii_alphanumeric() || b"._-+/".contains(&byte);
        assert_eq!(names::is_safe_source_path(&name), allowed, "{name:?}");
    }
    let long_id = "X".repeat(96);
    assert!(ArchiveKind::Update.allows(&format!("{long_id}.loomb")));
    for path in
        ["components", "chat.default", "a+b", "a", "a.b", "a..b", "A-Z_9+x/y.loom", &format!("{}b.c", "A+/".repeat(79))]
    {
        assert!(names::is_safe_source_path(path), "{path}");
        assert!(ArchiveKind::Sources.allows(&format!("sources/{path}")), "{path}");
    }
    for path in [
        ".hidden",
        "a\u{301}",
        "a\r\nb",
        "x／y",
        "a🐈b",
        "a/b/.c",
        &format!("{}b.cz", "A+/".repeat(79)),
        "",
        "/a",
        "a/",
        "a//b",
        "a/.",
        "a/../b",
        "../a",
        "..",
        "a/.hidden",
        "a\\b",
        "a b",
        "é",
        "a\0",
    ] {
        assert!(!names::is_safe_source_path(path), "{path}");
        assert!(!ArchiveKind::Sources.allows(&format!("sources/{path}")), "{path}");
    }
    for id in ["a", "chat.info", "a-b_c.d1", "a.default."] {
        assert!(names::is_valid_screen_id(id), "{id}");
        for name in [format!("{id}.loomb"), names::skin_name(id), names::skin_signature_name(id)] {
            assert!(ArchiveKind::Update.allows(&name), "{name}");
        }
    }
    for id in ["", ".a", "a..b", "a/b", "../a", "components", "a.default", "a b", "я", "\u{212A}"] {
        assert!(!names::is_valid_screen_id(id), "{id}");
        for name in [format!("{id}.loomb"), names::skin_name(id), names::skin_signature_name(id)] {
            assert!(!ArchiveKind::Update.allows(&name), "{name}");
        }
    }
    for byte in 0..=127u8 {
        let name = format!("a{}b", char::from(byte));
        let allowed = byte.is_ascii_alphanumeric() || b"._-".contains(&byte);
        assert_eq!(names::is_valid_screen_id(&name), allowed, "{name:?}");
    }
    for id in ["", ".hidden", "é", "a\u{301}", "a\r\nb", "x／y", "a🐈b", "components", "a..b", "chat.default", "a+b"] {
        assert!(!names::is_valid_screen_id(id), "{id}");
    }
    assert!(names::is_valid_screen_id(&long_id));
    assert!(!names::is_valid_screen_id(&format!("{long_id}a")));
    for (id, is_protected) in
        [("auth.code", true), ("settings.appupdate", true), ("author", false), ("auth.\u{301}", false)]
    {
        assert_eq!(names::is_protected(id), is_protected, "{id}");
    }
}

#[test]
fn an_archive_gives_only_the_files_that_are_wanted() {
    let store = |members: &[(&str, &[u8])]| telegram_zip_archive::store(members, usize::MAX).unwrap();
    let archive = store(&[("manifest.json", b"{}"), ("chat.row.loomb", b"code")]);
    assert_eq!(archive_names(&archive, ArchiveKind::Update).unwrap(), ["manifest.json", "chat.row.loomb"]);
    let files = |wanted: &str| {
        let wants = |name: &str| name.starts_with(wanted);
        archive_files(&archive, ArchiveKind::Update, wants, |_, _| None).unwrap()
    };
    let mut commented = archive.clone();
    let comment = b"archive comment";
    let length = commented.len() - 2;
    commented[length] = comment.len() as u8;
    commented.extend_from_slice(comment);
    assert_eq!(archive_names(&commented, ArchiveKind::Update).unwrap(), ["manifest.json", "chat.row.loomb"]);
    assert_eq!(files("").len(), 2);
    assert_eq!(files("manifest.json").into_keys().collect::<Vec<_>>(), ["manifest.json"]);
    let refused = refusal(archive_names(&archive, ArchiveKind::Sources));
    assert_eq!(refused, "the archive holds an unexpected or repeated member chat.row.loomb");
    let twice = store(&[("a.loomb", b""), ("a.loomb", b"")]);
    let refused = refusal(archive_names(&twice, ArchiveKind::Update));
    assert_eq!(refused, "the archive holds an unexpected or repeated member a.loomb");
}
