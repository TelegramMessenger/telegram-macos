#![forbid(unsafe_code)]

use telegram_text_runs::links::{Kind, Link, Overlay, Run, overlay};

fn records<const N: usize>(s: &str) -> Vec<[i32; N]> {
    let values: Vec<_> = s.split_whitespace().map(|x| x.parse().unwrap()).collect();
    let (items, rest) = values.as_chunks();
    assert!(rest.is_empty());
    items.to_vec()
}

#[test]
fn same_runs_links_and_emoji_decisions_as_swift() {
    for line in include_str!("links.txt").lines() {
        let f: Vec<_> = line.split('|').collect();
        let runs: Vec<_> = records(f[1])
            .into_iter()
            .map(|[a, b, k]| (a..b, [Kind::Plain, Kind::Styled, Kind::Emoji][k as usize]))
            .collect();
        let ranges = |field| records(field).into_iter().map(|[a, b]| a..b).collect::<Vec<_>>();
        let got = overlay(f[0].parse().unwrap(), &runs, &ranges(f[2]), &ranges(f[3]));
        let expected = (f.len() == 6).then(|| Overlay {
            runs: records(f[4])
                .into_iter()
                .map(|[a, b, i, c]| Run { range: a..b, source: usize::try_from(i).ok(), recolor: c != 0 })
                .collect(),
            links: records(f[5]).into_iter().map(|[a, b, i]| Link { range: a..b, source: i as usize }).collect(),
        });
        assert_eq!(got, expected, "{line}");
    }
}
