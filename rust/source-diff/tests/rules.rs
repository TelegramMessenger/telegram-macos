use telegram_source_diff::{MAX_OUTPUT, unified};

fn diff(old: &str, new: &str) -> String {
    unified(&[("main.loom", old.as_bytes())], &[("main.loom", new.as_bytes())]).expect("an ASCII path")
}

fn marked(old: &str, new: &str) -> String {
    diff(old, new).lines().skip(3).map(|line| format!("{line};")).collect()
}

#[test]
fn hunks_with_context_and_files_that_come_and_go() {
    let old: [(&str, &[u8]); 2] = [("documents/main.loom", b"a\nb\nc\nd\ne\nf\ng\nh\n"), ("assets/icon.png", &[1, 2])];
    let new: [(&str, &[u8]); 3] =
        [("documents/main.loom", b"a\nb\nc\nD\ne\nf\ng\nh\n"), ("l10n/en.json", b"{}"), ("signature.json", b"x")];
    let expected = "Binary assets/icon.png removed\n--- a/documents/main.loom\n+++ b/documents/main.loom\n@@ -1,7 +1,7 @@\n a\n b\n c\n-d\n+D\n e\n f\n g\n--- /dev/null\n+++ b/l10n/en.json\n@@ -1,0 +1,1 @@\n+{}";
    assert_eq!(unified(&old, &new).as_deref(), Some(expected));
    assert_eq!(unified(&old, &old).as_deref(), Some(""));
}

#[test]
fn reordering_two_lines_produces_a_hunk() {
    assert!(!telegram_source_diff::hunks(&["a", "b"], &["b", "a"]).is_empty());
}

#[test]
fn a_removed_line_comes_before_an_added_line() {
    assert_eq!(marked("a\nb", "b\na"), "-a; b;+a;");
    assert_eq!(marked("a", "b"), "-a;+b;");
}

#[test]
fn a_line_with_the_same_letters_in_another_form_is_the_same() {
    assert_eq!(marked("x\ncaf\u{e9}\ny", "z\ncafe\u{301}\nw"), "-x;+z; caf\u{e9};-y;+w;");
}

#[test]
fn lines_with_a_carriage_return_are_split_on_every_system() {
    assert_eq!(marked("a\r\nb\r\nc", "a\r\nB\r\nc"), " a\r;-b\r;+B\r; c;".replace('\r', ""));
    assert_eq!(diff("a\nb", "a\r\nb").split('\n').skip(3).collect::<Vec<_>>(), ["-a", "+a\r", " b"]);
}

#[test]
fn a_final_newline_does_not_add_an_empty_source_line() {
    assert_eq!(diff("a\n", "b\n"), "--- a/main.loom\n+++ b/main.loom\n@@ -1,1 +1,1 @@\n-a\n+b");
    assert_eq!(marked("", "a\n\n"), "+a;+;");
    assert_eq!(marked("a\r\n", ""), "-a\r;");
    assert_eq!(marked("a", "a\n"), "-a;\\ No newline at end of file;+a;");
    assert_eq!(marked("a\n", "a"), "-a;+a;\\ No newline at end of file;");
}

#[test]
fn distant_changes_give_separate_hunks() {
    let old: Vec<String> = (1..=30).map(|number| format!("line {number}")).collect();
    let mut new = old.clone();
    new[4] = "changed 5".into();
    new.remove(24);
    let answer = diff(&old.join("\n"), &new.join("\n"));
    let heads: Vec<&str> = answer.lines().filter(|line| line.starts_with("@@")).collect();
    assert_eq!(heads, ["@@ -2,7 +2,7 @@", "@@ -22,7 +22,6 @@"]);
    let edits: Vec<_> = answer.lines().skip(3).filter(|line| line.starts_with(['+', '-'])).collect();
    assert_eq!(edits, ["-line 5", "+changed 5", "-line 25"]);
    let lines: Vec<_> = old.iter().map(String::as_str).collect();
    assert!(telegram_source_diff::hunks(&lines, &lines).is_empty());
}

#[test]
fn a_very_large_rewrite_is_replaced_as_a_whole_and_the_output_is_cut() {
    let lines = |word: &str, count| (0..count).map(|number| format!("{word} {number}")).collect::<Vec<_>>().join("\n");
    let answer = diff(&lines("old", 1001), &lines("new", 1000));
    assert_eq!(answer.lines().filter(|line| line.starts_with("-old")).count(), 1001);
    let cut = diff("", &"long line\n".repeat(100_000));
    assert!(cut.len() <= MAX_OUTPUT + 4 && cut.ends_with("\n…"));
}

#[test]
fn a_path_that_no_package_admits_is_refused() {
    assert_eq!(unified(&[("caf\u{e9}", b"a")], &[]), None);
}

#[test]
fn unmatched_lines_do_not_disturb_the_stable_edit_path() {
    use telegram_source_diff::{Kind, edits};
    let removed: Vec<_> = (0..129).map(|i| format!("old {i}")).collect();
    let added: Vec<_> = (0..129).map(|i| format!("new {i}")).collect();
    let mut before: Vec<_> = removed.iter().map(String::as_str).collect();
    let mut after: Vec<_> = added.iter().map(String::as_str).collect();
    let all_removed: Vec<_> = before.iter().map(|&line| (Kind::Removed, line)).chain(after.iter().map(|&line| (Kind::Added, line))).collect();
    assert_eq!(edits(&before, &after), all_removed);
    before[64] = "caf\u{e9}";
    after[64] = "cafe\u{301}";
    let expected: Vec<_> = before[..64].iter().map(|&line| (Kind::Removed, line))
        .chain(after[..64].iter().map(|&line| (Kind::Added, line)))
        .chain([(Kind::Same, before[64])])
        .chain(before[65..].iter().map(|&line| (Kind::Removed, line)))
        .chain(after[65..].iter().map(|&line| (Kind::Added, line)))
        .collect();
    assert_eq!(edits(&before, &after), expected);
}
