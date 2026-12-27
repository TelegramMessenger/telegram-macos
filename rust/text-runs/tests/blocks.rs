#![forbid(unsafe_code)]

use telegram_text_runs::blocks::{Entity, Kind, paragraphs};

#[test]
fn same_blocks_as_swift() {
    for line in include_str!("blocks.txt").lines() {
        let f: Vec<Vec<i64>> =
            line.split('|').map(|s| s.split_whitespace().map(|n| n.parse().unwrap()).collect()).collect();
        let string = |i: usize| String::from_utf8(f[i].iter().map(|&b| b as u8).collect()).unwrap();
        let entities: Vec<_> = f[2]
            .chunks(3)
            .map(|p| Entity {
                range: p[0]..p[1],
                kind: match p[2] {
                    0 => Kind::Other,
                    1 => Kind::Quote,
                    n => Kind::Pre(n as u32),
                },
            })
            .collect();
        let colors: Vec<_> = f[3].chunks(2).map(|p| p[0]..p[1]).collect();
        let result = paragraphs(&string(1), &entities, &colors, f[0][0] != 0);
        assert_eq!(result.text, string(4), "{line}");
        let marks: Vec<_> = result
            .marks
            .iter()
            .flat_map(|m| {
                let kind = m.source.map_or(-1, |i| match entities[i].kind {
                    Kind::Other => 100 + i as i64,
                    Kind::Quote => 10 + i as i64,
                    Kind::Pre(language) => language as i64,
                });
                [m.range.start, m.range.end, kind]
            })
            .collect();
        assert_eq!(marks, f[5], "{line}");
        let colors: Vec<_> =
            result.colors.iter().flat_map(|m| [m.range.start, m.range.end, m.source.unwrap() as i64]).collect();
        assert_eq!(colors, f[6], "{line}");
    }
}
