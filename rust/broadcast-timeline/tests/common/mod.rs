//! One line of words is one case; compare.py's Swift program reads the same lines and prints the same answers.
use std::str::SplitWhitespace;
use telegram_broadcast_timeline::{
    Entry, Event, Format, Listener, Stream, edge_ms, live_sync_position_ms, part_timestamp, target_latency_ms,
};

fn word<'a>(words: &mut SplitWhitespace<'a>) -> &'a str {
    words.next().expect("a word")
}

fn int(words: &mut SplitWhitespace) -> i64 {
    word(words).parse().expect("a number")
}

fn float(words: &mut SplitWhitespace) -> f64 {
    f64::from_bits(u64::from_str_radix(word(words), 16).expect("bits"))
}

fn bits(value: f64) -> String {
    if value.is_nan() { "nan".to_owned() } else { format!("{:x}", value.to_bits()) }
}

fn optional(value: Option<i64>) -> String {
    value.map_or("-".to_owned(), |value| value.to_string())
}

fn event(event: &Event) -> String {
    match *event {
        Event::Play { timestamp_ms, host_time, offset_ms, announced } => {
            format!("play,{timestamp_ms},{},{offset_ms},{announced}", bits(host_time))
        }
        Event::Announce { timestamp_ms, host_time } => format!("announce,{timestamp_ms},{}", bits(host_time)),
        Event::Stall { host_time } => format!("stall,{}", bits(host_time)),
    }
}

pub fn answer(line: &str) -> String {
    let words = &mut line.split_whitespace();
    let mut out: Vec<String> = Vec::new();
    match word(words) {
        "T" => {
            let mut listener = Listener::new(int(words), int(words));
            listener.first_offset_ms = int(words);
            for _ in 0..int(words) {
                match word(words) {
                    "append" => listener.append(Entry {
                        timestamp_ms: int(words),
                        audio_duration_ms: (int(words) == 1).then(|| int(words)),
                        has_video: int(words) == 1,
                        ready_time: float(words),
                    }),
                    "advance" => out.extend(listener.advance(float(words)).iter().map(event)),
                    "remove" => out.push(format!("{:?}", listener.remove_all())),
                    _ => {
                        let now = float(words);
                        out.push(listener.buffered_ahead_ms(now).to_string());
                        out.push(optional(listener.position_ms(now)));
                        out.push(listener.next_wake_time().map_or("-".to_owned(), bits));
                    }
                }
                out.push(listener.queued().count().to_string());
            }
        }
        "L" => {
            let format = if int(words) == 1 { Format::Unified } else { Format::Listener };
            let edge = edge_ms(format, int(words));
            let (count, stalls, increase) = (float(words), int(words), float(words));
            let latency = target_latency_ms(count, stalls, increase);
            out.push(format!("{edge} {latency} {}", live_sync_position_ms(edge, latency, int(words))));
            out.push(part_timestamp(int(words)).to_string());
        }
        _ => {
            let mut stream = Stream::default();
            for _ in 0..int(words) {
                let timestamp = int(words);
                let duration = (int(words) == 1).then(|| float(words));
                out.push(bits(stream.offset(timestamp, duration)));
            }
        }
    }
    out.join(" ")
}
