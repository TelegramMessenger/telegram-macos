mod common;

use telegram_screen_examples::{File, Index, KeyUses};

#[test]
fn queries_give_the_recorded_answers_of_swift() {
    let found = common::run(include_str!("swift_queries.txt")).unwrap();
    let recorded = include_str!("swift_answers.txt");
    for (number, (found, recorded)) in found.lines().zip(recorded.lines()).enumerate() {
        assert_eq!(found, recorded, "query {number}");
    }
    assert_eq!((found.lines().count(), recorded.lines().count()), (87, 87));
}

fn found(query: &str) -> (Vec<String>, Vec<String>, Vec<String>, usize, Vec<String>) {
    let shown: [&[i64]; 3] = [&[0, 7, 0, 2], &[1, 3, 1, 1], &[9, 1, 0, 1]];
    let one: [&[i64]; 1] = [&[0, 2, 1, 4]];
    let uses = [
        KeyUses {
            key: "EmptyState",
            shown: &shown,
            more: &[2, -1],
        },
        KeyUses {
            key: ".counter",
            shown: &one,
            more: &[],
        },
        KeyUses {
            key: ".transition:softGrow",
            shown: &one,
            more: &[],
        },
        KeyUses {
            key: ".transition",
            shown: &one,
            more: &[],
        },
    ];
    let screens = ["chat.list", "chat.info", "chat.more"];
    let file = File {
        screens: &screens,
        line_lengths: &[30, 12],
        uses: &uses,
    };
    let index = Index::new(&[file]).unwrap();
    let result = index.search(query, 1, 40).unwrap();
    let own = |names: &[&str]| {
        names
            .iter()
            .map(|name| name.to_string())
            .collect::<Vec<_>>()
    };
    let examples = result
        .examples
        .iter()
        .map(|e| format!("{} {} {}", e.screen, e.line, e.uses))
        .collect();
    (
        own(&result.keys),
        examples,
        own(&result.other_screens),
        result.screen_count,
        own(&result.suggestions),
    )
}

fn names(names: &[&str]) -> Vec<String> {
    names.iter().map(|name| name.to_string()).collect()
}

#[test]
fn the_shortest_line_is_shown_and_the_other_screens_are_named() {
    let others = names(&["chat.list", "chat.more"]);
    assert_eq!(found("`emptyState`").0, names(&["EmptyState"]));
    assert_eq!(
        found("EmptyState()"),
        (
            names(&["EmptyState"]),
            names(&["chat.info 3 1"]),
            others,
            3,
            names(&[])
        )
    );
    assert_eq!(found("counter").0, names(&[".counter"]));
}

#[test]
fn a_string_argument_picks_the_literal_keys() {
    assert_eq!(
        found("transition(\"soft\")").0,
        names(&[".transition:softGrow"])
    );
    assert_eq!(found("transition").0, names(&[".transition"]));
}

#[test]
fn an_unknown_name_gets_suggestions_and_other_text_is_refused() {
    assert_eq!(found("Empty").4, names(&["EmptyState"]));
    assert_eq!(found("zz").4, names(&[]));
    let index = Index::new(&[]).unwrap();
    assert!(
        index.is_empty()
            && index.search("é", 1, 1).is_none()
            && index.search("a\r", 1, 1).is_none()
    );
    assert!(index.search(".navigate\0(", 1, 1).is_none());
}
