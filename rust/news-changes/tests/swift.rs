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
