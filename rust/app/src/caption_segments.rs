use telegram_text_runs::caption::{Format, Kind, Span, segments};

pub fn map(span_count: u64, input: &[u8], output: &mut [u8]) -> bool {
    use Kind::*;
    let kinds = [Bold, Italic, Monospace, Strike, Underline, LinkUnderline, Spoiler, TextUrl,
        TextMention, Quote, CustomEmoji, Embedded, Link, CodeLanguage, FormattedDate];
    let Some(span_bytes) = usize::try_from(span_count).ok().and_then(|n| n.checked_mul(12)) else {
        return false;
    };
    let Some((spans, formats)) = input.split_at_checked(span_bytes) else { return false; };
    let (spans, []) = spans.as_chunks::<12>() else { return false; };
    let (formats, []) = formats.as_chunks::<16>() else { return false; };
    if spans.len() > i32::MAX as usize || formats.len() > i32::MAX as usize { return false; }
    let spans = spans.iter().map(|record| {
        let (words, []) = record.as_chunks::<4>() else { unreachable!() };
        Span { length: i32::from_ne_bytes(words[0]), font: i32::from_ne_bytes(words[1]).try_into().ok(),
            ink: i32::from_ne_bytes(words[2]).try_into().ok() }
    }).collect::<Vec<_>>();
    let Some(formats) = formats.iter().map(|record| {
        let (words, []) = record.as_chunks::<4>() else { return None; };
        Some(Format { lower: i32::from_ne_bytes(words[0]), upper: i32::from_ne_bytes(words[1]),
            kind: *kinds.get(usize::try_from(i32::from_ne_bytes(words[2])).ok()?)?,
            value: u32::try_from(i32::from_ne_bytes(words[3])).ok()? })
    }).collect::<Option<Vec<_>>>() else { return false; };
    let Some(caption) = segments(&spans, &formats) else { return false; };
    let lists = [caption.embedded, caption.quotes, caption.spoilers, caption.dates, caption.links];
    let Some(needed) = caption.runs.len().checked_mul(4)
        .and_then(|n| n.checked_add(6))
        .and_then(|n| lists.iter().try_fold(n, |n, items| n.checked_add(items.len().checked_mul(3)?)))
        .and_then(|n| n.checked_mul(4)) else { return false; };
    if output.len() < needed || caption.runs.len() > i32::MAX as usize
        || lists.iter().any(|items| items.len() > i32::MAX as usize) { return false; }
    let mut words = output[..needed].chunks_exact_mut(4);
    let mut write = |v: i32| words.next().unwrap().copy_from_slice(&v.to_ne_bytes());
    write(caption.runs.len() as i32);
    for list in &lists { write(list.len() as i32); }
    for run in caption.runs {
        write(run.lower); write(run.upper); write(run.span as i32);
        write(i32::from(run.strikethrough) | (i32::from(run.underline) << 1)
            | (i32::from(run.embedded) << 2) | (i32::from(run.custom_emoji) << 3));
    }
    for list in lists {
        for item in list { write(item.lower); write(item.upper); write(item.format as i32); }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::map;
    fn bytes(words: &[i32]) -> Vec<u8> { words.iter().flat_map(|w| w.to_ne_bytes()).collect() }
    fn words(bytes: &[u8]) -> Vec<i32> {
        bytes.chunks_exact(4).map(|w| i32::from_ne_bytes(w.try_into().unwrap())).collect()
    }

    #[test]
    fn wire_matches_recorded_swift_runs_and_occurrences() {
        for line in include_str!("../../text-runs/tests/caption.txt").lines() {
            let mut fields = line.split(';').map(|s| s.split_whitespace().map(|n| n.parse::<i32>().unwrap()).collect::<Vec<_>>());
            let spans = fields.next().unwrap();
            let formats = fields.next().unwrap();
            let span_count = spans.len() / 3;
            let mut input = spans.clone();
            input.extend(&formats);
            let mut output = vec![0; (6 + 4 * span_count + 14 * (formats.len() / 4)) * 4];
            assert!(map(span_count as u64, &bytes(&input), &mut output));
            let out = words(&output);
            let mut cursor = 6;
            let mut actual = Vec::new();
            for _ in 0..out[0] {
                let [lo, hi, span, flags] = out[cursor..cursor + 4].try_into().unwrap();
                let index = 3 * span as usize;
                actual.extend([lo, hi, spans[index + 1], spans[index + 2], flags & 1, (flags >> 1) & 1,
                    (flags >> 2) & 1, (flags >> 3) & 1]);
                cursor += 4;
            }
            assert_eq!(actual, fields.next().unwrap(), "{line}");
            for kind in 1..6 {
                let mut actual = Vec::new();
                for _ in 0..out[kind] {
                    let [lo, hi, index]: [i32; 3] = out[cursor..cursor + 3].try_into().unwrap();
                    actual.extend([lo, hi, if kind == 3 { -1 } else { index }]);
                    cursor += 3;
                }
                assert_eq!(actual, fields.next().unwrap(), "{line}");
            }
            assert!(fields.next().is_none());
        }
    }

    #[test]
    fn rejects_bad_wire_and_small_output() {
        let span = [2, 0, 0];
        let mut output = [0; 40];
        assert!(!map(2, &bytes(&span), &mut output));
        assert!(!map(1, &bytes(&[2, 0, 0, 0, 1, 15, 0]), &mut output));
        assert!(!map(1, &bytes(&[2, 0, 0, 0, 1, 12, -1]), &mut output));
        assert!(!map(1, &bytes(&span), &mut output[..39]));
        assert!(map(1, &bytes(&span), &mut output));
        assert_eq!(words(&output), [1, 0, 0, 0, 0, 0, 0, 2, 0, 0]);
    }
}
