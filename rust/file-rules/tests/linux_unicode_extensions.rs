#![forbid(unsafe_code)]

use telegram_file_rules::{Rules, suggested_name};

#[test]
fn linux_keeps_the_longest_suffix_and_only_folds_ascii() {
    let ext = ["отчёт", "X.отчёт"];
    let name = format!("{}.x.отчёт", "a".repeat(260));
    let cut = suggested_name(Rules::Linux, &name, &ext).unwrap();
    assert_eq!(cut.len(), 255);
    assert!(cut.ends_with(".x.отчёт"));
    assert_eq!(suggested_name(Rules::Linux, "a.ОТЧЁТ", &ext).unwrap(), "a.ОТЧЁТ.отчёт");
}
