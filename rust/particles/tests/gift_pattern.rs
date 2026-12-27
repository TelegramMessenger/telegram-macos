use telegram_particles::gift_pattern::{
    Frame, MODEL_LAG, Moment, Motion, Placement, SYMBOL_LAG, StillItem, past_times, place, still,
};

type Change = fn(&mut Frame, f64);

fn motion(numbers: &[f64]) -> Motion {
    let moments = numbers.as_chunks::<4>().0;
    let moment = |[x, y, right, down]: [f64; 4]| Moment { path: [x, y], flow: [right, down] };
    Motion { now: moment(moments[0]), past: std::array::from_fn(|index| moment(moments[index + 1])) }
}

fn frame(numbers: &[f64]) -> Frame {
    assert_eq!(numbers.len(), 83);
    Frame {
        size: [numbers[0], numbers[1]],
        reveal_center: [numbers[2], numbers[3]],
        time: numbers[4],
        born_at: numbers[5],
        shown_at: (!numbers[6].is_nan()).then_some(numbers[6]),
        offset: [numbers[7], numbers[8]],
        tilt: [numbers[9], numbers[10]],
        symbols: motion(&numbers[11..47]),
        models: motion(&numbers[47..]),
    }
}

fn lines() -> impl Iterator<Item = (&'static str, Vec<&'static str>)> {
    include_str!("gift_pattern_swift.txt").lines().map(|line| {
        let mut words = line.split(' ');
        (words.next().unwrap(), words.collect())
    })
}

fn numbers(words: &[&str]) -> Vec<f64> {
    words.iter().map(|word| word.parse().unwrap()).collect()
}

fn frames() -> Vec<Frame> {
    lines().filter(|(name, _)| *name == "frame").map(|(_, words)| frame(&numbers(&words))).collect()
}

fn check(found: &[f64], expected: &[f64], line: &[&str]) {
    assert_eq!(found.len(), expected.len());
    for (found, expected) in found.iter().zip(expected) {
        assert!((found - expected).abs() < 1e-6, "{line:?}: {found} instead of {expected}");
    }
}

fn values(item: &StillItem) -> [f64; 6] {
    [item.point[0], item.point[1], item.side, item.degrees, item.hash, item.opacity]
}

#[test]
fn places_are_the_recorded_answers_of_swift() {
    let (mut placement, mut items, mut count) = (Placement::default(), Vec::new(), 0);
    for (name, words) in lines() {
        let expected = numbers(&words);
        match name {
            "frame" => placement = place(&frame(&expected)).unwrap(),
            "counts" => {
                let shining = placement.symbols.iter().filter(|symbol| symbol.shine.is_some()).count();
                let found = [placement.symbols.len(), placement.models.len(), shining];
                assert_eq!(found, [0, 1, 2].map(|i| expected[i] as usize));
            }
            "symbol" => {
                let found = placement.symbols[expected[0] as usize];
                let shine = found.shine.map_or(-1.0, f64::from);
                let [x, y] = found.point;
                assert_eq!(found.key, words[1].parse::<i64>().unwrap());
                check(&[x, y, found.scale, found.degrees, f64::from(found.opacity), shine], &expected[2..], &words);
            }
            "model" => {
                let found = placement.models[expected[0] as usize];
                let [x, y] = found.point;
                assert_eq!(found.key, words[1].parse::<i64>().unwrap());
                let found = [x, y, found.scale, found.degrees, f64::from(found.opacity), f64::from(found.group)];
                check(&found, &expected[2..], &words);
            }
            "still" => {
                let found = still([expected[0], expected[1]]).unwrap();
                items = found.models.into_iter().chain(found.symbols).collect();
                assert_eq!(items.len(), expected[2] as usize);
            }
            "item" => check(&values(&items[expected[0] as usize]), &expected[1..], &words),
            _ => panic!("{name}"),
        }
        count += 1;
    }
    assert_eq!(count, 54);
}

#[test]
fn a_frame_that_cannot_be_placed_is_refused() {
    let changes: [Change; 16] = [
        |frame, value| frame.size[0] = value,
        |frame, value| frame.size[1] = value,
        |frame, value| frame.reveal_center[0] = value,
        |frame, value| frame.reveal_center[1] = value,
        |frame, value| frame.time = value,
        |frame, value| frame.born_at = value,
        |frame, value| frame.shown_at = Some(value),
        |frame, value| frame.offset[0] = value,
        |frame, value| frame.offset[1] = value,
        |frame, value| frame.tilt[0] = value,
        |frame, value| frame.tilt[1] = value,
        |frame, value| frame.symbols.now.path[0] = value,
        |frame, value| frame.symbols.past[7].flow[1] = value,
        |frame, value| frame.models.now.flow[0] = value,
        |frame, value| frame.models.past[0].path[1] = value,
        |frame, value| frame.models.past[7].flow[1] = value,
    ];
    let usual = frames()[0];
    for change in changes {
        for value in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            let mut frame = usual;
            change(&mut frame, value);
            assert_eq!(place(&frame), None);
        }
    }
    for size in [[0.0, 740.0], [400.0, 0.0], [-1.0, 740.0], [400.0, -0.0], [1e300, 740.0], [400.0, 1e300], [1e5, 1e5]] {
        assert_eq!(place(&Frame { size, ..usual }), None);
    }
    for offset in [[1e300, 0.0], [0.0, 1e300], [-1e21, 0.0], [0.0, -1e21]] {
        assert_eq!(place(&Frame { offset, ..usual }), None);
    }
    for size in [[f64::NAN, 1.0], [1.0, f64::INFINITY], [1e6, 1e6], [f64::MAX, 1.0]] {
        assert_eq!(still(size), None);
    }
}

#[test]
fn huge_numbers_do_not_stop_the_placing() {
    let usual = frames()[0];
    for value in [1e15, -1e15, 1e300, -1e300, f64::MAX, f64::MIN_POSITIVE] {
        let changed = [
            Frame { time: value, ..usual },
            Frame { born_at: value, ..usual },
            Frame { shown_at: Some(value), ..usual },
            Frame { tilt: [value, -value], ..usual },
            Frame { reveal_center: [value, value], ..usual },
        ];
        for frame in changed {
            let placement = place(&frame).unwrap();
            assert!(placement.symbols.iter().all(|symbol| symbol.scale.is_finite() && symbol.point[0].is_finite()));
        }
    }
    let far = place(&Frame { offset: [1e15, -1e15], ..usual }).unwrap();
    assert!(far.symbols.len() < 1_000 && far.models.len() < 100);
}

#[test]
fn models_wait_for_their_first_picture() {
    let usual = frames()[0];
    let hidden = place(&Frame { shown_at: None, ..usual }).unwrap();
    let shown = place(&usual).unwrap();
    assert!(hidden.models.is_empty() && !shown.models.is_empty());
    assert_eq!(hidden.symbols, shown.symbols);
}

#[test]
fn past_times_go_from_the_shortest_lag_to_the_longest() {
    for lag in [SYMBOL_LAG, MODEL_LAG] {
        let times = past_times(10.0, lag);
        assert_eq!((times[0], times[7]), (10.0 - lag[0], 10.0 - lag[1]));
        assert!(times.is_sorted_by(|a, b| a > b));
    }
}
