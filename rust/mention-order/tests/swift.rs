mod common;
use telegram_mention_order::{Candidate, Kind, Labels, Member, Name, Refusal, commands, hashtags, mentions, ordered};

#[test]
fn recorded_lists() {
    let cases = include_str!("swift.txt");
    assert_eq!(cases.lines().count(), 400);
    for line in cases.lines() {
        let (input, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::answer(input), expected, "{input}");
    }
}

#[test]
fn the_first_matching_account_moves_after_sorting() {
    let member = |id, title| Member { id, name: Name::Other { title, fallback: None } };
    let members = [member(1, "Z"), member(2, "A"), member(2, "Z"), member(1, "A"), member(3, "A"), member(4, "A")];
    let labels = Labels { hidden: "", deleted: "" };
    assert_eq!(ordered(&members, &[2, 4, 2], Some(1), labels), Ok(vec![3, 1, 2, 5, 4, 0]));
}

#[test]
fn a_name_that_needs_normalization_refuses_the_whole_sort() {
    let members = ["A", "é", "e\u{301}"].map(|title| Member { id: 1, name: Name::Other { title, fallback: None } });
    let labels = Labels { hidden: "", deleted: "" };
    assert_eq!(ordered(&members, &[], None, labels), Err(Refusal::NameNeedsNormalization));
    assert_eq!(ordered(&members, &[1], None, labels), Ok(vec![0, 1, 2]));
}

#[test]
fn an_ambiguous_prefix_never_returns_a_partial_list() {
    assert_eq!(commands(&["a", "a\u{301}"], "A"), Err(Refusal::NonAsciiPrefix));
    assert_eq!(hashtags(&["A", "a\u{200d}"], "a"), Err(Refusal::NonAsciiPrefix));
    let bot = Candidate {
        id: 0,
        kind: Kind::InlineBot,
        username: Some("Éva"),
        name_matches: false,
        has_raw_title: true,
        deleted: false,
    };
    assert_eq!(mentions(&[bot], &[], None, "e", 1, false), Err(Refusal::NonAsciiPrefix));
}

#[test]
fn joined_and_borrowed_titles_use_the_same_order() {
    let labels = Labels { hidden: "Hidden", deleted: "Deleted" };
    let user = |id, first, last| Member {
        id,
        name: Name::User { first: Some(first), last: Some(last), phone: None, anonymous: false },
    };
    let members = [
        user(1, "Ann", "Lee"),
        user(2, "Ann", ""),
        user(3, "", "Ann Lee"),
        user(4, "Ann B", "Lee"),
        user(5, "Анна", "Ли"),
        user(6, "Ann", "B Lee"),
        Member { id: 7, name: Name::Other { title: "Анна Ли", fallback: None } },
        user(8, "Ann", "e\u{301}"),
    ];
    assert_eq!(ordered(&members, &[], None, labels), Err(Refusal::NameNeedsNormalization));
    assert_eq!(ordered(&members, &[8], None, labels), Ok(vec![7, 1, 3, 5, 0, 2, 4, 6]));
}

#[test]
fn empty_queries_keep_every_position_even_for_unicode_and_duplicates() {
    let names = ["", "café", "tag", "tag"];
    assert_eq!(hashtags(&names, ""), Ok(vec![0, 1, 2, 3]));
    assert_eq!(commands(&names, ""), Ok(vec![0, 1, 2, 3]));
    assert_eq!(commands(&names, "ta"), Err(Refusal::NonAsciiPrefix));
    assert_eq!(hashtags(&[], ""), Ok(vec![]));
}
