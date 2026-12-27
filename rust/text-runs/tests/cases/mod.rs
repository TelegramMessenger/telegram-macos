use telegram_text_runs::{Face, Mark, Run, Style};

pub fn message(kind: &str, n: i32) -> Vec<Mark> {
    let plain = Style::default();
    let pre = Style { face: Some(Face::Mono), ink: Some(1), quote: Some(0), ..plain };
    let bold = Style { bold: true, face: Some(Face::Bold), ..plain };
    let italic = Style { italic: true, face: Some(Face::Italic), ..plain };
    let link = Style { ink: Some(0), ..plain };
    let mark = |lower, upper, style| Mark { lower, upper, style, reset: false };
    match kind {
        "short" => vec![
            mark(1, 8, bold),
            mark(6, 12, italic),
            mark(8, 15, link),
            mark(8, 15, Style { underline: true, ..plain }),
            mark(10, 12, Style { emoji: Some(0), ..plain }),
        ]
        .into_iter()
        .take(n as usize)
        .collect(),
        "code" => std::iter::once(mark(0, n, pre))
            .chain((0..n).map(|i| mark(i, i + 1, Style { ink: Some(i as u32 + 2), ..plain })))
            .collect(),
        "same" | "nested" => (0..n)
            .map(|i| {
                let style = Style { ink: Some(i as u32), ..pre };
                if kind == "same" { mark(0, n, style) } else { mark(i, 2 * n - i, style) }
            })
            .collect(),
        "covered" => std::iter::once(mark(0, n + 1, link))
            .chain((1..n).rev().map(|i| mark(i, n, Style { ink: Some(i as u32), ..plain })))
            .collect(),
        "edges" => vec![
            mark(i32::MIN, -9, link),
            mark(-9, 0, link),
            mark(1, 2, link),
            mark(2, 2, bold),
            mark(8, 3, italic),
            mark(4, 12, pre),
            mark(6, 9, italic),
            mark(5, 11, bold),
            mark(7, 8, pre),
            mark(8, 9, Style { emoji: Some(0), ..plain }),
            Mark { reset: true, ..mark(9, 10, Style { emoji: Some(1), ..plain }) },
            mark(12, 13, pre),
            mark(13, i32::MAX, link),
        ]
        .into_iter()
        .take(n as usize)
        .collect(),
        "random" => {
            let mut state = n as u64;
            let mut next = |limit| {
                state ^= state << 13;
                state ^= state >> 7;
                state ^= state << 17;
                (state % limit) as i32
            };
            (0..next(96))
                .map(|_| {
                    let lower = next(64) - 8;
                    let upper = lower + next(32) - 4;
                    let value = Some(next(5) as u32);
                    let mut m = mark(lower, upper, plain);
                    let style = match next(13) {
                        0 => bold,
                        1 => italic,
                        2 => pre,
                        3 => Style { strike: true, ..plain },
                        4 => Style { underline: true, ..plain },
                        5 => Style { spoiler: true, ..plain },
                        6 => Style { quote: value, ..plain },
                        7 => Style { emoji: value, ..plain },
                        8 => Style { face: Some(Face::Mono), ink: value, ..plain },
                        9 => Style { face: Some(Face::Italic), ..plain },
                        10 => {
                            m.reset = true;
                            Style { emoji: value, ..plain }
                        }
                        _ => Style { ink: value, ..plain },
                    };
                    m.style = style;
                    m
                })
                .collect()
        }
        _ => unreachable!(),
    }
}

pub fn fields(run: &Run) -> [i64; 6] {
    let flags = [run.bold, run.italic, run.mono, run.strike, run.underline, run.spoiler];
    let bits = flags.into_iter().rev().fold(0, |bits, flag| 2 * bits + i64::from(flag));
    let id = |value: Option<u32>| value.map_or(-1, i64::from);
    [run.location.into(), run.length.into(), bits, id(run.emoji), id(run.ink), id(run.quote)]
}

pub fn hash(runs: &[Run]) -> u64 {
    runs.iter()
        .flat_map(fields)
        .fold(0xcbf2_9ce4_8422_2325, |hash, value| (hash ^ value as u64).wrapping_mul(0x100_0000_01b3))
}
