use telegram_reveal_plan::*;
use telegram_text_reveal::{Character, Content, Line};

pub fn answer(record: &str) -> String {
    let mut fields = record.split_whitespace();
    let n = fields.next().unwrap().parse::<usize>().unwrap();
    let data: Vec<_> = (0..n)
        .map(|_| {
            let kind = fields.next().unwrap().parse::<u8>().unwrap();
            let x = fields.next().unwrap().parse::<f64>().unwrap();
            (kind, x, fields.next().unwrap().parse::<f64>().unwrap())
        })
        .collect();
    let mut number = || fields.next().unwrap().parse::<usize>().unwrap();
    let glyphs = [(3., 12.), (0., 9.), (4., 6.), (8., 3.)].map(|(width, offset)| Character { width, offset });
    let lines: Vec<_> = data
        .iter()
        .map(|&(k, _, w)| {
            [Line {
                left: 0.,
                bottom: 14.,
                visual_right: w,
                content: if k == 6 {
                    Content::Characters(&glyphs)
                } else {
                    Content::Unmeasured { length: 8, width: w }
                },
            }]
        })
        .collect();
    let mut cursor = 0;
    let ranges: Vec<_> = data
        .iter()
        .map(|&(k, _, w)| {
            let start = cursor;
            cursor += match k {
                1 => 0,
                4 => 16,
                5 => w as usize + 16,
                6 => 15,
                _ => w as usize,
            };
            start..cursor
        })
        .collect();
    let rows: Vec<_> =
        ranges.iter().map(|r| [Row { start: r.start, bottom: 7. }, Row { start: r.start + 5, bottom: 26. }]).collect();
    let children: Vec<_> = ranges
        .iter()
        .map(|r| {
            [Item {
                start: r.end.saturating_sub(16),
                end: r.end,
                frame: Rect { x: 0., y: 0., width: 16., height: 12. },
                kind: Kind::Other,
            }]
        })
        .collect();
    let items: Vec<_> = data
        .iter()
        .enumerate()
        .map(|(i, &(k, x, width))| Item {
            start: ranges[i].start,
            end: ranges[i].end,
            frame: Rect { x, y: (30 * i) as f64, width, height: 26. },
            kind: match k {
                0 | 6 => Kind::Text(&lines[i]),
                1 => Kind::Thinking,
                2 => Kind::Code,
                3 => Kind::Other,
                4 => Kind::Table { title_height: 0., rows: &rows[i] },
                5 => Kind::Details { title_height: 14., body: &children[i] },
                _ => unreachable!(),
            },
        })
        .collect();
    let groups = number();
    let samples: Vec<_> = (0..groups.max(1))
        .map(|_| {
            let (end, fixed) = if groups == 0 { (n, false) } else { (number(), number() != 0) };
            let values: Vec<_> = (0..number())
                .map(|_| Sample {
                    time: match number() {
                        0 => -0.0,
                        tick => tick as f64 / 20.,
                    },
                    count: number(),
                })
                .collect();
            (end, fixed, values)
        })
        .collect();
    let segments: Vec<_> =
        samples.iter().map(|(end, fixed, samples)| Segment { end: *end, no_animate: *fixed, samples }).collect();
    let streams = if groups == 0 { Streams::Main(&samples[0].2) } else { Streams::Draft(&segments) };
    let pieces: Vec<_> = (0..number())
        .map(|_| {
            let k = number();
            let index = number();
            match k {
                0 => Piece::Text(index),
                1 | 4 => Piece::Element(index),
                2 => Piece::Group(index),
                3 => Piece::Unmapped,
                _ => unreachable!(),
            }
        })
        .collect();
    let actual = plan(&items, (50., (n * 30 + 6) as f64), streams, &pieces);
    let mut answer = String::new();
    if let Ok(Decision::Show(p)) = actual {
        assert!(p.kept.windows(2).all(|pair| pair[0] < pair[1]));
        answer.push_str(&p.delay.map_or("-".to_owned(), |v| format!("{:x}", v.to_bits())));
        for i in 0..pieces.len() {
            if !p.kept.contains(&i) {
                answer.push_str(" x");
            } else if let Some(a) = p.animations.iter().find(|a| a.piece == i) {
                answer.push_str(&format!(" {}", a.frames.len()));
                for f in &a.frames {
                    answer.push_str(&format!(" {:x} {}", f.time.to_bits(), f.count));
                }
            } else {
                answer.push_str(" 0");
            }
        }
    } else if let Ok(Decision::Refresh { delay, .. }) = actual {
        answer = format!("refresh {}", delay.map_or("-".to_owned(), |d| format!("{:x}", d.to_bits())));
    } else {
        assert_eq!(actual, Err(Refusal::NoSamples));
        answer.push_str("nil");
    }
    assert!(fields.next().is_none());
    answer
}
