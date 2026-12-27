mod scene;

use scene::{Scene, hash};
use std::sync::atomic::{AtomicUsize, Ordering};
use telegram_subject_cutout::Photo;

fn answer(seed: u64, larger: i64) -> String {
    let scene = Scene::of(seed, larger);
    let input = hash(scene.pixels.iter().copied());
    let photo = Photo::new(&scene.pixels, scene.width, scene.height, scene.row_bytes, scene.is_bgra).expect("a photo");
    let Some(found) = photo.subjects(scene.point, || false).expect("an answer") else {
        return format!("{seed} {input:x} nil");
    };
    let labels = hash(found.labels().iter().map(|&label| label as u8));
    let last = found.labels().iter().copied().max().expect("a label");
    let whole = hash(found.cut(&photo, |_| true, || false).expect("a picture"));
    let part = hash(found.cut(&photo, |label| label == last, || false).expect("a picture"));
    format!("{seed} {input:x} {}x{} {last} {labels:x} {whole:x} {part:x}", found.width(), found.height())
}

#[test]
fn random_pictures_give_the_answers_of_swift() {
    let path = std::env::var("SWIFT_ANSWERS").unwrap_or(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/swift.txt").into());
    let recorded = std::fs::read_to_string(path).expect("the answers of Swift");
    let (larger, lines) = recorded.split_once('\n').expect("the scale and the answers");
    let larger = larger.parse().expect("a scale");
    let lines: Vec<&str> = lines.lines().collect();
    assert!(lines.iter().any(|line| line.ends_with("nil")) && lines.iter().any(|line| !line.ends_with("nil")));
    let next = AtomicUsize::new(0);
    std::thread::scope(|scope| {
        for _ in 0..4 {
            scope.spawn(|| {
                while let Some(line) = lines.get(next.fetch_add(1, Ordering::Relaxed)) {
                    let seed = line.split(' ').next().and_then(|seed| seed.parse().ok()).expect("a seed");
                    assert_eq!(answer(seed, larger), *line);
                }
            });
        }
    });
}
