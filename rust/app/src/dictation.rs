use crate::speech_routing::{counted, push_u64, read_f64, read_str, read_u8, read_u64};
use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use telegram_source_diff::dictation_changes;
use telegram_speech_routing::{Schedule, Standing, enhanceable, insertion, joined, moved_selection};

pub fn open(input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || input.is_empty().then(Mutex::<Schedule>::default))
}

fn inserted(input: &mut &[u8]) -> Option<Vec<u8>> {
    let (before, transcript, consumed) = (read_str(input)?, read_str(input)?, read_str(input)?);
    counted(&insertion(before, transcript, consumed, read_str(input)?))
}

fn read_place(input: &mut &[u8]) -> Option<usize> {
    usize::try_from(read_u64(input)?).ok()
}

/// The selection after a part of the text was replaced, and the ranges of the new part that differ from the old one.
fn changes(input: &mut &[u8]) -> Option<Vec<u8>> {
    let (old, new, start) = (read_str(input)?, read_str(input)?, read_place(input)?);
    let end = start.checked_add(old.encode_utf16().count())?;
    let selection = read_place(input)?..read_place(input)?;
    let moved = moved_selection(selection, start..end, new.encode_utf16().count());
    let changes = dictation_changes(old, new).into_iter().map(|change| start + change.start..start + change.end);
    let mut out = Vec::new();
    for range in std::iter::once(moved).chain(changes) {
        push_u64(&mut out, range.start as u64);
        push_u64(&mut out, range.end as u64);
    }
    Some(out)
}

fn read_confidence(input: &mut &[u8]) -> Option<Option<f64>> {
    let confidence = read_f64(input)?;
    Some((!confidence.is_nan()).then_some(confidence))
}

/// A recognizer's standing after it heard more, and its score.
fn standing(input: &mut &[u8]) -> Option<Vec<u8>> {
    let mut standing =
        Standing { kept: read_f64(input)?, samples: read_f64(input)?, confidence: read_confidence(input)? };
    let heard = read_confidence(input)?;
    let is_first = read_u8(input)? != 0;
    standing.hear(read_str(input)?, read_str(input)?, heard);
    let confidence = standing.confidence.unwrap_or(f64::NAN);
    let numbers = [standing.kept, standing.samples, confidence, standing.score(is_first)];
    Some(numbers.into_iter().flat_map(f64::to_le_bytes).collect())
}

fn scheduled(input: &mut &[u8]) -> Option<Vec<u8>> {
    let schedule = find::<Mutex<Schedule>>(read_u64(input)?)?;
    let mut schedule = schedule.lock().ok()?;
    let mut out = Vec::new();
    match read_u8(input)? {
        0 => {
            let (samples, []) = std::mem::take(input).as_chunks() else { return None };
            schedule.hear(samples.iter().map(|sample| f32::from_le_bytes(*sample)));
        }
        1 => out.extend(schedule.wanted(read_u64(input)?).map(u64::to_le_bytes).into_iter().flatten()),
        2 => schedule.inspected(read_u64(input)?, read_u64(input)?),
        _ => return None,
    }
    Some(out)
}

pub fn run(operation: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let out = match operation {
            14 => inserted(&mut input),
            15 => counted(&joined(read_str(&mut input)?, read_str(&mut input)?)),
            16 => counted(enhanceable(read_str(&mut input)?)?),
            17 => changes(&mut input),
            18 => standing(&mut input),
            19 => scheduled(&mut input),
            _ => None,
        };
        out.filter(|_| input.is_empty())
    })
}

#[cfg(test)]
mod tests {
    use crate::speech_models::tests::{text, told, told_whole};
    use crate::speech_routing::open_routing;
    use loom_bridge::loom_bridge_free;

    fn numbers(numbers: &[u64]) -> Vec<u8> {
        numbers.iter().flat_map(|number| number.to_le_bytes()).collect()
    }

    #[test]
    fn a_transcript_is_put_into_the_text() {
        let speech = [text("i"), text("hello how are"), text("hello"), text("x")].concat();
        assert_eq!(told_whole(14, &speech), text(" how are "));
        assert_eq!(told_whole(15, &[text("Hello"), text("you")].concat()), text("Hello you"));
        assert_eq!(told_whole(16, &text(" hello there ")), text("hello there"));
        assert_eq!(told(16, &text("hello")), None);

        let replaced = [text("👍 hello"), text("👍 Hello!"), numbers(&[4, 12, 13])].concat();
        assert_eq!(told_whole(17, &replaced), numbers(&[13, 14, 7, 8, 12, 13]));
    }

    #[test]
    fn a_recognizer_stands_by_what_it_heard() {
        let none = f64::NAN;
        let hear = |standing: [f64; 3], heard: f64, is_first: u8, previous: &str, current: &str| {
            let numbers = [standing[0], standing[1], standing[2], heard].map(f64::to_le_bytes).concat();
            let answer = told_whole(18, &[&numbers[..], &[is_first], &text(previous), &text(current)].concat());
            let (numbers, []) = answer.as_chunks() else { panic!("not numbers: {answer:?}") };
            numbers.iter().map(|number| f64::from_le_bytes(*number)).collect::<Vec<_>>()
        };
        let start = hear([0.0, 0.0, none], none, 1, "", "");
        assert!(start[2].is_nan() && [start[0], start[1], start[3]] == [0.0, 0.0, 0.54]);
        assert_eq!(hear([0.0, 0.0, none], 0.5, 0, "one two", "one too"), [1.0, 1.0, 0.5, 0.75]);
        assert_eq!(hear([1.0, 1.0, 0.5], none, 0, "one two", "on two"), [1.0, 2.0, 0.5, 0.5]);
    }

    #[test]
    fn the_language_is_asked_after_enough_speech_and_after_a_pause() {
        assert_eq!(open_routing(3, &[0]).id, 0);
        let schedule = open_routing(3, &[]).id;
        let tell = |event: u8, rest: &[u8]| told(19, &[&schedule.to_le_bytes()[..], &[event], rest].concat());
        let sound = |loudness: f32, count: usize| loudness.to_le_bytes().repeat(count);

        let speech = [sound(0.0, 960), sound(0.5, 3_840)].concat().repeat(3);
        assert_eq!(tell(0, &speech), Some(vec![]));
        assert_eq!(tell(1, &numbers(&[15_999])), Some(vec![]));
        assert_eq!(tell(1, &numbers(&[16_000])), Some(numbers(&[16_000])));
        assert_eq!(tell(2, &numbers(&[16_000, 16_000])), Some(vec![]));
        assert_eq!(tell(1, &numbers(&[31_999])), Some(vec![]));
        assert_eq!(tell(1, &numbers(&[32_000])), Some(numbers(&[32_000])));

        assert_eq!(tell(0, &sound(0.0, 480 * 10 - 1)), Some(vec![]));
        assert_eq!(tell(1, &numbers(&[0])), Some(vec![]));
        assert_eq!(tell(0, &sound(0.0, 1)), Some(vec![]));
        assert_eq!(tell(1, &numbers(&[0])), Some(numbers(&[8_000])));
        assert_eq!(tell(1, &numbers(&[0])), Some(vec![]));

        assert_eq!(tell(0, &[0; 6]), None);
        assert_eq!(tell(1, &[0; 7]), None);
        assert_eq!(tell(2, &[0; 15]), None);
        assert_eq!(tell(3, &[]), None);
        loom_bridge_free(schedule);
        assert_eq!(tell(1, &numbers(&[0])), None);
    }
}
