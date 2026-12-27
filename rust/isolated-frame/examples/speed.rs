use std::hint::black_box;
use std::time::Instant;
use telegram_isolated_frame::{Decoder, Frame, Header, Kind};

fn main() {
    let header = Header { kind: Kind::Reply, generation: 1, request_id: 2, operation: 3, detail: 0, payload_bytes: 0 };
    for (name, size) in [("100 bytes", 100), ("64 KB", 65_536), ("8 MB", 8 << 20)] {
        let calls = (20_000_000 / (size + 2000)).max(4);
        let payload = vec![7_u8; size];
        let mut best = [f64::MAX; 2];
        for _ in 0..9 {
            let start = Instant::now();
            for _ in 0..calls {
                black_box(Frame::<()>::new(header, black_box(&payload).clone()).encoded());
            }
            best[0] = best[0].min(start.elapsed().as_secs_f64() * 1e6 / calls as f64);
            let bytes = Frame::<()>::new(header, payload.clone()).encoded().expect("short");
            let start = Instant::now();
            for _ in 0..calls {
                let mut decoder = Decoder::<()>::new();
                for part in black_box(&bytes).chunks(65_536) {
                    decoder.append(part.to_vec());
                }
                black_box(decoder.next_frame(|_| Ok::<(), ()>(())).ok().flatten());
            }
            best[1] = best[1].min(start.elapsed().as_secs_f64() * 1e6 / calls as f64);
        }
        println!("{name} | rust encode {:.2} us | rust decode {:.2} us", best[0], best[1]);
    }
}
