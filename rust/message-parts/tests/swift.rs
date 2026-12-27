#![forbid(unsafe_code)]

use telegram_message_parts::{Kind, Mark, split};

fn decode(hex: &str) -> String {
    if hex == "-" {
        return String::new();
    }
    let bytes = (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
        .collect();
    String::from_utf8(bytes).unwrap()
}

fn parse(field: &str) -> (usize, String, Vec<Mark<'static>>) {
    let (n, state) = field.split_once(' ').unwrap();
    let mut fields = state.split(',');
    let text = decode(fields.next().unwrap());
    let marks = fields
        .map(|part| {
            let mut f = part.split(':');
            let weight = f.next().unwrap();
            let start = f.next().unwrap().parse().unwrap();
            let end = f.next().unwrap().parse().unwrap();
            let payload = f.next().unwrap();
            let id = || payload.parse().unwrap();
            let kind = match weight {
                "0" => Kind::Bold,
                "1" => Kind::Italic,
                "2" => Kind::Pre(decode(payload).into()),
                "3" => Kind::Code,
                "4" => Kind::Strike,
                "5" => Kind::User(id()),
                "6" => Kind::Url(id()),
                "7" => Kind::Spoiler,
                "8" => Kind::Underline,
                "9" => Kind::Animated(id()),
                "10" => Kind::Date(id()),
                "11" => Kind::Quote(id()),
                "12" => Kind::AnalyticsExcluded,
                _ => panic!(),
            };
            Mark {
                range: start..end,
                kind,
            }
        })
        .collect();
    (n.parse().unwrap(), text, marks)
}

#[test]
fn same_parts_as_swift() {
    for (i, line) in include_str!("swift.txt").lines().enumerate() {
        let mut states = line.split('\t').map(parse);
        let (limit, draft, marks) = states.next().unwrap();
        let result = split(&draft, &marks, limit);
        let mut offset = 0;
        for part in result.parts {
            let (end, text, expected) = states.next().unwrap();
            assert_eq!(part.source_end, end, "case {} {draft:?} at {offset}", i + 1);
            assert_eq!(
                String::from_utf16(&result.text[part.text]).unwrap(),
                text,
                "case {} {draft:?} at {offset}",
                i + 1
            );
            assert_eq!(
                result.marks[part.marks],
                expected,
                "case {} {draft:?} at {offset}",
                i + 1
            );
            offset = end;
        }
        assert!(states.next().is_none());
    }
}

#[test]
fn markdown_limit_in_utf16_units() {
    for size in [16_383, 16_384, 16_385] {
        let draft = format!("**😀** {}", "a".repeat(size - 7));
        let result = split(&draft, &[], 0);
        if size <= 16_384 {
            assert_eq!(
                result.marks,
                [Mark {
                    range: 0..2,
                    kind: Kind::Bold
                }]
            );
            assert_eq!(result.text.len(), size - 4);
        } else {
            assert!(result.marks.is_empty());
            assert!(result.text.iter().copied().eq(draft.encode_utf16()));
        }
    }
}

#[test]
fn code_and_link_across_the_sender_limit() {
    let draft = format!("{}👩‍🚀x", "a".repeat(4095));
    let marks = [
        Mark {
            range: isize::MIN..isize::MAX,
            kind: Kind::Code,
        },
        Mark {
            range: 4094..4100,
            kind: Kind::Url(7),
        },
    ];
    let result = split(&draft, &marks, 4096);
    assert_eq!(result.parts.len(), 2);
    assert_eq!(result.parts[0].source_end, 4095);
    assert_eq!(
        result.marks,
        [
            Mark {
                range: 0..4095,
                kind: Kind::Code
            },
            Mark {
                range: 4094..4095,
                kind: Kind::Url(7)
            },
            Mark {
                range: 0..6,
                kind: Kind::Code
            },
            Mark {
                range: 0..5,
                kind: Kind::Url(7)
            },
        ]
    );
}
