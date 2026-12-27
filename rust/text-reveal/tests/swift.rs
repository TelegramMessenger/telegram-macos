use telegram_text_reveal::{Character, Content, Line, reveal};

fn number(word: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(word, 16).unwrap())
}

#[test]
fn swift_keyframes() {
    for case in include_str!("swift.txt").lines() {
        let mut words = case.split_whitespace();
        let rows: Vec<_> = (0..words.next().unwrap().parse::<usize>().unwrap())
            .map(|_| {
                let left = number(words.next().unwrap());
                let bottom = number(words.next().unwrap());
                let right = number(words.next().unwrap());
                let length = words.next().unwrap().parse().unwrap();
                let width = number(words.next().unwrap());
                let n = words.next().unwrap().parse::<i32>().unwrap();
                let chars: Option<Vec<_>> = (n >= 0).then(|| {
                    (0..n)
                        .map(|i| Character {
                            width: number(words.next().unwrap()),
                            offset: f64::from(10 - 2 * i),
                        })
                        .collect()
                });
                (left, bottom, right, length, width, chars)
            })
            .collect();
        let lines: Vec<_> = rows
            .iter()
            .map(
                |&(left, bottom, visual_right, length, width, ref chars)| Line {
                    left,
                    bottom,
                    visual_right,
                    content: chars
                        .as_deref()
                        .map_or(Content::Unmeasured { length, width }, Content::Characters),
                },
            )
            .collect();
        let mut budgets = Vec::new();
        let mut expected = Vec::new();
        while let Some(b) = words.next() {
            budgets.push(b.parse().unwrap());
            expected.push((
                words.next().unwrap().parse().unwrap(),
                number(words.next().unwrap()).to_bits(),
                number(words.next().unwrap()).to_bits(),
            ));
        }
        let actual: Vec<_> = reveal(&lines, &budgets)
            .iter()
            .map(|r| (r.count, r.width.to_bits(), r.height.to_bits()))
            .collect();
        assert_eq!(actual, expected, "{case}");
    }
}
