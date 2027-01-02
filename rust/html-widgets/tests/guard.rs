#![forbid(unsafe_code)]

use telegram_html_widgets::guard::Guard;
use telegram_html_widgets::stops::{ENDED, EXCEEDED, QUARANTINED};

const WAIT: u8 = 0;
const RESTART: u8 = 1;
const SUSPEND: u8 = 2;
const CRASH: u8 = 3;

fn ask(guard: &Guard, operation: u8, payload: &[u8]) -> Vec<u8> {
    guard.run(&[&[operation], payload].concat()).unwrap()
}

fn timed(guard: &Guard, operation: u8, time: f64) -> Vec<u8> {
    ask(guard, operation, &time.to_bits().to_le_bytes())
}

fn seconds(reply: Vec<u8>) -> f64 {
    f64::from_bits(u64::from_le_bytes(reply.try_into().unwrap()))
}

fn step(guard: &Guard, reason: Option<&str>, restarting: bool, now: f64) -> u8 {
    let host = matches!(reason, Some("too many ops" | "too much main time"));
    let flags = u8::from(reason.is_some()) | u8::from(host) << 1 | u8::from(restarting) << 2;
    let time = now.to_bits().to_le_bytes();
    ask(guard, 1, &[&[flags], &time[..], reason.unwrap_or("").as_bytes()].concat())[0]
}

fn made(restarts: &[f64]) -> Guard {
    let guard = Guard::default();
    for &time in restarts {
        assert_eq!(timed(&guard, 2, time)[0], 1);
    }
    guard
}

#[test]
fn engine_restarts_are_capped_in_a_window() {
    assert_eq!(timed(&made(&[]), 2, 1000.), [1, 1]);
    assert_eq!(timed(&made(&[990., 995.]), 2, 1000.), [1, 3]);
    let full = made(&[970., 990., 995.]);
    assert_eq!(timed(&full, 2, 1000.), [0, 3]);
    assert_eq!(timed(&full, 2, 1029.9), [0, 3]);
    assert_eq!(timed(&full, 2, 1030.), [1, 3]);
    assert_eq!(timed(&made(&[800., 900., 939.]), 2, 1000.), [1, 1]);
}

#[test]
fn service_stops_never_count_as_the_widgets_own_crash() {
    let full = [970., 990., 995.];
    let after = |reason, restarts: &[f64]| step(&made(restarts), reason, false, 1000.);
    assert_eq!(after(Some(ENDED), &[]), RESTART);
    assert_eq!(after(Some(ENDED), &full), SUSPEND);
    assert_eq!(after(Some(EXCEEDED), &[]), SUSPEND);
    assert_eq!(after(Some(QUARANTINED), &full), SUSPEND);
    assert_eq!(after(Some("too much main time"), &[]), RESTART);
    assert_eq!(after(Some("too much main time"), &full), CRASH);
    assert_eq!(after(Some("the widget engine callback budget was exceeded"), &[]), CRASH);
    assert_eq!(after(Some("the widget engine service is not sandboxed"), &[]), CRASH);
    assert_eq!(after(None, &[]), CRASH);
}

#[test]
fn repeated_stops_use_up_the_restarts() {
    let guard = made(&[]);
    for count in 1..=3 {
        assert_eq!(step(&guard, Some(ENDED), false, 1000. + f64::from(count)), RESTART);
    }
    assert_eq!(step(&guard, Some("too many ops"), true, 1004.), WAIT);
    assert_eq!(step(&guard, Some("too many ops"), false, 1004.), CRASH);
    assert_eq!(step(&guard, Some(ENDED), false, 1004.), SUSPEND);
    assert_eq!(seconds(timed(&guard, 3, 1.)), 1.);
    assert_eq!(seconds(timed(&guard, 3, 1.)), 2.);
    ask(&guard, 4, &[]);
    assert_eq!(step(&guard, Some("too many ops"), false, 1005.), RESTART);
}

#[test]
fn a_widget_that_is_already_restarting_waits_for_it() {
    let guard = made(&[]);
    assert_eq!(step(&guard, Some(ENDED), true, 1000.), WAIT);
    assert_eq!(step(&guard, Some("too many ops"), true, 1000.), WAIT);
    assert_eq!(step(&guard, Some(QUARANTINED), true, 1000.), SUSPEND);
    assert_eq!(step(&guard, Some("a script failed"), true, 1000.), CRASH);
    assert_eq!(timed(&guard, 2, 1000.), [1, 1]);
}

#[test]
fn a_suspended_bubble_waits_longer_each_time_and_starts_a_fresh_window() {
    let guard = made(&[1., 2., 3.]);
    assert_eq!(seconds(timed(&guard, 3, 10.)), 10.);
    assert_eq!(timed(&guard, 2, 4.)[0], 0);
    ask(&guard, 4, &[]);
    assert_eq!(timed(&guard, 2, 4.), [1, 1]);
    for expected in [20., 40., 80., 160., 300., 300.] {
        assert_eq!(seconds(timed(&guard, 3, 10.)), expected);
    }
}

#[test]
fn the_service_pause_doubles_and_starts_over_after_a_quiet_time() {
    let guard = made(&[]);
    let active = |now| timed(&guard, 6, now)[0] == 1;
    let trip = |now| seconds(timed(&guard, 5, now));
    assert!(!active(0.));
    assert_eq!(trip(100.), 10.);
    assert!(active(109.9));
    assert!(!active(110.));
    assert_eq!(trip(105.), 20.);
    assert!(active(124.9));
    assert!(!active(125.));
    for _ in 0..10 {
        trip(200.);
    }
    assert_eq!(trip(200.), 300.);
    assert_eq!(trip(800.), 300.);
    assert_eq!(trip(1400.5), 10.);
    assert!(active(1410.));
    assert!(!active(1411.));
}

#[test]
fn a_widget_stops_after_two_crashes_of_its_own() {
    let guard = made(&[]);
    let record = |key: &str| ask(&guard, 7, key.as_bytes())[0];
    let reached = |key: &str| ask(&guard, 9, key.as_bytes())[0] == 1;
    assert!(!reached("chess"));
    assert_eq!(record("chess"), 1);
    assert!(!reached("chess"));
    assert_eq!(record("clock"), 1);
    assert_eq!(record("chess"), 2);
    assert!(reached("chess"));
    assert!(!reached("clock"));
    assert_eq!(record("chess"), 3);
    ask(&guard, 8, b"chess");
    assert!(!reached("chess"));
    assert_eq!(record("chess"), 1);
    assert_eq!(record("clock"), 2);
}

#[test]
fn crashes_from_many_threads_are_all_counted() {
    let guard = Guard::default();
    std::thread::scope(|scope| {
        for thread in 0..8 {
            let guard = &guard;
            scope.spawn(move || {
                for index in 0..50 {
                    ask(guard, 7, b"chess");
                    ask(guard, 8, format!("clock {thread} {index}").as_bytes());
                }
            });
        }
    });
    assert_eq!(ask(&guard, 7, b"chess"), 401u32.to_le_bytes());
}

#[test]
fn a_request_that_cannot_be_read_is_refused() {
    let guard = Guard::default();
    for request in [&[][..], &[0], &[1], &[1, 8, 0, 0, 0, 0, 0, 0, 0, 0], &[1, 0, 0], &[2, 0], &[4, 0], &[10]] {
        assert_eq!(guard.run(request), None);
    }
}
