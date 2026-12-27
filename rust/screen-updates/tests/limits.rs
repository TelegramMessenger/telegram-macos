mod common;

use common::{answer, cases::limits};
use telegram_screen_updates::json::Document;
use telegram_screen_updates::{ArchiveKind, archive_names};

#[test]
fn the_largest_is_read_and_one_more_is_refused() {
    for limit in limits() {
        let largest = answer(limit.kind, &limit.largest);
        assert!(largest.starts_with('='), "{}: {largest}", limit.name);
        assert_eq!(answer(limit.kind, &limit.beyond), format!("!{}", limit.refusal), "{}", limit.name);
    }
}

#[test]
fn a_member_with_a_long_name_is_refused_before_its_name_is_checked() {
    let archive = |size: usize| {
        let name = "n".repeat(size);
        telegram_zip_archive::store(&[(&name, b"")], usize::MAX).unwrap()
    };
    let refusal = |kind, size| archive_names(&archive(size), kind).unwrap_err().to_string();
    for (kind, longest) in [(ArchiveKind::Update, 128), (ArchiveKind::Sources, 248)] {
        assert!(refusal(kind, longest).starts_with("the archive holds an unexpected or repeated member nnn"));
        assert_eq!(refusal(kind, longest + 1), "the archive is malformed");
    }
}

#[test]
fn a_million_open_brackets_are_refused() {
    for brackets in ["[", "{\"\":", "[[],"] {
        assert!(Document::read(brackets.repeat(1 << 20).as_bytes()).is_none());
    }
}
