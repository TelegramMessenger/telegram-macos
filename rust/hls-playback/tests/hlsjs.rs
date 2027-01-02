//! Answers of hls.js v1.7.3 itself, recorded by `submodules/HLSPlayback/Tools/hlsjs-goldens` in telegram-ios.

use std::str::FromStr;
use telegram_hls_playback::{
    Estimator, Level,
    abr::{Conditions, Limits, Progress},
};

fn section(name: &str) -> impl Iterator<Item = &'static str> {
    let mut lines = include_str!("hlsjs.txt").lines();
    let heading = format!("# {name}");
    assert!(lines.any(|line| line == heading), "{name}");
    lines.take_while(|line| !line.starts_with('#'))
}

fn numbers<T: FromStr>(line: &str, separator: char) -> Vec<T> {
    line.split(separator).filter_map(|number| number.parse().ok()).collect()
}

fn rows(name: &str) -> Vec<Vec<f64>> {
    section(name).map(|line| numbers(line, ' ')).collect()
}

fn levels(set: f64) -> Vec<Level> {
    let line = section("levels").nth(set as usize).unwrap();
    let level = |text| {
        let numbers = numbers::<i64>(text, ',');
        Level { key: numbers[0].min(numbers[1]), height: numbers[0], bandwidth: numbers[2] }
    };
    line.split(' ').map(level).collect()
}

fn place(number: f64) -> Option<usize> {
    (number >= 0.0).then_some(number as usize)
}

struct Case {
    levels: Vec<Level>,
    durations: Vec<Option<f64>>,
    errors: Vec<u32>,
    last: Option<usize>,
}

impl Case {
    fn even(set: f64, last: f64) -> Self {
        let levels = levels(set);
        Self { durations: vec![Some(5.0); levels.len()], errors: vec![0; levels.len()], last: place(last), levels }
    }

    fn varied(profile: f64, errors: f64, last: f64) -> Self {
        let durations = rows("durations").swap_remove(profile as usize);
        Self {
            levels: levels(0.0),
            errors: (0..durations.len()).map(|level| errors as u32 >> level & 1).collect(),
            durations: durations.into_iter().map(Some).collect(),
            last: place(last),
        }
    }

    fn conditions(&self, top: f64, starvation: f64) -> Conditions<'_> {
        Conditions {
            levels: &self.levels,
            durations: &self.durations,
            errors: &self.errors,
            bottom: 0,
            top: top as usize,
            last_level: self.last,
            last_duration: self.durations[self.last.unwrap_or(0)],
            starvation,
            first_byte: 0.1,
            playlist_seconds: 0.0,
        }
    }
}

#[test]
fn estimates_are_those_of_hlsjs() {
    for line in section("estimator") {
        let mut estimator = Estimator::new(500_000.0);
        for sample in line.split(' ') {
            let [duration, bytes, expected] = numbers::<f64>(sample, ',')[..] else { panic!("{sample}") };
            estimator.sample(duration, bytes as i64);
            assert!((estimator.estimate() - expected).abs() <= expected * 1e-6, "{line}: {sample}");
        }
    }
}

#[test]
fn the_best_level_is_the_one_of_hlsjs() {
    let mut count = 0;
    for row in rows("best level") {
        let [set, bandwidth, last, starvation, patience, stay_factor, up_factor, top, expected] = row[..] else {
            panic!("{row:?}")
        };
        let limits = Limits { stay_factor, up_factor, ..Limits::exact(bandwidth, top as usize, starvation + patience) };
        let best = Case::even(set, last).conditions(top, 0.0).best_level(limits);
        assert_eq!(best, place(expected), "{row:?}");
        count += 1;
    }
    for row in rows("best level over varied levels") {
        let [profile, errors, top, bandwidth, last, starvation, patience, expected] = row[..] else {
            panic!("{row:?}")
        };
        let limits = Limits::careful(bandwidth, top as usize, starvation + patience);
        let best = Case::varied(profile, errors, last).conditions(top, starvation).best_level(limits);
        assert_eq!(best, place(expected), "{row:?}");
        count += 1;
    }
    assert!(count > 400, "{count}");
}

#[test]
fn the_next_level_is_the_one_of_hlsjs() {
    let mut count = 0;
    for row in rows("next level") {
        let [set, bandwidth, last, starvation, top, expected] = row[..] else { panic!("{row:?}") };
        let next = Case::even(set, last).conditions(top, starvation).next_level(bandwidth, last as usize);
        assert_eq!(next, expected as usize, "{row:?}");
        count += 1;
    }
    for row in rows("next level over varied levels") {
        let [profile, errors, top, bandwidth, last, starvation, expected] = row[..] else { panic!("{row:?}") };
        let case = Case::varied(profile, errors, last);
        let next = case.conditions(top, starvation).next_level(bandwidth, last as usize);
        assert_eq!(next, expected as usize, "{row:?}");
        count += 1;
    }
    assert!(count > 140, "{count}");
}

#[test]
fn a_load_is_given_up_when_hlsjs_gives_it_up() {
    let histories: Vec<&str> = section("history").collect();
    let (mut count, mut abandons) = (0, 0);
    for row in rows("abandon") {
        let [
            history,
            level,
            duration,
            expected,
            loaded,
            elapsed_ms,
            starvation,
            playback_rate,
            variant,
            to,
            reset,
            estimate,
        ] = row[..]
        else {
            panic!("{row:?}")
        };
        let mut estimator = Estimator::new(500_000.0);
        for sample in histories[history as usize].split(' ') {
            if let [duration, bytes] = numbers::<f64>(sample, ',')[..] {
                estimator.sample(duration, bytes as i64);
            }
        }
        let mut case = Case::even(0.0, level);
        case.durations.fill(Some(duration));
        if variant == 1.0 {
            case.durations[1] = None;
        }
        let conditions = Conditions {
            playlist_seconds: if variant == 1.0 { 0.4 } else { 0.0 },
            last_duration: Some(duration),
            ..case.conditions(3.0, starvation)
        };
        let load = Progress {
            level: level as usize,
            duration,
            expected_bytes: expected as i64,
            loaded_bytes: loaded as i64,
            elapsed_ms,
            playback_rate,
        };
        let abandon = conditions.abandon(&load, &estimator);
        assert_eq!(abandon.map(|abandon| abandon.level), place(to), "{row:?}");
        count += 1;
        if let Some(abandon) = abandon {
            abandons += 1;
            assert_eq!(abandon.reset.unwrap_or(0.0), reset, "{row:?}");
            assert!((abandon.estimator.estimate() - estimate).abs() <= estimate.max(1.0) * 1e-6, "{row:?}");
        }
    }
    assert!(count > 250 && abandons > 100, "{count} {abandons}");
}
