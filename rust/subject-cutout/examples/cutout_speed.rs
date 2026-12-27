#[path = "../tests/scene/mod.rs"]
mod scene;

use scene::{Look, Random, Scene, hash};
use std::error::Error;
use std::time::Instant;
use telegram_subject_cutout::Photo;

fn peak() -> usize {
    let status = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    let line = status.lines().find(|line| line.starts_with("VmHWM")).unwrap_or_default();
    line.split_whitespace().nth(1).and_then(|size| size.parse().ok()).unwrap_or(0)
}

fn main() -> Result<(), Box<dyn Error>> {
    let arguments: Vec<String> = std::env::args().collect();
    let [_, kind, width, height, rounds] = &arguments[..] else {
        return Err("a kind, two sides (a seed and a scale for random) and rounds".into());
    };
    let (width, height, rounds) = (width.parse()?, height.parse()?, rounds.parse::<usize>()?);
    let look = match kind.as_str() {
        "flat" => Look { noise: 0, slope: 0, levels: 1, spots: 1, fade: 0 },
        "busy" => Look { noise: 12, slope: 90, levels: 1, spots: 1, fade: 0 },
        "several" => Look { noise: 4, slope: 30, levels: 1, spots: 4, fade: 0 },
        "noise" => Look { noise: 90, slope: 30, levels: 1, spots: 2, fade: 0 },
        _ => Look { noise: 4, slope: 30, levels: 1, spots: 2, fade: 0 },
    };
    let mut scene = match kind.as_str() {
        "random" => Scene::of(width as u64, height),
        _ => Scene::drawn(width, height, 0, &look, &mut Random::new(7)),
    };
    if kind == "point" {
        scene.point = Some((0.5, 0.5));
    }
    let (width, height) = (scene.width, scene.height);
    let before = peak();
    let (mut finds, mut cuts, mut result) = (Vec::new(), Vec::new(), 0);
    let spent = |since: Instant| since.elapsed().as_secs_f64() * 1000.0;
    if kind == "clicks" {
        let photo = Photo::new(&scene.pixels, scene.width, scene.height, scene.row_bytes, scene.is_bgra)
            .map_err(|_| "layout")?;
        let search = photo.search(|| false).map_err(|_| "cancelled")?.ok_or("too small")?;
        println!("kept {} MiB over the picture", (peak() - before) / 1024);
        for (x, y) in [(0.1, 0.1), (0.3, 0.2), (0.5, 0.5), (0.7, 0.6), (0.4, 0.8), (0.9, 0.9)] {
            let mut fresh = Vec::new();
            let mut next = Vec::new();
            for _ in 0..rounds {
                let start = Instant::now();
                let first = photo.subjects(Some((x, y)), || false).map_err(|_| "cancelled")?;
                fresh.push(spent(start));
                let start = Instant::now();
                let second = search.subjects(Some((x, y)), || false).map_err(|_| "cancelled")?;
                next.push(spent(start));
                if first.map(|found| found.labels().to_vec()) != second.map(|found| found.labels().to_vec()) {
                    return Err("the answers differ".into());
                }
            }
            fresh.sort_by(f64::total_cmp);
            next.sort_by(f64::total_cmp);
            println!("{x} {y}: a new search {:.1} ms, the next click {:.1} ms", fresh[rounds / 2], next[rounds / 2]);
        }
        return Ok(());
    }
    for _ in 0..rounds {
        let start = Instant::now();
        let photo = Photo::new(&scene.pixels, scene.width, scene.height, scene.row_bytes, scene.is_bgra)
            .map_err(|_| "layout")?;
        let found = photo.subjects(scene.point, || false).map_err(|_| "cancelled")?;
        finds.push(spent(start));
        let Some(found) = found else { continue };
        let start = Instant::now();
        let picture = found.cut(&photo, |_| true, || false).map_err(|_| "cancelled")?;
        cuts.push(spent(start));
        if rounds > 1 {
            result = hash(picture);
        }
    }
    finds.sort_by(f64::total_cmp);
    cuts.sort_by(f64::total_cmp);
    let cut = cuts.get(cuts.len() / 2).map_or("none".into(), |cut| format!("{cut:.1}"));
    let extra = (peak() - before) / 1024;
    println!(
        "rust {kind} {width}x{height} find {:.1} cut {cut} ms, {extra} MiB over the picture, {result:x}",
        finds[rounds / 2]
    );
    Ok(())
}
