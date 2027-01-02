use crate::{maximum, minimum};
use std::{collections::VecDeque, ops::Range};
use telegram_characters::joins_the_next;

const PAUSE: f64 = 0.7 + 0.0005;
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
        if matches!(character, '\u{fe0e}' | '\u{fe0f}')
            && matches!(characters.peek(), Some('‼' | '⁉'))
        {
            continue;
        }
        let closing = "\"'”’»“‘«›‹)]}」』）】〕〉\u{232a}》］｝〗〙｣﹂﹄".contains(character);
        let mark = if ".?!‼⁇⁈⁉…。．｡！？؟۔।॥։።፧៕།\u{17d4}".contains(character)
        {
            Mark::Sentence
        } else if ",;:—–،、，；：､؛፣፤\u{37e}".contains(character) {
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

fn bare(text: &str) -> &str {
    text.trim_start_matches(|character: char| !character.is_alphanumeric())
}

fn initials(word: &str) -> bool {
    word.strip_suffix('.').is_some_and(|letters| {
        letters.split('.').all(|part| {
            let mut characters = part.chars();
            characters.next().is_some_and(char::is_alphabetic) && characters.next().is_none()
        })
    })
}

fn capital_initial(word: &str) -> bool {
    word.strip_prefix(char::is_uppercase) == Some(".")
}

fn greek(text: &str) -> bool {
    text.chars().any(|character| {
        matches!(character, '\u{370}'..='\u{3ff}' | '\u{1f00}'..='\u{1fff}')
            && character.is_alphabetic()
    })
}

fn german_month(word: &str) -> Option<(u8, bool)> {
    let word = word.trim_end_matches([',', ':', ';', '!', '?']);
    let (name, has_dot) = word.strip_suffix('.').map_or((word, false), |name| (name, true));
    Some(match name {
        "Februar" | "Feber" => (29, false),
        "April" | "Juni" | "September" | "November" => (30, false),
        "Januar" | "Jänner" | "März" | "Mai" | "Juli" | "August" | "Oktober" | "Dezember" => (31, false),
        "Feb" if has_dot => (29, true),
        "Apr" | "Jun" | "Sep" | "Sept" | "Nov" if has_dot => (30, true),
        "Jan" | "Jän" | "Mär" | "Jul" | "Aug" | "Okt" | "Dez" if has_dot => (31, true),
        _ => return None,
    })
}

fn german_date(day: &str, month: &str) -> bool {
    let Some(digits) = day.strip_suffix('.') else { return false };
    if digits.len() > 2 || !digits.bytes().all(|byte| byte.is_ascii_digit()) {
        return false;
    }
    let Some((last, _)) = german_month(month) else { return false };
    digits.parse::<u8>().is_ok_and(|day| (1..=last).contains(&day))
}

fn german_abbreviation(words: &[CaptionWord<'_>], index: usize) -> bool {
    index > 0
        && german_date(bare(words[index - 1].text), words[index].text)
        && german_month(words[index].text).is_some_and(|(_, is_short)| is_short)
        && words.get(index + 1).is_some_and(|next| bare(next.text).starts_with(char::is_lowercase))
}

fn day_number(word: &str) -> bool {
    let Some(digits) = word.strip_suffix('.') else { return false };
    let is_digits = digits.len() <= 2 && digits.bytes().all(|byte| byte.is_ascii_digit());
    is_digits && digits.parse::<u8>().is_ok_and(|day| (1..=31).contains(&day))
}

fn abbreviation(word: &str, next: Option<&str>) -> bool {
    let Some(next) = next else { return false };
    match word {
        "vs." | "approx." | "Approx." | "ca." | "bzw." | "vgl." => true,
        "etc." | "usw." => next.starts_with(char::is_lowercase),
        "No." | "Nr." => next.starts_with(|character: char| character.is_numeric()),
        _ => false,
    }
}

fn word_mark(words: &[CaptionWord<'_>], index: usize) -> Mark {
    let word = bare(words[index].text);
    if words.get(index + 1).is_some_and(|next| german_date(word, next.text)) || german_abbreviation(words, index) {
        return Mark::None;
    }
    let article = index > 0
        && ["the", "a"]
            .iter()
            .any(|article| bare(words[index - 1].text).eq_ignore_ascii_case(article));
    if ["Mr.", "Mrs.", "Ms.", "Dr.", "Prof."].contains(&word) && !article {
        return Mark::None;
    }
    let spanish_title = matches!(word, "Sra." | "Srta." | "Dra.")
        || (word == "Sr." && index > 0 && matches!(bare(words[index - 1].text), "el" | "al" | "del"));
    if spanish_title && words.get(index + 1).is_some_and(|next| bare(next.text).starts_with(char::is_uppercase)) {
        return Mark::None;
    }
    let continued = initials(word)
        && words.get(index + 1).is_some_and(|next| {
            let next = bare(next.text);
            let after_initial = index > 0 && capital_initial(bare(words[index - 1].text));
            next.starts_with(char::is_lowercase)
                || (word.starts_with(char::is_lowercase) && initials(next))
                || (capital_initial(word) && next.starts_with(char::is_uppercase)
                    && (after_initial || capital_initial(next)))
        });
    if continued {
        return Mark::None;
    }
    let lower_next = words.get(index + 1).is_some_and(|next| bare(next.text).starts_with(char::is_lowercase));
    if day_number(word) && lower_next {
        return Mark::None;
    }
    if abbreviation(word, words.get(index + 1).map(|next| bare(next.text))) {
        return Mark::None;
    }
    let question = words[index]
        .text
        .trim_end_matches(|character| "\"'”’»)]}".contains(character))
        .ends_with([';', '\u{37e}']);
    if question
        && words[index.saturating_sub(1)..=index]
            .iter()
            .any(|word| greek(word.text))
    {
        return Mark::Sentence;
    }
    last_mark(words[index].text)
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
    let marks: Vec<_> = (0..words.len())
        .map(|index| word_mark(words, index))
        .collect();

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
    let mut choices = Choices {
        ordered: offsets
            .windows(2)
            .all(|pair| pair[0] <= pair[1] && pair[1].is_finite()),
        ends: Vec::new(),
        best: Vec::new(),
    };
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

struct Choices {
    ordered: bool,
    ends: Vec<Range<usize>>,
    best: Vec<Option<Choice>>,
}

fn balanced_lines(
    range: Range<usize>,
    max_width: f64,
    width: impl Fn(Range<usize>) -> f64,
    marks: &[Mark],
    gap: impl Fn(usize) -> f64,
    choices: &mut Choices,
    output: &mut Vec<Range<usize>>,
) {
    let total = width(range.clone());
    if total <= max_width || range.len() == 1 {
        output.push(range);
        return;
    }
    let count = range.len();
    let bounds = &mut choices.ends;
    bounds.clear();
    let mut line_start = range.start;
    for index in range.clone() {
        if index > line_start && width(line_start..index + 1) > max_width {
            bounds.push(0..index - range.start + 1);
            line_start = index;
        }
    }
    if bounds.is_empty() {
        output.push(range);
        return;
    }
    bounds.push(0..count + 1);
    let line_count = bounds.len();
    let mut first = count;
    for (index, bound) in bounds.iter_mut().enumerate().rev() {
        if choices.ordered {
            bound.start = first.max(index + 1);
            let end = range.start + first;
            first = first.saturating_sub(1);
            while first > 0 && width(range.start + first - 1..end) <= max_width {
                first -= 1;
            }
        } else {
            *bound = index + 1..count + 1;
        }
    }
    let target = total / line_count as f64;
    let columns = count + 1;
    let best = &mut choices.best;
    best.resize((line_count + 1) * columns, None);
    best.fill(None);
    best[0] = Some(Choice { cost: 0.0, from: 0 });

    for (index, bound) in bounds.iter().enumerate() {
        let line = index + 1;
        for end in bound.clone() {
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
    use super::{CaptionWord, Mark, last_mark, line_phrases};

    #[test]
    fn tied_breaks_overwide_words_and_decreasing_offsets() {
        let word = CaptionWord {
            text: "a",
            start: 0.0,
            end: 0.125,
        };
        let breaks = |widths: &[f64]| {
            line_phrases(&vec![word; widths.len()], widths, 1.0, 21.0)
                .into_iter()
                .map(|line| line.words)
                .collect::<Vec<_>>()
        };
        assert_eq!(breaks(&[10.0; 5]), [0..2, 2..4, 4..5]);
        assert_eq!(
            breaks(&[10.0, 10.0, 32.0, 10.0, 10.0, 10.0, 10.0]),
            [0..2, 2..3, 3..5, 5..7]
        );
        assert_eq!(
            breaks(&[11.0, -2.0, 10.0, 16.0, 3.0, 5.0]),
            [0..3, 3..4, 4..6]
        );
    }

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

    fn phrases(text: &str) -> Vec<std::ops::Range<usize>> {
        let words: Vec<_> = text
            .split_whitespace()
            .enumerate()
            .map(|(i, text)| CaptionWord {
                text,
                start: i as f64 * 0.4,
                end: i as f64 * 0.4 + 0.35,
            })
            .collect();
        line_phrases(&words, &vec![45.0; words.len()], 5.0, 600.0)
            .into_iter()
            .map(|line| line.words)
            .collect()
    }

    fn assert_two_sentences(texts: [&str; 6]) {
        let words: Vec<_> = (0..texts.len())
            .map(|i| CaptionWord {
                text: texts[i],
                start: i as f64 * 0.3,
                end: i as f64 * 0.3 + 0.2,
            })
            .collect();
        let lines = line_phrases(&words, &[1.0; 6], 0.1, 10.0);
        let ranges: Vec<_> = lines.into_iter().map(|line| line.words).collect();
        assert_eq!(ranges, [0..3, 3..6], "{texts:?}");
    }

    #[test]
    fn a_sentence_can_end_inside_localized_quotes() {
        for (first, last) in [
            ("„Ich", "da!“"),
            ("‚Ich", "da!‘"),
            ("»Ich", "da!«"),
            ("›Ich", "da!‹"),
            ("(„Ich", "da!“)"),
            ("‹Ich", "da!›"),
        ] {
            assert_two_sentences([first, "bin", last, "Wir", "gehen", "jetzt."]);
        }
        for word in ["はい｡｣", "好。〗", "好。〙", "好。﹂", "好。﹄"] {
            assert!(last_mark(word) == Mark::Sentence, "{word}");
        }
    }

    #[test]
    fn double_question_and_exclamation_marks_split_captions() {
        for last in [
            "now‼",
            "now⁇",
            "now⁈",
            "now⁉",
            "now‼️",
            "now⁉️»",
            "now‼\u{fe0e}",
        ] {
            assert_two_sentences(["Are", "you", last, "Yes,", "I", "am."]);
        }
        assert!(last_mark("now.\u{fe0f}") == Mark::None);
        assert!(last_mark("now\u{0600}‼️") == Mark::None);
    }

    #[test]
    fn the_stops_of_other_scripts_end_a_phrase() {
        for word in [
            "है।",
            "गया॥",
            "է։",
            "ነው።",
            "ነው፧",
            "ទេ៕",
            "ཡིན།",
            "です．",
            "「はい｡」",
        ] {
            assert!(last_mark(word) == Mark::Sentence, "{word}");
        }
        for word in ["好，", "好；", "好：", "はい､", "ነው፣"] {
            assert!(last_mark(word) == Mark::Clause, "{word}");
        }
        let texts = ["आप", "ठीक", "हैं।", "मैं", "भी", "अच्छा"];
        let words: Vec<_> = (0..texts.len())
            .map(|i| CaptionWord {
                text: texts[i],
                start: i as f64 * 0.3,
                end: i as f64 * 0.3 + 0.2,
            })
            .collect();
        let lines: Vec<_> = line_phrases(&words, &[1.0; 6], 0.1, 4.5)
            .iter()
            .map(|line| line.words.clone())
            .collect();
        assert_eq!(lines, [0..3, 3..6]);
    }

    #[test]
    fn a_title_stays_with_the_name() {
        assert_eq!(phrases("I spoke to Dr. Smith last night."), [0..7]);
        assert_eq!(phrases("He saw the Dr. Then he left."), [0..4, 4..7]);
    }

    #[test]
    fn dotted_initials_before_a_small_letter_do_not_end_a_sentence() {
        assert_eq!(phrases("I live in the U.S. state of Maine."), [0..8]);
        assert_eq!(
            phrases("I live in the U.S. My sister does not."),
            [0..5, 5..9]
        );
        assert_eq!(phrases("Das gilt z. B. wenn es regnet."), [0..7]);
        assert_eq!(phrases("Это так, т. е. они правы."), [0..6]);
    }

    #[test]
    fn consecutive_initials_stay_with_the_surname() {
        assert_eq!(phrases("I read J. R. R. Tolkien last night."), [0..8]);
        assert_eq!(phrases("We discussed J. K. Rowling in class."), [0..7]);
        assert_eq!(phrases("Our choice was A. Then we voted."), [0..4, 4..7]);
        assert_eq!(phrases("We visited the U.S. Then we left."), [0..4, 4..7]);
    }

    #[test]
    fn a_spanish_title_stays_with_the_name() {
        assert_eq!(phrases("Hablamos con el Sr. García Márquez ayer."), [0..7]);
        assert_eq!(phrases("Nos recibió la Dra. María Neira ayer."), [0..7]);
        assert_eq!(phrases("Hablamos con la Sra. López esta mañana."), [0..7]);
        assert_eq!(phrases("Nos recibió la Srta. López esta mañana."), [0..7]);
        assert_eq!(phrases("I met John Smith Sr. Then we left."), [0..5, 5..8]);
    }

    #[test]
    fn a_common_abbreviation_does_not_end_a_sentence() {
        assert_eq!(phrases("It takes approx. five minutes to get there."), [0..8]);
        assert_eq!(phrases("We saw Arsenal vs. Chelsea last night."), [0..7]);
        assert_eq!(phrases("Wir kommen heute bzw. Montag nach Wien."), [0..7]);
        assert_eq!(phrases("Das sind ca. 50 Leute im Saal."), [0..7]);
        assert_eq!(phrases("We bought apples, pears, etc. and left."), [0..7]);
        assert_eq!(phrases("She is the No. 1 player here."), [0..7]);
        assert_eq!(phrases("We bought apples, pears, etc. Then we left."), [0..5, 5..8]);
        assert_eq!(phrases("He just said No. Then he left."), [0..4, 4..7]);
    }

    #[test]
    fn a_german_day_number_stays_with_its_month() {
        assert_eq!(phrases("Wir treffen uns am 3. Oktober in Berlin."), [0..8]);
        assert_eq!(phrases("Wir kommen am 31. März nach Berlin."), [0..7]);
        assert_eq!(phrases("Wir kommen am 1. Mai nach Berlin."), [0..7]);
        assert_eq!(phrases("Wir kommen am 29. Februar, gegen Mittag."), [0..7]);
        assert_eq!(phrases("Das war Nummer 30. Februar und März folgen."), [0..4, 4..8]);
        assert_eq!(phrases("Das war Nummer 32. Mai und Juni folgen."), [0..4, 4..8]);
        assert_eq!(phrases("Das war Nummer 3. Danach kam Nummer vier."), [0..4, 4..8]);
    }

    #[test]
    fn austrian_months_and_abbreviations_stay_with_the_german_day_number() {
        for month in ["Jänner", "Feber", "Jän.", "Jan.", "Feb.", "Mär.", "Apr.", "Jun.", "Jul.", "Aug.", "Sep.", "Sept.", "Okt.", "Nov.", "Dez.", "Jänner,"] {
            let text = format!("Wir kommen alle am 3. {month} nach Wien zurück.");
            assert_eq!(phrases(&text), [0..9], "{text}");
        }
        assert_eq!(phrases("Wir kommen alle am 3. Okt. Danach gehen wir heim."), [0..6, 6..10]);
        assert_eq!(phrases("Das war doch Nummer 32. Jänner und Feber folgen."), [0..5, 5..9]);
        assert_eq!(phrases("Das war doch Nummer 3. Jan sagte es uns."), [0..5, 5..9]);
        assert_eq!(phrases("Das war doch Nummer 3. Januarius sagte er."), [0..5, 5..8]);
    }

    #[test]
    fn a_day_number_before_a_lower_case_word_stays_with_it() {
        assert_eq!(phrases("Wir sind vom 3. bis 5. Oktober bei euch."), [0..9]);
        assert_eq!(phrases("Wir sind am 3. und 4. Oktober bei euch."), [0..9]);
        assert_eq!(phrases("Jeg kommer alltid hjem den 3. oktober med bussen."), [0..9]);
        assert_eq!(phrases("Přijedu domů vždy 3. října s vlakem."), [0..7]);
        assert_eq!(phrases("Tulen kotiin aina 3. lokakuuta junalla."), [0..6]);
        assert_eq!(phrases("Das war doch Nummer 32. und dann kam es anders."), [0..5, 5..10]);
        assert_eq!(phrases("Das war doch Nummer 3. Danach kam es anders."), [0..5, 5..9]);
        assert_eq!(phrases("Das war doch Nummer 0. und dann kam es anders."), [0..5, 5..10]);
    }

    #[test]
    fn the_greek_question_mark_ends_a_sentence() {
        for mark in [";", "\u{37e}"] {
            let text = format!("Πώς είσαι σήμερα{mark} Είμαι πολύ καλά.");
            assert_eq!(phrases(&text), [0..3, 3..6]);
        }
        assert_eq!(phrases("We waited all day; nobody came."), [0..6]);
    }

    #[test]
    fn a_pause_of_700_ms_does_not_split_at_any_time() {
        for (pause, split) in [(699, false), (700, false), (701, true)] {
            for offset in [0, 100, 1000, 10000, 30000] {
                let words: Vec<_> = "We should take the next train"
                    .split_whitespace()
                    .enumerate()
                    .map(|(i, text)| {
                        let at = offset + i as i32 * 300 + if i >= 3 { pause } else { 0 };
                        CaptionWord {
                            text,
                            start: f64::from(at) / 1000.0,
                            end: f64::from(at + 300) / 1000.0,
                        }
                    })
                    .collect();
                let lines = line_phrases(&words, &[40.0; 6], 5.0, 600.0);
                assert_eq!(lines.len() == 2, split, "{pause} ms at {offset} ms");
            }
        }
    }
}
