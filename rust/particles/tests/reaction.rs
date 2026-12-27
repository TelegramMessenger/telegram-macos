use telegram_particles::reaction::{COPIES, sample, tracks};

#[test]
fn samples_are_the_recorded_answers_of_swift() {
    let mut count = 0;
    for line in include_str!("reaction_swift.txt").lines() {
        let numbers: Vec<f64> = line.split(' ').filter_map(|number| number.parse().ok()).collect();
        let found = sample(numbers[0] as usize, numbers[1]).unwrap();
        let [x, y] = found.position;
        let [width, height] = found.scale;
        for (value, expected) in [x, y, width, height, found.opacity].iter().zip(&numbers[2..]) {
            assert!((value - expected).abs() < 1e-9, "{line}: {value}");
        }
        count += 1;
    }
    assert_eq!(count, 189);
}

#[test]
fn a_copy_that_does_not_exist_is_refused() {
    assert!(sample(COPIES, 0.0).is_none() && sample(usize::MAX, 0.0).is_none());
}

#[test]
fn tracks_hold_every_copy_from_the_first_frame_to_the_last() {
    let found = tracks();
    assert_eq!(found.len(), COPIES);
    for (copy, track) in found.iter().enumerate() {
        assert_eq!((track.len(), track.first().copied()), (183, sample(copy, 0.0)));
        assert_eq!(track.last().copied(), sample(copy, 91.0));
    }
}
