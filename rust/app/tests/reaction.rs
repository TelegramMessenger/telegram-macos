#![forbid(unsafe_code)]

use loom_compiler::json;
use telegram_particles::reaction::{COPIES, FRAME_COUNT, FRAME_RATE, sample};

#[test]
fn keyframes_match_the_ios_pattern() {
    let path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../submodules/telegram-ios/submodules/TelegramUI/Resources/Animations/generic_reaction_inline_pattern.json"
    );
    if !std::path::Path::new(path).exists() {
        eprintln!("Skipping iOS keyframes because the pattern is unavailable at {path}");
        return;
    }
    let pattern = json::parse(&std::fs::read_to_string(path).unwrap()).unwrap();
    let layers = pattern.as_record().unwrap().get("layers").unwrap().as_list().unwrap();
    let mut copies: Vec<_> = layers
        .iter()
        .filter_map(|layer| {
            let layer = layer.as_record()?;
            let name = layer.get("nm")?.as_str()?;
            name.starts_with("placeholder_").then_some((name, layer))
        })
        .collect();
    copies.sort_by_key(|&(name, _)| name);
    assert_eq!(copies.len(), COPIES);
    for (copy, (name, layer)) in copies.into_iter().enumerate() {
        let start = layer.get("ip").unwrap().as_double().unwrap();
        let end = layer.get("op").unwrap().as_double().unwrap();
        let transform = layer.get("ks").unwrap().as_record().unwrap();
        for property in ["p", "s", "o"] {
            let track = transform.get(property).unwrap().as_record().unwrap();
            for key in track.get("k").unwrap().as_list().unwrap() {
                let key = key.as_record().unwrap();
                let time = key.get("t").unwrap().as_double().unwrap();
                let values = key.get("s").unwrap().as_list().unwrap();
                let value = |index: usize| values[index].as_double().unwrap();
                let frame = sample(copy, time).unwrap();
                let check = |actual: f64, expected: f64| {
                    assert!((actual - expected).abs() <= 1e-6, "{name} {property} at {time}: {actual} vs {expected}");
                };
                match property {
                    "p" => {
                        check(frame.position[0], value(0) * 0.99);
                        check(frame.position[1], -value(1) * 0.99);
                    }
                    "s" => {
                        check(frame.scale[0], value(0) / 100.0 * 0.99);
                        check(frame.scale[1], value(1) / 100.0 * 0.99);
                    }
                    "o" if (start..end).contains(&time) => check(frame.opacity, value(0) / 100.0),
                    _ => {}
                }
            }
        }
        assert_eq!(sample(copy, start - 0.01).unwrap().opacity, 0.0);
        assert_eq!(sample(copy, end).unwrap().opacity, 0.0);
    }
}

#[test]
fn copies_burst_up_then_fall_away() {
    assert_eq!((COPIES, FRAME_COUNT), (7, 91.0));
    let mut flipped = Vec::new();
    for copy in 0..COPIES {
        let at = |time| sample(copy, time).unwrap();
        let appear = (0..=80).map(|i| f64::from(i) / 4.0).find(|&t| at(t).opacity > 0.0).unwrap();
        let start = at(appear).position[1];
        let peak = (appear as i32..=30).map(|i| at(f64::from(i)).position[1]).reduce(f64::max).unwrap();
        assert!(peak > start + 50.0, "copy {copy}");
        assert!(at(FRAME_COUNT).position[1] < start - 200.0, "copy {copy}");
        assert_eq!(at(FRAME_COUNT).opacity, 0.0);
        assert!(at(12.0).opacity > 0.0);
        if at(20.0).scale[0] < 0.0 {
            flipped.push(copy);
        }
    }
    assert_eq!(flipped, [1, 3, 5]);
}

#[test]
fn motion_is_continuous_at_120_hz() {
    assert_eq!(FRAME_RATE, 60.0);
    let step = FRAME_RATE / 120.0;
    for copy in 0..COPIES {
        let mut previous = sample(copy, 0.0).unwrap();
        let mut steps = Vec::new();
        let mut scales = Vec::new();
        let mut time = step;
        while time <= FRAME_COUNT {
            let current = sample(copy, time).unwrap();
            let dx = current.position[0] - previous.position[0];
            let dy = current.position[1] - previous.position[1];
            steps.push(dx.hypot(dy));
            scales.push((current.scale[1] - previous.scale[1]).abs());
            previous = current;
            time += step;
        }
        for (values, margin) in [(&steps, 1.0), (&scales, 0.005)] {
            for (i, triple) in values.windows(3).enumerate() {
                assert!(triple[1] <= triple[0].max(triple[2]) * 2.0 + margin, "copy {copy} step {}", i + 1);
            }
        }
        assert!(steps.iter().all(|&distance| distance < 40.0), "copy {copy}");
    }
}
