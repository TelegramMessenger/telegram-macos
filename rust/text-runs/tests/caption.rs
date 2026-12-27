#![forbid(unsafe_code)]

use telegram_text_runs::caption::{Format, Kind::*, Span, segments};

#[test]
fn same_caption_as_swift() {
    let kinds = [
        Bold,
        Italic,
        Monospace,
        Strike,
        Underline,
        LinkUnderline,
        Spoiler,
        TextUrl,
        TextMention,
        Quote,
        CustomEmoji,
        Embedded,
        Link,
        CodeLanguage,
        FormattedDate,
    ];
    for line in include_str!("caption.txt").lines() {
        let mut fields =
            line.split(';').map(|s| s.split_whitespace().map(|n| n.parse::<i32>().unwrap()).collect::<Vec<_>>());
        let spans: Vec<_> = fields
            .next()
            .unwrap()
            .chunks(3)
            .map(|s| Span { length: s[0], font: s[1].try_into().ok(), ink: s[2].try_into().ok() })
            .collect();
        let formats: Vec<_> = fields
            .next()
            .unwrap()
            .chunks(4)
            .map(|f| Format { lower: f[0], upper: f[1], kind: kinds[f[2] as usize], value: f[3] as u32 })
            .collect();
        let c = segments(&spans, &formats).unwrap();
        let runs: Vec<_> = c
            .runs
            .iter()
            .flat_map(|r| {
                let span = spans[r.span];
                [
                    r.lower,
                    r.upper,
                    span.font.map_or(-1, |x| x as i32),
                    span.ink.map_or(-1, |x| x as i32),
                    r.strikethrough as i32,
                    r.underline as i32,
                    r.embedded as i32,
                    r.custom_emoji as i32,
                ]
            })
            .collect();
        assert_eq!(runs, fields.next().unwrap(), "{line}");
        for list in [c.embedded, c.quotes, c.spoilers, c.dates, c.links] {
            let ranges: Vec<_> = list
                .iter()
                .flat_map(|r| {
                    let source = if matches!(formats[r.format].kind, Spoiler) { -1 } else { r.format as i32 };
                    [r.lower, r.upper, source]
                })
                .collect();
            assert_eq!(ranges, fields.next().unwrap(), "{line}");
        }
    }
}

#[test]
fn checked_caption_length() {
    let span = Span { length: i32::MAX, font: None, ink: None };
    assert!(segments(&[span, span], &[]).is_none());
    assert_eq!(segments(&[span], &[]).unwrap().runs[0].upper, i32::MAX);
}
