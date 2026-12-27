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

#[test]
fn runs_keep_the_first_span_across_empty_spans_and_format_cuts() {
    let empty = Span { length: i32::MIN, font: None, ink: None };
    let first = Span { length: 3, ..empty };
    let tail = Span { length: i32::MAX - 3, ..empty };
    let link = Format { lower: 1, upper: i32::MAX - 1, kind: Link, value: 0 };
    let caption = segments(&[empty, first, empty, tail, empty], &[link]).unwrap();
    let runs: Vec<_> = caption.runs.iter().map(|r| (r.lower, r.upper, r.span)).collect();
    assert_eq!(runs, [(0, 1, 1), (1, i32::MAX - 1, 1), (i32::MAX - 1, i32::MAX, 3)]);
}
