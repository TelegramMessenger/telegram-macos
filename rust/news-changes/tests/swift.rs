use telegram_news_changes::{Changes, Identity::*, Row, changes};

fn indices(field: &str) -> Vec<usize> {
    field
        .split_terminator(',')
        .map(|s| s.parse().unwrap())
        .collect()
}

fn rows(field: &str) -> Vec<Row> {
    indices(field)
        .into_iter()
        .map(|n| Row {
            identity: match n {
                0 | 6 => Post {
                    peer: 42,
                    namespace: 0,
                    id: 1,
                },
                1 => Post {
                    peer: 42,
                    namespace: 0,
                    id: 2,
                },
                2 | 7 => Album { peer: 42, key: 1 },
                3 => Interests,
                4 => Loading,
                5 => Empty,
                8 => Post {
                    peer: 42,
                    namespace: 1,
                    id: 1,
                },
                9 => Post {
                    peer: 43,
                    namespace: 0,
                    id: 1,
                },
                _ => panic!(),
            },
            feedback: matches!(n, 6 | 7),
        })
        .collect()
}

#[test]
fn common_posts_keep_their_order_across_insertions_and_deletions() {
    let left = rows("9,0,6,2,7,3,5");
    let right = rows("0,6,8,2,7,3");
    let update = changes(&left, &right, true);
    assert_eq!(update.deleted, [0, 6]);
    assert_eq!(update.inserted, [2]);
    assert_eq!(update.retained, [(1, 0), (2, 1), (3, 3), (4, 4), (5, 5)]);
    assert!(!update.save_visible);

    assert!(changes(&left, &rows("0,8,2,7,3"), true).save_visible);
    assert!(changes(&left, &rows("8,0,6,2,7,3"), true).save_visible);
    assert!(!changes(&left, &rows("8,0,6,2,7,3"), false).save_visible);
}

#[test]
fn a_repeated_position_breaks_an_increasing_run() {
    let update = changes(&rows("0,1,1,2,3,4"), &rows("0,1,1,3,2,4"), true);
    assert_eq!(update.deleted, [1, 4]);
    assert_eq!(update.inserted, [1, 3]);
    assert_eq!(update.retained, [(0, 0), (2, 2), (3, 4), (5, 5)]);
    assert!(update.save_visible);
}

#[test]
fn matches_swift() {
    let extra = std::env::var_os("NEWS_CASES").map(|path| std::fs::read_to_string(path).unwrap());
    for line in extra
        .as_deref()
        .unwrap_or(include_str!("swift.txt"))
        .lines()
    {
        let [a, b, d, i, save]: [&str; 5] = line.split('|').collect::<Vec<_>>().try_into().unwrap();
        let left = rows(a);
        let right = rows(b);
        let deleted = indices(d);
        let inserted = indices(i);
        let retained = (0..left.len())
            .filter(|p| !deleted.contains(p))
            .zip((0..right.len()).filter(|p| !inserted.contains(p)))
            .collect();
        let mut expected = Changes {
            deleted,
            inserted,
            retained,
            save_visible: save == "1",
        };
        assert_eq!(changes(&left, &right, true), expected, "{line}");
        expected.save_visible = false;
        assert_eq!(changes(&left, &right, false), expected, "{line}");
    }
}

#[test]
fn only_prepends_and_reordering_preserve_visible_posts() {
    let left = rows("0,1,2");
    for (next, save) in [
        ("0,1,2,3", false),
        ("3,0,1,2", true),
        ("2,1,0", true),
        ("3,4", false),
    ] {
        let right = rows(next);
        assert_eq!(changes(&left, &right, true).save_visible, save);
        assert!(!changes(&left, &right, false).save_visible);
    }
}
