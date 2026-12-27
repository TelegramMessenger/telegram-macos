use std::fmt::Write as _;
use telegram_chunk_playback::{Part, Selection, for_seek, order, playable_buffer, playback_parts, should_buffer};

fn number(word: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(word, 16).expect("bits"))
}

fn option(word: &str) -> Option<f64> {
    (word != "-").then(|| number(word))
}

fn bits(value: f64) -> String {
    let value = if value.is_nan() { f64::NAN.to_bits() } else { value.to_bits() };
    format!("{value:016x}")
}

fn write_selection(out: &mut String, value: &Selection) {
    let playing = u8::from(value.is_playing);
    let _ = write!(out, " {playing} {} {} {}", bits(value.valid_from), bits(value.valid_until), value.parts.len());
    let _ = write!(out, " {}", value.end.map_or("-".to_string(), bits));
    for part in &value.parts {
        let clipped = part.clipped_start.map_or("-".to_string(), bits);
        let _ = write!(out, " {},{clipped}", part.index);
    }
}

fn answer(line: &str, out: &mut String) {
    let mut words = line.split(' ');
    let mut next = || words.next().expect("word");
    let playing = next() == "1";
    let first = number(next());
    let second = number(next());
    let target = number(next());
    let duration = number(next());
    let minimum = number(next());
    let started = next() == "1";
    let not_before = option(next());
    let now = number(next());
    let mut list = || {
        let count: usize = next().parse().expect("count");
        (0..count)
            .map(|_| {
                let mut fields = next().split(',');
                let mut field = || fields.next().expect("field");
                Part { start: number(field()), clipped_start: option(field()), end: number(field()) }
            })
            .collect::<Vec<Part>>()
    };
    let parts = list();
    let later = list();
    match order(&parts) {
        None => out.push_str("refused"),
        Some(order) => {
            let _ = write!(out, "{}", order.len());
            for index in order {
                let _ = write!(out, " {index}");
            }
        }
    }
    let one = playback_parts(&parts, first, playing, None);
    write_selection(out, &one);
    let two = playback_parts(&later, second, playing, Some(&one));
    write_selection(out, &two);
    write_selection(out, &for_seek(two, target, duration));
    let buffer = playable_buffer(&later, second);
    let end = buffer.end.map_or("-".to_string(), bits);
    let wait = should_buffer(buffer.duration, minimum, started, not_before, || now);
    let _ = write!(out, " {} {end} {}", bits(buffer.duration), u8::from(wait));
    out.push('\n');
}

#[test]
fn answers_as_swift_recorded_them() {
    let mut count = 0;
    for row in include_str!("swift.txt").lines() {
        let (line, expected) = row.split_once('|').unwrap();
        let mut out = String::new();
        answer(line, &mut out);
        assert_eq!(out.trim_end(), expected, "{line}");
        count += 1;
    }
    assert!(count > 100, "{count}");
}

#[test]
fn expired_blocks_keep_indices_and_overlapping_parts() {
    let expired = Part { start: 0.0, end: 32.0, clipped_start: None };
    for index in [15, 16, 17, 31, 32, 33] {
        let mut parts = [expired; 64];
        parts[0].end = f64::NAN;
        parts[index].end = 35.0;
        parts[63] = Part { start: 34.0, end: 37.0, clipped_start: None };
        let selection = playback_parts(&parts, 32.5, true, None);
        assert_eq!(selection.parts.len(), 2);
        assert_eq!(selection.parts[0].index, index);
        assert_eq!(selection.parts[1].index, 63);
        assert_eq!(selection.parts[1].clipped_start, Some(35.0));
        assert_eq!(selection.valid_until, 34.5);
        let buffer = playable_buffer(&parts, 32.5);
        assert_eq!(buffer.duration, 4.5);
        assert_eq!(buffer.end, Some(37.0));
    }
}

#[test]
fn a_part_expires_exactly_half_a_second_after_its_end() {
    let parts = [Part { start: 0.0, end: 1.0, clipped_start: None }; 32];
    let earlier = 1.5_f64.next_down();
    assert_eq!(playback_parts(&parts, earlier, false, None).parts[0].index, 0);
    assert_eq!(playable_buffer(&parts, earlier).end, Some(1.0));
    assert!(playback_parts(&parts, 1.5, false, None).parts.is_empty());
    assert_eq!(playable_buffer(&parts, 1.5).end, None);
}
