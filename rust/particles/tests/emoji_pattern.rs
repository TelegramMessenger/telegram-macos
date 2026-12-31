use std::collections::HashMap;
use telegram_particles::emoji_pattern::{Emoji, Frame, Set, place, still};
use telegram_particles::gift_pattern::{self, Motion, group, squeezed, visibility};

const SIZE: [f64; 2] = [1200.0, 900.0];

fn at(time: f64, born_at: f64, sets: &[Set]) -> Vec<Emoji> {
    let (reveal_center, offset, motion) = ([0.0; 2], [0.0; 2], &Motion::default());
    place(&Frame { size: SIZE, reveal_center, time, born_at, offset, motion, sets }).unwrap()
}

fn set(at: f64, files: &[i64]) -> Set {
    Set { at, files: files.to_vec() }
}

#[test]
fn the_screen_is_covered_and_no_place_is_given_twice() {
    let emoji = at(12.0, -100.0, &[set(0.0, &[7])]);
    let keys: HashMap<_, _> = emoji.iter().map(|emoji| (emoji.key, emoji.file)).collect();
    assert_eq!(keys.len(), emoji.len());
    for x in 0..12 {
        for y in 0..9 {
            let [x, y] = [x, y].map(|part| 50.0 + 100.0 * f64::from(part));
            let near = |emoji: &&Emoji| (emoji.point[0] - x).hypot(emoji.point[1] - y) < 80.0;
            assert!(emoji.iter().find(near).is_some(), "{x} {y}");
        }
    }
    assert!(keys.values().all(|file| *file == Some([0, 0])));
}

#[test]
fn neighbours_differ_from_three_emoji_on() {
    for count in 3..=6 {
        let emoji = at(0.0, -100.0, &[set(0.0, &(0..count).collect::<Vec<_>>())]);
        let place = |emoji: &Emoji| ((emoji.key >> 32, i64::from(emoji.key as i32)), emoji.file.unwrap()[1]);
        let files: HashMap<_, _> = emoji.iter().map(place).collect();
        let mut pairs = 0;
        for ((row, column), file) in &files {
            let near = column - 1 + (row & 1);
            for next in [(*row, column + 1), (row + 1, near), (row + 1, near + 1)] {
                pairs += u32::from(files.contains_key(&next));
                assert_ne!(files.get(&next), Some(file), "{count} at {row} {column}");
            }
        }
        assert!(pairs > 300, "{pairs}");
    }
}

#[test]
fn the_front_opens_the_pattern() {
    let sets = [set(0.0, &[7])];
    for since in [0.3, 0.7, 1.1] {
        let open: HashMap<_, _> = at(50.0, 50.0 - since, &sets).iter().map(|emoji| (emoji.key, *emoji)).collect();
        for emoji in at(50.0, -100.0, &sets) {
            let local = (since - emoji.point[0].hypot(emoji.point[1]) / 620.0) / 0.45;
            let found = open.get(&emoji.key);
            if local <= 0.0 {
                assert_eq!(found, None);
            } else if local >= 1.0 {
                assert_eq!(found, Some(&emoji));
            } else if local > 0.7 {
                assert!(found.unwrap().scale > emoji.scale, "{local}");
            }
        }
    }
}

#[test]
fn a_new_set_grows_in_after_the_old_one_has_shrunk() {
    let sets = [set(0.0, &[7]), set(10.0, &[8]), set(20.0, &[8])];
    let (mut last, mut changed) = (HashMap::new(), 0);
    for step in 0..=80 {
        let time = 10.0 + f64::from(step) / 100.0;
        for (emoji, full) in at(time, -100.0, &sets).iter().zip(at(time, -100.0, &sets[..1])) {
            assert_eq!((emoji.key, emoji.point), (full.key, full.point));
            let (shows, part) = (emoji.file.unwrap()[0], emoji.scale / full.scale);
            let Some((before, larger)) = last.insert(emoji.key, (shows, part)) else {
                continue;
            };
            if shows != before {
                assert!(shows == 1 && part < 0.2, "{step} {part}");
                changed += 1;
            }
            assert!(shows == 1 || part <= larger, "{step} {part}");
        }
    }
    assert!(changed > 100, "{changed}");
    let shown = at(10.8, -100.0, &sets);
    let full = at(10.8, -100.0, &sets[..1]);
    assert!(shown.iter().zip(&full).all(|(emoji, full)| emoji.file == Some([1, 0]) && emoji.scale == full.scale));
}

#[test]
fn an_empty_set_leaves_the_places_free() {
    assert!(at(5.0, -100.0, &[set(0.0, &[])]).iter().all(|emoji| emoji.file.is_none()));
    assert_eq!(still(SIZE, 0), Some(Vec::new()));
    assert_eq!(still([f64::NAN, 900.0], 1), None);
    let (motion, size) = (&Motion::default(), SIZE);
    let frame = Frame { size, reveal_center: [0.0; 2], time: 0.0, born_at: 0.0, offset: [0.0; 2], motion, sets: &[] };
    assert_eq!(place(&frame), None);
    let sets = [set(f64::NAN, &[7])];
    assert_eq!(place(&Frame { sets: &sets, ..frame }), None);
    let sets = [set(0.0, &[7])];
    assert_eq!(place(&Frame { sets: &sets, size: [0.0, 900.0], ..frame }), None);
    assert_eq!(place(&Frame { sets: &sets, time: f64::INFINITY, ..frame }), None);
}

#[test]
fn points_bend_at_the_edge_and_fade() {
    let size = [400.0, 800.0];
    assert_eq!(squeezed([200.0, 400.0], size), ([200.0, 400.0], 1.0));
    let mut previous = 0.0;
    for step in -20..=9 {
        let ([x, _], _) = squeezed([f64::from(step) * 10.0, 400.0], size);
        assert!(x > previous, "{step}");
        previous = x;
    }
    assert_eq!([0.08, 0.25].map(visibility), [0.0, 1.0]);
}

#[test]
fn a_sprite_belongs_to_one_of_six_groups() {
    assert_eq!([0.0, 0.9999, 1.0].map(group), [0, 5, 5]);
}

#[test]
fn a_still_gift_glows_unevenly() {
    let still = gift_pattern::still([400.0, 740.0]).unwrap();
    assert!(!still.models.is_empty());
    let glow: Vec<_> = still.symbols.iter().map(|symbol| symbol.opacity).collect();
    assert!(glow.iter().all(|glow| (0.55..=1.0).contains(glow)));
    let [least, most] = [glow.iter().copied().fold(1.0, f64::min), glow.iter().copied().fold(0.0, f64::max)];
    assert!(most - least > 0.3);
    for symbol in &still.symbols {
        let (size, twinkle) = ((symbol.hash * 41.9).fract(), (symbol.opacity - 0.55) / 0.45);
        let side = 21.0 * (0.55 + 0.75 * size * size) * (1.0 + 0.1 * twinkle);
        assert!((symbol.side - side).abs() < 1e-9);
    }
}
