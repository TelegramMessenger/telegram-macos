#![forbid(unsafe_code)]

use std::hint::black_box;
use std::time::Instant;
use telegram_reveal_plan::*;
use telegram_text_reveal::{Content, Line};

fn main() {
    for (n, steps, group, rounds) in [(3, 6, 0, 5000), (24, 24, 0, 500), (48, 24, 4, 300), (160, 60, 8, 50)] {
        let line = [Line {
            left: 0.,
            bottom: 18.,
            visual_right: 320.,
            content: Content::Unmeasured { length: 40, width: 320. },
        }];
        let items: Vec<_> = (0..n)
            .map(|i| Item {
                start: i * 320,
                end: i * 320 + 320,
                frame: Rect { x: 2., y: (i * 20) as f64, width: 320., height: 18. },
                kind: Kind::Text(&line),
            })
            .collect();
        let pieces: Vec<_> = (0..n).map(Piece::Text).collect();
        let amount = if group == 0 { n } else { group };
        let samples: Vec<_> = (0..steps)
            .map(|i| Sample { time: i as f64 / 20., count: amount * 320 - 310 + i * 310 / (steps - 1) })
            .collect();
        let finished = [Sample { time: 0., count: amount * 320 }];
        let segments: Vec<_> = (1..=n / amount)
            .map(|i| Segment {
                end: i * amount,
                no_animate: false,
                samples: if i * amount == n { &samples } else { &finished },
            })
            .collect();
        let run = || {
            let Decision::Show(p) = plan(
                black_box(&items),
                (340., (n * 20 + 5) as f64),
                if group == 0 { Streams::Main(black_box(&samples)) } else { Streams::Draft(black_box(&segments)) },
                black_box(&pieces),
            )
            .unwrap() else {
                unreachable!()
            };
            p
        };
        let result = run();
        assert_eq!(result.kept.len(), n);
        assert_eq!(result.animations.len(), 1);
        assert_eq!(result.delay, Some(samples.last().unwrap().time));
        let start = Instant::now();
        let mut sum = 0;
        for _ in 0..rounds {
            let p = black_box(run());
            sum += p.kept.len() + p.animations[0].frames.len();
        }
        println!("rust 0 {n} {} {}", start.elapsed().as_secs_f64() * 1000. / rounds as f64, sum / rounds);
    }
}
