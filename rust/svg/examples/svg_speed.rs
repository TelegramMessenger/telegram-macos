use std::hint::black_box;
use std::time::Instant;
use std::{env, fs};
use telegram_svg::color::{ColorPicture, Kind, Look, Tree};
use telegram_svg::{is_acceptable, layout_of_slots, prepare};

fn looks(tree: &Tree) -> Vec<Look> {
    let mut looks: Vec<Look> = Vec::new();
    for (index, element) in tree.elements().iter().enumerate() {
        let mut look = element.parent().map_or(Look::PLAIN, |parent| looks[parent].clone());
        if element.kind != Kind::Characters {
            let declarations = tree.declarations(index, |_| true).expect("no limit");
            look.read(tree, &declarations, [100.0, 80.0]);
        }
        looks.push(look);
    }
    looks
}

fn draw(data: &[u8], side: f64) -> bool {
    let picture = ColorPicture::read(data.to_vec()).expect("a picture");
    let [width, height] = picture.size.expect("a size");
    black_box(picture.image(side / f64::from(width.max(height)))).is_ok()
}

fn main() {
    let arguments: Vec<String> = env::args().skip(1).collect();
    let [mode, path, rounds, side @ ..] = arguments.as_slice() else {
        panic!("svg_speed prepare|slots|preflight|read|looks|draw FILE ROUNDS [SIDE]");
    };
    let side: f64 = side.first().map_or(512.0, |side| side.parse().expect("a number of pixels"));
    let data = fs::read(path).expect("a file");
    let rounds: usize = rounds.parse().expect("a count");
    let mut times: Vec<f64> = (0..rounds)
        .map(|_| {
            let start = Instant::now();
            let is_read = match mode.as_str() {
                "slots" => layout_of_slots(&data, 1000.0, 1000.0, None).is_ok(),
                "preflight" => is_acceptable(&data, false),
                "read" => black_box(ColorPicture::read(data.clone())).is_ok(),
                "draw" => black_box(draw(&data, side)),
                "looks" => Tree::read(data.clone()).is_ok_and(|tree| !black_box(looks(&tree)).is_empty()),
                _ => black_box(prepare(&data, None)).is_ok(),
            };
            assert!(is_read, "{path} is refused");
            start.elapsed().as_secs_f64() * 1000.0
        })
        .collect();
    times.sort_by(f64::total_cmp);
    println!("{:.4}", times[times.len() / 2]);
}
