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

#[test]
fn range_wire_matches_existing_emoji_reference() {
    use telegram_text_runs::replacements::emoji_range_wire;
    for line in include_str!("replacements.txt").lines() {
        let fields: Vec<Vec<i64>> =
            line.split('|').map(|s| s.split_whitespace().map(|n| n.parse().unwrap()).collect()).collect();
        let text = String::from_utf8(fields[0].iter().map(|&b| b as u8).collect()).unwrap();
        let len = text.encode_utf16().count() as i64;
        let placed: Vec<_> = fields[1]
            .chunks_exact(3)
            .enumerate()
            .filter(|(_, p)| p[2] == 1)
            .filter_map(|(i, p)| {
                let start = p[0].clamp(0, len);
                let end = p[1].clamp(start, len);
                (start < end).then_some((i, start, end))
            })
            .collect();
        if placed.is_empty() {
            continue;
        }
        let rest: Vec<_> = fields[1].chunks_exact(3).filter(|p| p[2] != 1).flat_map(|p| [p[0], p[1]]).collect();
        let wire: Vec<_> = [placed.len() as i64]
            .into_iter()
            .chain(placed.iter().flat_map(|&(_, a, b)| [a, b]))
            .chain(rest.iter().copied())
            .chain(fields[2].iter().copied())
            .flat_map(i64::to_le_bytes)
            .collect();
        let mut output = vec![0; wire.len() + placed.len() * 8];
        assert!(emoji_range_wire(len as u64, &wire, &mut output));
        let words: Vec<_> = output.chunks_exact(8).map(|p| i64::from_le_bytes(p.try_into().unwrap())).collect();
        let kept: Vec<_> = words[1..1 + words[0] as usize * 3]
            .chunks_exact(3)
            .flat_map(|p| [placed[p[0] as usize].0 as i64, p[1], p[2]])
            .collect();
        assert_eq!(kept, fields[5]);
        let start = 1 + placed.len() * 3;
        assert_eq!(words[start..start + rest.len()], fields[4]);
        let syntax: Vec<_> = words[start + rest.len()..]
            .chunks_exact(2)
            .enumerate()
            .filter(|(_, p)| p[0] < p[1])
            .flat_map(|(i, p)| [i as i64, p[0], p[1]])
            .collect();
        assert_eq!(syntax, fields[6]);
        assert!(!emoji_range_wire(len as u64, &wire[..wire.len() - 1], &mut output));
    }
}
