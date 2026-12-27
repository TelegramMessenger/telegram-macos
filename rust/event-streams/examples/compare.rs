use std::hint::black_box;
use std::io::{BufRead, Write};
use std::time::Instant;
use telegram_event_streams::*;

#[path = "../tests/common/mod.rs"]
mod common;

struct Open;

impl Host for Open {
    fn hides(&self, _: Peer) -> bool {
        false
    }

    fn hides_payload(&self) -> bool {
        false
    }

    fn payload_size(&self, limit: usize) -> Option<usize> {
        Some(400).filter(|size| *size <= limit)
    }

    fn contains(&self, _: &str, _: &str) -> bool {
        true
    }
}

fn speed(streams: usize) {
    let limits = Limits::new(streams, 1_000_000, 1_000_000, 1e6, 0.1, 65536).expect("limits");
    let mut bus: Bus<common::Window> = Bus::new(false);
    for index in 0..streams {
        let filter = Filter { selection: Selection::Incoming, min_length: 3, ..Filter::default() };
        bus.subscribe(&format!("plugin{index}"), Kind::NewMessage, filter, limits, 0.0, &Open);
    }
    let peer = Some(Peer { namespace: 0, id: 7 });
    let event = Event { peer, text: Some("A message for the plugins"), ..Event::new(Kind::NewMessage) };
    let mut times: Vec<f64> = (0..15)
        .map(|round| {
            let start = Instant::now();
            for step in 0..2000 {
                let now = f64::from(round) * 1000.0 + f64::from(step) * 0.5;
                let publication = bus.publish(black_box(&event), None, now, &Open);
                for stream in publication.ready {
                    black_box(bus.deliver(stream, publication.revision));
                }
            }
            start.elapsed().as_secs_f64() * 1e6 / 2000.0
        })
        .collect();
    times.sort_by(f64::total_cmp);
    println!("{streams} streams {:.3}", times[7]);
}

fn main() {
    if std::env::args().len() > 1 {
        return [1, 12, 120].into_iter().for_each(speed);
    }
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        writeln!(out, "{}", common::answer(&line.expect("line"))).expect("output");
    }
}
