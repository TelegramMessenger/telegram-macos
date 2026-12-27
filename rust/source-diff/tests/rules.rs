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
fn a_removed_line_comes_before_an_added_line() {
    assert_eq!(marked("a\nb", "b\na"), "-a; b;+a;");
    assert_eq!(marked("a", "b"), "-a;+b;");
}

#[test]
fn repeated_lines_keep_the_same_matches_across_word_boundaries() {
    for count in [62, 63, 64, 126, 127, 128, 998] {
        let middle = "row\n".repeat(count);
        let change = diff(&format!("old\n{middle}old"), &format!("new\n{middle}new"));
        let last = count - 1;
        let context = " row\n".repeat(3);
        let first = "--- a/main.loom\n+++ b/main.loom\n@@ -1,4 +1,4 @@\n-old\n+new";
        assert_eq!(change, format!("{first}\n{context}@@ -{last},4 +{last},4 @@\n{context}-old\n+new"));
    }
}

#[test]
fn matching_keeps_the_old_spelling_whichever_side_is_shorter() {
    let long = "old\nK\nmiddle\nA\ntail";
    let short = "new\n\u{212a}\nA\nend";
    assert_eq!(marked(long, short), "-old;+new; K;-middle; A;-tail;+end;");
    assert_eq!(marked(short, long), "-new;+old; \u{212a};+middle; A;-end;+tail;");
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
fn distant_changes_give_separate_hunks() {
    let old: Vec<String> = (1..=30).map(|number| format!("line {number}")).collect();
    let mut new = old.clone();
    new[4] = "changed 5".into();
    new.remove(24);
    let answer = diff(&old.join("\n"), &new.join("\n"));
    let heads: Vec<&str> = answer.lines().filter(|line| line.starts_with("@@")).collect();
    assert_eq!(heads, ["@@ -2,7 +2,7 @@", "@@ -22,7 +22,6 @@"]);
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
