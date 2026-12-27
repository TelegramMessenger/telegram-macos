mod support;

use code_highlight::{SUPPORTED, Tokenizer, decode};
use support::answers::answers;
use support::cases::recorded;
use support::snippets::SNIPPETS;

#[test]
fn answers_like_swift() {
    let grammars = support::grammars();
    let groups = recorded(&SUPPORTED, &grammars);
    let swift: Vec<&str> = include_str!("swift.txt")
        .lines()
        .map(
            |line| {
                if !cfg!(target_vendor = "apple") && line.starts_with("requests ") { "requests 425 374 27d075da2be4fa3c" } else { line }
            },
        )
        .collect();
    assert_eq!(groups.len(), swift.len());
    support::in_parts(&groups, |group| {
        let language = group.name.strip_prefix("language ").filter(|name| SUPPORTED.contains(name));
        let line = answers(&group.name, group.count, &group.cases, &mut Tokenizer::new(grammars.clone()), |index, reply| {
            if let (Some(name), Some((_, code, _))) = (language, SNIPPETS.get(index as usize)) {
                assert!(reply.and_then(|data| decode(data, code)).is_some(), "{name} {code}");
            }
        });
        assert!(swift.contains(&line.as_str()), "{line}");
    });
}
