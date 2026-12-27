use std::collections::BinaryHeap;

#[derive(Clone, Copy, Debug)]
pub struct Span {
    pub length: i32,
    pub font: Option<u32>,
    pub ink: Option<u32>,
}

#[derive(Clone, Copy, Debug)]
pub enum Kind {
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
}

#[derive(Clone, Copy, Debug)]
pub struct Format {
    pub lower: i32,
    pub upper: i32,
    pub kind: Kind,
    pub value: u32,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Run {
    pub lower: i32,
    pub upper: i32,
    pub span: usize,
    pub strikethrough: bool,
    pub underline: bool,
    pub embedded: bool,
    pub custom_emoji: bool,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Occurrence {
    pub lower: i32,
    pub upper: i32,
    pub format: usize,
}

#[derive(Default, Debug, Eq, PartialEq)]
pub struct Caption {
    pub runs: Vec<Run>,
    pub embedded: Vec<Occurrence>,
    pub quotes: Vec<Occurrence>,
    pub spoilers: Vec<Occurrence>,
    pub dates: Vec<Occurrence>,
    pub links: Vec<Occurrence>,
}

pub fn segments(spans: &[Span], formats: &[Format]) -> Option<Caption> {
    use Kind::*;
    const KINDS: usize = FormattedDate as usize + 1;
    let length = spans.iter().try_fold(0i32, |n, s| n.checked_add(s.length.max(0)))?;
    let mut cuts = Vec::new();
    for (i, f) in formats.iter().enumerate() {
        if 0 <= f.lower && f.lower < f.upper && f.upper <= length {
            cuts.push((f.lower, i));
            cuts.push((f.upper, i));
        }
    }
    cuts.sort_unstable();
    let mut cuts = cuts.into_iter().peekable();
    let mut active: [BinaryHeap<usize>; KINDS] = Default::default();
    let mut previous = [None; KINDS];
    let mut result = Caption::default();
    let mut lower = 0;
    for (span, s) in spans.iter().enumerate() {
        let end = lower + s.length.max(0);
        while lower < end {
            while let Some((_, i)) = cuts.next_if(|&(at, _)| at == lower) {
                let f = formats[i];
                if f.lower == lower {
                    active[f.kind as usize].push(i);
                }
            }
            let upper = cuts.peek().map_or(end, |&(at, _)| end.min(at));
            let mut values = active.each_mut().map(|heap| {
                while let Some(&i) = heap.peek() {
                    let f = formats[i];
                    if f.upper > lower {
                        return Some(match f.kind {
                            Bold | Italic | Monospace | Strike | Underline | LinkUnderline | Spoiler => 0,
                            _ => f.value,
                        });
                    }
                    heap.pop();
                }
                None
            });
            if values[Underline as usize].is_some() {
                values[LinkUnderline as usize] = Some(0);
            }
            for (kind, list) in [
                (Embedded, &mut result.embedded),
                (Quote, &mut result.quotes),
                (Spoiler, &mut result.spoilers),
                (FormattedDate, &mut result.dates),
                (Link, &mut result.links),
            ] {
                let k = kind as usize;
                if let Some(&format) = active[k].peek() {
                    if values[k] == previous[k]
                        && let Some(last) = list.last_mut()
                    {
                        last.upper = upper;
                    } else {
                        list.push(Occurrence { lower, upper, format });
                    }
                }
            }
            if let Some(last) = result.runs.last_mut()
                && previous == values
                && spans[last.span].font == s.font
                && spans[last.span].ink == s.ink
            {
                last.upper = upper;
            } else {
                result.runs.push(Run {
                    lower,
                    upper,
                    span,
                    strikethrough: values[Strike as usize].is_some(),
                    underline: values[LinkUnderline as usize].is_some(),
                    embedded: values[Embedded as usize].is_some(),
                    custom_emoji: values[CustomEmoji as usize].is_some(),
                });
            }
            previous = values;
            lower = upper;
        }
    }
    Some(result)
}
