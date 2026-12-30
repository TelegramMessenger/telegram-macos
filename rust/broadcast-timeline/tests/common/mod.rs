//! One line of words is one case; compare.py's Swift program reads the same lines and prints the same answers.
use std::collections::VecDeque;
use std::str::SplitWhitespace;
use telegram_broadcast_timeline::{
    Entry, Event, Format, Listener, Placed, edge_ms, live_sync_position_ms, part_timestamp, target_latency_ms,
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
            let mut queued = VecDeque::new();
            listener.first_offset_ms = int(words);
            for _ in 0..int(words) {
                match word(words) {
                    "append" => {
                        let timestamp_ms = int(words);
                        queued.push_back(timestamp_ms);
                        listener.append(Entry {
                            timestamp_ms,
                            audio_duration_ms: (int(words) == 1).then(|| int(words)),
                            has_video: int(words) == 1,
                            ready_time: float(words),
                        });
                    }
                    "advance" => {
                        let now = float(words);
                        while let Some(next) = listener.next_event(now) {
                            if let Event::Play { timestamp_ms, .. } = next {
                                assert_eq!(queued.pop_front(), Some(timestamp_ms));
                                assert_eq!(listener.playing(), Some(timestamp_ms));
                            }
                            out.push(event(&next));
                        }
                    }
                    "remove" => {
                        let held: Vec<i64> = listener.playing().into_iter().chain(queued.drain(..)).collect();
                        out.push(format!("{held:?}"));
                        listener.clear();
                    }
                    _ => {
                        let (now, head) = (float(words), listener.playhead());
                        let elapsed = ((now - head.start_time) * 1000.0).floor() as i64;
                        out.push((head.waiting_ms + (head.left_ms - elapsed).max(0)).to_string());
                        out.push(optional(head.position_ms.map(|start| start + elapsed.max(0).min(head.left_ms))));
                        out.push(listener.next_wake_time().map_or("-".to_owned(), bits));
                    }
                }
                out.push(queued.len().to_string());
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
            let mut last = Placed::default();
            for _ in 0..int(words) {
                let timestamp_ms = int(words);
                let audio_duration = (int(words) == 1).then(|| float(words));
                last = Placed { timestamp_ms, offset: last.next_offset(timestamp_ms), audio_duration };
                out.push(bits(last.offset));
            }
        }
    }
    out.join(" ")
}
