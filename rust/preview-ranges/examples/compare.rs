use std::fmt::Write;
use std::ops::Range;
use telegram_preview_ranges::{PreviewEdits, offsets, pieces};

pub fn answer(line: &str) -> String {
    let mut words = line.split_ascii_whitespace();
    let mut next = || words.next().expect("a word");
    let number = |word: &str| word.parse::<i64>().expect("a number");
    let text = |word: &str| {
        let units: Vec<u16> = word.as_bytes()[1..]
            .chunks(4)
            .map(|part| u16::from_str_radix(std::str::from_utf8(part).expect("hex"), 16).expect("a unit"))
            .collect();
        String::from_utf16(&units).expect("valid text")
    };
    let hex = |text: &str| text.encode_utf16().map(|unit| format!("{unit:04x}")).collect::<String>();
    let show = |ranges: &[Range<i64>]| {
        ranges.iter().map(|range| format!(" {}-{}", range.start, range.end)).collect::<String>()
    };
    let kind = next();
    let source = text(next());
    let count = number(next());
    let list: Vec<(Range<i64>, String)> = (0..count)
        .map(|_| {
            let range = offsets(number(next()), number(next()));
            (range, text(next()))
        })
        .collect();
    let marks: Vec<Range<i64>> = (0..number(next())).map(|_| offsets(number(next()), number(next()))).collect();
    let (edits, result) = if kind == "r" {
        let mut result = source.clone();
        let ranges: Vec<Range<i64>> = list.iter().map(|(range, _)| range.clone()).collect();
        (PreviewEdits::remove(&ranges, &mut result), hex(&result))
    } else {
        let mut units: Vec<u16> = source.encode_utf16().collect();
        let borrowed: Vec<(Range<i64>, &str)> =
            list.iter().map(|(range, text)| (range.clone(), text.as_str())).collect();
        let edits = PreviewEdits::new(&borrowed, &mut units);
        (edits, units.iter().map(|unit| format!("{unit:04x}")).collect())
    };
    let mut out = format!("t{result}");
    for mark in &marks {
        let cuts: Vec<Range<i64>> = list.iter().map(|(range, _)| range.clone()).collect();
        write!(out, " |{}", show(&pieces(mark.clone(), &cuts))).expect("written");
    }
    let Some(edits) = edits else { return out + " none" };
    write!(out, " :{} i{:?}", show(edits.ranges()), edits.indices()).expect("written");
    for range in edits.ranges() {
        write!(out, " o{}", hex(&edits.original(range.clone()).expect("inside the source"))).expect("written");
    }
    for mark in marks {
        let moved = edits.remap(mark.clone()).map_or_else(|| "nil".to_string(), |range| show(&[range]));
        write!(out, " [{moved};{}]", show(&edits.remaining(mark))).expect("written");
    }
    out
}

#[allow(dead_code)]
fn main() {
    let text = std::io::read_to_string(std::io::stdin()).expect("lines");
    for line in text.lines() {
        println!("{}", answer(line));
    }
}
