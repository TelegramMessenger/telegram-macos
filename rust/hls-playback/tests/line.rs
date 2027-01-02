use std::sync::{Arc, Mutex};
use telegram_hls_playback::{Line, Picture, Store, player::Links};

const PICTURE: Picture = Picture {
    level: 2,
    bottom: 0,
    top: 2,
    last_level: Some(2),
    bandwidths: [200_000, 600_000, 1_500_000],
    bytes: 187_500,
    elapsed_ms: 600.0,
    starvation: 1.0,
};

fn lines() -> (Links, Line) {
    let links = Arc::new(Mutex::new(Store::new()));
    let mut line = Line::new(links.clone());
    line.set_network("wifi");
    (links, line)
}

fn close(value: f64, expected: f64) {
    assert!((value - expected).abs() <= expected.abs() * 1e-9, "{value} {expected}");
}

#[test]
fn a_broadcast_and_a_video_share_what_they_measure() {
    let (links, mut line) = lines();
    assert_eq!(line.estimate(), None);
    let load = line.begin(1.0);
    assert_eq!(line.end(load, 3.0), 2.0);
    line.sample(1_000_000, 2.0, false, 3.0);
    close(line.estimate().unwrap(), 4_000_000.0);
    let mut other = Line::new(links);
    assert_eq!(other.estimate(), None);
    other.set_network("wifi");
    close(other.estimate().unwrap(), 4_000_000.0);
    line.set_network("none");
    assert_eq!(line.estimate(), None);
}

#[test]
fn a_cancelled_part_gives_its_time_to_the_next_one() {
    let (_, line) = lines();
    let [first, second] = [line.begin(0.0), line.begin(1.0)];
    line.cancel(first, 2.0);
    assert_eq!(line.end(second, 4.0), 4.0);
    assert_eq!(line.end(second, 5.0), 0.0);
}

#[test]
fn the_wait_for_the_first_byte_is_not_part_of_the_speed() {
    let (_, mut line) = lines();
    assert_eq!(line.first_byte(), 0.1);
    line.answered(40.0);
    close(line.first_byte(), 0.04);
    line.sample(100_000, 0.24, true, 1.0);
    close(line.estimate().unwrap(), 4_000_000.0);

    let (_, mut line) = lines();
    line.answered(1.0);
    close(line.first_byte(), 0.005);
}

/// A part that the server had ready comes within the wait for its first byte.
#[test]
fn a_sample_lasts_at_least_50_ms() {
    for seconds in [0.0, 0.1, 0.15] {
        let (_, line) = lines();
        line.sample(12_500, seconds, true, 1.0);
        close(line.estimate().unwrap(), 2_000_000.0);
    }
    let (_, line) = lines();
    line.sample(12_500, 0.151, true, 1.0);
    close(line.estimate().unwrap(), 100_000_000.0 / 51.0);
}

#[test]
fn the_first_sample_starts_from_half_a_megabit() {
    let (_, line) = lines();
    line.sample(0, 0.2, false, 1.0);
    assert_eq!(line.estimate(), Some(500_000.0));
}

#[test]
fn the_answer_time_is_at_least_five_milliseconds() {
    for (milliseconds, seconds) in [(0.0, 0.005), (5.0, 0.005), (6.0, 0.006)] {
        let (_, mut line) = lines();
        line.answered(milliseconds);
        close(line.first_byte(), seconds);
    }
}

#[test]
fn a_late_picture_gives_way_to_a_smaller_one() {
    let (_, line) = lines();
    assert_eq!(line.give_up(&PICTURE, 1.0), None, "nobody measured the network");
    line.sample(50_000, 1.0, false, 1.0);
    close(line.estimate().unwrap(), 400_000.0);
    for kept in [
        Picture { elapsed_ms: 500.0, ..PICTURE },
        Picture { starvation: 4.0, ..PICTURE },
        Picture { bottom: 2, ..PICTURE },
        Picture { bytes: 1000, ..PICTURE },
    ] {
        assert_eq!(line.give_up(&kept, 1.0), None, "{kept:?}");
        close(line.estimate().unwrap(), 400_000.0);
    }
    assert_eq!(line.give_up(&Picture { bottom: 1, ..PICTURE }, 1.0), None, "only the smallest is left");
    assert_eq!(line.give_up(&PICTURE, 1.0), Some(0));
    close(line.estimate().unwrap(), 200_000.0);
}
