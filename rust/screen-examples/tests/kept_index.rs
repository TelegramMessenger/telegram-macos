use std::sync::Arc;
use telegram_screen_examples::{OwnedFile, OwnedIndex, OwnedKeyUses};
fn numbers(t: &str) -> Vec<i64> {
    t.split(',').filter_map(|n| n.parse().ok()).collect()
}
fn join(v: &[Arc<str>]) -> String {
    v.iter()
        .map(|s| s.to_string())
        .collect::<Vec<_>>()
        .join(";")
}
#[test]
fn the_kept_index_answers_like_swift() {
    let input = include_str!("swift_queries.txt");
    let mut out = String::new();
    for case in input.split("=\n").filter(|c| !c.is_empty()) {
        let (mut files, mut lines, mut queries): (Vec<OwnedFile>, Vec<Vec<&str>>, Vec<Vec<&str>>) =
            Default::default();
        for line in case.split('\n').filter(|l| !l.is_empty()) {
            let (kind, rest) = line.split_once('\t').unwrap_or((line, ""));
            match kind {
                "F" => {
                    files.push(OwnedFile {
                        screens: vec![],
                        line_lengths: vec![],
                        uses: vec![],
                    });
                    lines.push(vec![]);
                }
                "S" => files.last_mut().unwrap().screens.push(rest.into()),
                "L" => {
                    files
                        .last_mut()
                        .unwrap()
                        .line_lengths
                        .push(rest.chars().count());
                    lines.last_mut().unwrap().push(rest);
                }
                "U" => {
                    let p: Vec<&str> = rest.split('\t').collect();
                    let shown = p[1]
                        .split(';')
                        .map(numbers)
                        .filter_map(|v| v.try_into().ok())
                        .collect();
                    files.last_mut().unwrap().uses.push(OwnedKeyUses {
                        key: p[0].into(),
                        shown,
                        more: numbers(p[2]),
                    });
                }
                _ => queries.push(rest.splitn(3, '\t').collect()),
            }
        }
        let index = OwnedIndex::new(files);
        for q in queries {
            let text = q[2].replace("\\t", "\t").replace("\\n", "\n");
            let f = index.search(&text, q[0].parse().unwrap(), q[1].parse().unwrap());
            let e: Vec<String> = f
                .examples
                .iter()
                .map(|e| {
                    format!(
                        "{};{};{};{};{};{}",
                        e.screen, e.file, e.line, lines[e.file][e.line_index], e.uses, e.key
                    )
                })
                .collect();
            out += &format!(
                "{}|{}|{}|{}|{}\n",
                join(&f.keys),
                e.join("~"),
                join(&f.other_screens),
                f.screen_count,
                join(&f.suggestions)
            );
        }
    }
    assert_eq!(out, include_str!("swift_answers.txt"));
}
