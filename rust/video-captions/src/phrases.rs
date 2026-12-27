use crate::{maximum, minimum};
use std::{collections::VecDeque, ops::Range};
use telegram_characters::joins_the_next;

const PAUSE: f64 = 0.7;
const SMALL_PAUSE: f64 = 0.2;
const LINGER: f64 = 0.3;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct CaptionWord<'a> {
    pub text: &'a str,
    pub start: f64,
    pub end: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Phrase {
    pub words: Range<usize>,
    pub start: f64,
    pub end: f64,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Mark {
    None,
    Sentence,
    Clause,
}

fn last_mark(text: &str) -> Mark {
    let mut characters = text.chars().rev().peekable();
    while let Some(character) = characters.next() {
        let closing = "\"'”’»)]}」』）】〕〉\u{232a}》］｝".contains(character);
        let mark = if ".?!…。！？؟۔\u{17d4}".contains(character) {
            Mark::Sentence
        } else if ",;:—–،、؛\u{37e}".contains(character) {
            Mark::Clause
        } else {
            Mark::None
        };
        if (!closing && mark == Mark::None)
            || characters
                .peek()
                .is_some_and(|&character| !character.is_ascii() && joins_the_next(character))
        {
            return Mark::None;
        }
        if !closing {
            return mark;
        }
    }
    Mark::None
}

pub fn line_phrases(
    words: &[CaptionWord<'_>],
    widths: &[f64],
    space_width: f64,
    max_width: f64,
) -> Vec<Phrase> {
    if words.is_empty() || widths.len() < words.len() {
        return Vec::new();
    }
    let mut offsets = Vec::with_capacity(words.len() + 1);
    offsets.push(0.0);
    for &width in &widths[..words.len()] {
        offsets.push(offsets[offsets.len() - 1] + width + space_width);
    }
    let width = |range: Range<usize>| offsets[range.end] - offsets[range.start] - space_width;
    let gap = |index: usize| words[index].start - words[index - 1].end;
    let marks: Vec<_> = words.iter().map(|word| last_mark(word.text)).collect();

    let mut ranges = VecDeque::new();
    let mut first = 0;
    for (index, mark) in marks.iter().enumerate() {
        if index - first >= 127
            || index + 1 == words.len()
            || *mark == Mark::Sentence
            || gap(index + 1) > PAUSE
        {
            ranges.push_back(first..index + 1);
            first = index + 1;
        }
    }

    let ranges = merge_short(ranges, max_width, width, gap);
    let mut choices = Vec::new();
    let mut lines = Vec::new();
    for range in ranges {
        balanced_lines(
            range,
            max_width,
            width,
            &marks,
            gap,
            &mut choices,
            &mut lines,
        );
    }

    lines
        .iter()
        .enumerate()
        .map(|(index, range)| {
            let start = words[range.start].start;
            let mut end = maximum(start, words[range.end - 1].end) + LINGER;
            if let Some(next) = lines.get(index + 1) {
                end = minimum(end, maximum(start, words[next.start].start));
            }
            Phrase {
                words: range.clone(),
                start,
                end,
            }
        })
        .collect()
}

fn merge_short(
    mut ranges: VecDeque<Range<usize>>,
    max_width: f64,
    width: impl Fn(Range<usize>) -> f64,
    gap: impl Fn(usize) -> f64,
) -> Vec<Range<usize>> {
    let mut merged: Vec<Range<usize>> = Vec::with_capacity(ranges.len());
    while let Some(range) = ranges.pop_front() {
        if range.len() > 2 {
            merged.push(range);
            continue;
        }
        let left = merged.last().and_then(|left| {
            let gap = gap(range.start);
            (gap <= PAUSE && width(left.start..range.end) <= max_width).then_some(gap)
        });
        let right = ranges.front().and_then(|right| {
            let gap = gap(range.end);
            (gap <= PAUSE && width(range.start..right.end) <= max_width).then_some(gap)
        });
        if let Some(left) = left
            && right.is_none_or(|right| left <= right)
        {
            let previous = merged.pop().expect("a left candidate exists");
            ranges.push_front(previous.start..range.end);
        } else if right.is_some() {
            let next = ranges.pop_front().expect("a right candidate exists");
            ranges.push_front(range.start..next.end);
        } else {
            merged.push(range);
        }
    }
    merged
}

#[derive(Clone, Copy)]
struct Choice {
    cost: f64,
    from: usize,
}

fn balanced_lines(
    range: Range<usize>,
    max_width: f64,
    width: impl Fn(Range<usize>) -> f64,
    marks: &[Mark],
    gap: impl Fn(usize) -> f64,
    best: &mut Vec<Option<Choice>>,
    output: &mut Vec<Range<usize>>,
) {
    let total = width(range.clone());
    if total <= max_width || range.len() == 1 {
        output.push(range);
        return;
    }
    let count = range.len();
    let mut line_count = 1;
    let mut line_start = range.start;
    for index in range.clone() {
        if index > line_start && width(line_start..index + 1) > max_width {
            line_count += 1;
            line_start = index;
        }
    }
    if line_count == 1 {
        output.push(range);
        return;
    }
    let target = total / line_count as f64;
    let columns = count + 1;
    best.resize((line_count + 1) * columns, None);
    best.fill(None);
    best[0] = Some(Choice { cost: 0.0, from: 0 });

    for line in 1..=line_count {
        for end in line..=count {
            let past = range.start + end;
            let mut winner: Option<Choice> = None;
            for from in (line - 1..end).rev() {
                let line_width = width(range.start + from..past);
                if line_width > max_width && end - from > 1 {
                    break;
                }
                if let Some(previous) = best[(line - 1) * columns + from] {
                    let deviation = (line_width - target) / target;
                    let mut cost = previous.cost + deviation * deviation;
                    if end - from == 1 {
                        cost += 0.5;
                    }
                    if end < count {
                        if marks[past - 1] == Mark::Clause {
                            cost -= 0.3;
                        }
                        if gap(past) > SMALL_PAUSE {
                            cost -= 0.15;
                        }
                    }
                    if winner.is_none_or(|winner| cost < winner.cost) {
                        winner = Some(Choice { cost, from });
                    }
                }
            }
            best[line * columns + end] = winner;
        }
    }

    let first_output = output.len();
    let mut end = count;
    for line in (1..=line_count).rev() {
        let Some(choice) = best[line * columns + end] else {
            break;
        };
        output.push(range.start + choice.from..range.start + end);
        end = choice.from;
    }
    output[first_output..].reverse();
}

#[cfg(test)]
mod tests {
    use super::{Mark, last_mark};

    #[test]
    fn only_standalone_swift_punctuation_ends_a_line_group() {
        assert!(last_mark("word\u{17d4}") == Mark::Sentence);
        assert!(last_mark("word\u{104b}") == Mark::None);
        assert!(last_mark("word\u{037e}") == Mark::Clause);
        assert!(last_mark("word.\u{0600}»") == Mark::None);
        assert!(last_mark("word.\u{0301}") == Mark::None);
        assert!(last_mark("word.»") == Mark::Sentence);
        assert!(last_mark("word.\u{232a}") == Mark::Sentence);
    }
}
