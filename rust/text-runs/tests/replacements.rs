#![forbid(unsafe_code)]

use telegram_text_runs::replacements::{Entity, Kind, Mark, dates, embed};

fn ranges(marks: &[Mark]) -> Vec<i64> {
    marks.iter().flat_map(|m| [m.range.start, m.range.end]).collect()
}

fn indexed(marks: &[Mark]) -> Vec<i64> {
    marks.iter().flat_map(|m| [m.source as i64, m.range.start, m.range.end]).collect()
}

#[test]
fn same_replacements_as_swift() {
    for line in include_str!("replacements.txt").lines() {
        let f: Vec<Vec<i64>> =
            line.split('|').map(|s| s.split_whitespace().map(|n| n.parse().unwrap()).collect()).collect();
        let string = |i: usize| String::from_utf8(f[i].iter().map(|&b| b as u8).collect()).unwrap();
        let text = string(0);
        let entities: Vec<_> = f[1]
            .chunks(3)
            .map(|p| Entity {
                range: p[0]..p[1],
                kind: match p[2] {
                    0 => Kind::Other,
                    1 => Kind::Emoji,
                    n => Kind::Date(["", "12:30", "🗓️", "Tue"][n as usize - 2]),
                },
            })
            .collect();
        let syntax: Vec<_> = f[2].chunks(2).map(|p| p[0]..p[1]).collect();
        let e = embed(&text, &entities, &syntax);
        assert_eq!(e.text, string(3), "{line}");
        assert_eq!(ranges(&e.entities), f[4], "{line}");
        assert_eq!(indexed(&e.emoji), f[5], "{line}");
        assert_eq!(indexed(&e.syntax), f[6], "{line}");
        let d = dates(&text, &entities);
        assert_eq!(d.text, string(7), "{line}");
        assert_eq!(ranges(&d.entities), f[8], "{line}");
    }
}
