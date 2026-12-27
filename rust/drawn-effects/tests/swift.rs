#[path = "../src/button.rs"]
mod button;
#[path = "../src/grains.rs"]
mod grains;
#[path = "../src/picture.rs"]
mod picture;
#[path = "../src/rain.rs"]
mod rain;
#[path = "../src/shade.rs"]
mod shade;
mod support;

use support::{Hash, Random};

mod math {
    use std::f64::consts::TAU;

    fn wave(turns: f64) -> f32 {
        let turn = turns - (turns + 0.5).floor();
        let arc = 8.0 * turn * (1.0 - 2.0 * turn.abs());
        (arc * (0.775 + 0.225 * arc.abs())) as f32
    }

    pub fn sin(x: f32) -> f32 {
        wave(f64::from(x) / TAU)
    }

    pub fn cos(x: f32) -> f32 {
        wave(f64::from(x) / TAU + 0.25)
    }
}

fn compare(kind: &str, answers: Vec<String>) {
    let recorded = include_str!("swift.txt").lines().filter(|line| line.starts_with(kind)).collect::<Vec<_>>();
    let wrong = (0..answers.len()).filter(|index| recorded.get(*index) != Some(&answers[*index].as_str()));
    let wrong = wrong.collect::<Vec<_>>();
    assert!(recorded.len() == answers.len() && wrong.is_empty(), "{kind}: {wrong:?} of {}", recorded.len());
}

#[test]
fn the_rain_has_the_recorded_pixels_of_swift() {
    let mut random = Random(4493);
    let answers = (0..30).map(|_| {
        let mut hash = Hash::default();
        (0..4).for_each(|_| support::rain(&mut random, &mut hash));
        hash.line("rain")
    });
    compare("rain", answers.collect());
}

#[test]
fn the_button_and_its_grains_have_the_recorded_pixels_of_swift() {
    let (mut random, mut tracks, mut grains) = (Random(4628), Vec::new(), Vec::new());
    for _ in 0..40 {
        let mut hashes = [Hash::default(), Hash::default()];
        (0..10).for_each(|_| support::button(&mut random, &mut hashes));
        tracks.push(hashes[0].line("track"));
        grains.push(hashes[1].line("grains"));
    }
    compare("track", tracks);
    compare("grains", grains);
}
