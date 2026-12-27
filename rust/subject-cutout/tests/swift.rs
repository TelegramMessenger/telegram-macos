mod scene;

use scene::{Scene, hash};
use std::sync::Mutex;
use std::sync::atomic::{AtomicUsize, Ordering};
use telegram_subject_cutout::{Photo, Subjects};

fn labels(found: &Subjects) -> u64 {
    hash(found.labels().iter().map(|&label| label as u8))
}

fn answer(seed: u64, larger: i64) -> String {
    let scene = Scene::of(seed, larger);
    let input = hash(scene.pixels.iter().copied());
    let photo = Photo::new(&scene.pixels, scene.width, scene.height, scene.row_bytes, scene.is_bgra).expect("a photo");
    let search = photo.search(|| false).expect("an answer");
    let clicked = |point| search.as_ref().and_then(|search| search.subjects(point, || false).expect("an answer"));
    let clicks = [1, 2, 3].map(|click| {
        let [x, y] = [seed * 389 + click * 331, seed * 617 + click * 577].map(|place| (place % 1001) as f64 / 1000.0);
        clicked(Some((x, y))).map_or("-".into(), |found| format!("{:x}", labels(&found)))
    });
    let start = format!("{seed} {input:x} {}", clicks.join(" "));
    let found = photo.subjects(scene.point, || false).expect("an answer");
    assert_eq!(found.as_ref().map(labels), clicked(scene.point).as_ref().map(labels), "{start}");
    let Some(found) = found else {
        return format!("{start} nil");
    };
    let last = found.labels().iter().copied().max().expect("a label");
    let whole = hash(found.cut(&photo, |_| true, || false).expect("a picture"));
    let part = hash(found.cut(&photo, |label| label == last, || false).expect("a picture"));
    format!("{start} {}x{} {last} {:x} {whole:x} {part:x}", found.width(), found.height(), labels(&found))
}

#[test]
fn random_pictures_give_the_answers_of_swift() {
    let path = std::env::var("SWIFT_ANSWERS").unwrap_or(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/swift.txt").into());
    let recorded = std::fs::read_to_string(path).expect("the answers of Swift");
    let (larger, lines) = recorded.split_once('\n').expect("the scale and the answers");
    let larger = larger.parse().expect("a scale");
    let lines: Vec<&str> = lines.lines().collect();
    assert!(lines.iter().any(|line| line.ends_with("nil")) && lines.iter().any(|line| !line.ends_with("nil")));
    let (next, different) = (AtomicUsize::new(0), Mutex::new(Vec::new()));
    std::thread::scope(|scope| {
        for _ in 0..4 {
            scope.spawn(|| {
                while let Some(line) = lines.get(next.fetch_add(1, Ordering::Relaxed)) {
                    let seed = line.split(' ').next().and_then(|seed| seed.parse().ok()).expect("a seed");
                    let answer = answer(seed, larger);
                    if answer != *line {
                        different.lock().expect("the list").push(format!("{line}\n{answer}"));
                    }
                }
            });
        }
    });
    let different = different.into_inner().expect("the list");
    let first = &different[..different.len().min(5)];
    assert!(different.is_empty(), "{} of {} differ\n{}", different.len(), lines.len(), first.join("\n"));
}
