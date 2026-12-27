use std::hint::black_box;
use std::time::Instant;
use telegram_speech_routing::{Routing, speech_only};

fn main() {
    let mut state = 1_u64;
    let mut random = move || {
        state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (state >> 40) as f32 / (1 << 24) as f32 - 0.5
    };
    for seconds in [3, 30, 300] {
        let pcm: Vec<f32> =
            (0..seconds * 16_000).map(|at| random() * if (at / 16_000) % 3 == 0 { 0.4 } else { 0.001 }).collect();
        let mut best = f64::INFINITY;
        let mut kept = 0;
        for _ in 0..7 {
            let start = Instant::now();
            kept = speech_only(black_box(&pcm)).expect("samples").len();
            best = best.min(start.elapsed().as_secs_f64() * 1e3);
        }
        println!("speechOnly {seconds} s at 16 kHz: {best} ms ({kept} kept)");
    }
    let group =
        |key: &str, languages: &[&str]| (key.to_owned(), languages.iter().map(|&name| name.to_owned()).collect());
    let groups = vec![
        group("a", &["en", "fr", "de"]),
        group("b", &["en", "de", "ru"]),
        group("c", &["no", "es"]),
        group("d", &["zh", "uz", "sr"]),
    ];
    let routing = Routing::new(groups, vec!["b".into()], Vec::new()).expect("a routing");
    let start_route = routing.starting(&[], true).expect("a route");
    let probabilities = [("en", 0.1), ("fr", 0.2), ("de", 0.6), ("other", 0.1)];
    let mut best = f64::INFINITY;
    let mut total = 0;
    for _ in 0..7 {
        let start = Instant::now();
        for _ in 0..10_000 {
            let route = routing.route_among(black_box(&probabilities), &start_route, false);
            total += route.map_or(0, |route| route.languages.len());
        }
        best = best.min(start.elapsed().as_secs_f64() * 1e6 / 10_000.0);
    }
    println!("route(among:) 4 models: {best} us ({total})");
}
