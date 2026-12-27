//! One line of words is one case; compare.py's Swift program reads the same lines and prints the same answers.
use std::str::SplitWhitespace;
use telegram_map_camera::{Camera, Coordinate, Point, Size};

fn float(words: &mut SplitWhitespace) -> f64 {
    f64::from_bits(u64::from_str_radix(words.next().expect("a word"), 16).expect("bits"))
}

fn bits(values: &[f64]) -> String {
    let bits = values.iter().map(|v| if v.is_nan() { "nan".to_owned() } else { format!("{:x}", v.to_bits()) });
    bits.collect::<Vec<_>>().join(",")
}

fn camera(c: Camera) -> String {
    bits(&[c.x, c.y, c.zoom])
}

fn place(c: Option<Coordinate>) -> String {
    c.map_or("-".to_owned(), |c| bits(&[c.latitude(), c.longitude()]))
}

pub fn answer(line: &str) -> String {
    let words = &mut line.split_whitespace();
    let [x, y, zoom, width, height] = [(); 5].map(|()| float(words));
    let start = Camera { x, y, zoom };
    let size = Size { width, height };
    let [px, py, change, progress, tx, ty, tz] = [(); 7].map(|()| float(words));
    let point = Point { x: px, y: py };
    let [latitude, longitude, span] = [(); 3].map(|()| float(words));
    let mut out = vec![place(start.center()), place(start.coordinate(point, size))];
    if let Some(coordinate) = Coordinate::new(latitude, longitude) {
        let shown = start.point(coordinate, size);
        out.push(bits(&[shown.x, shown.y]));
        out.push(camera(Camera::around(coordinate, span, size)));
    }
    out.push(camera(start.moved(point, size)));
    out.push(camera(start.zoomed(change, point, size)));
    let kept = start.kept(size);
    out.push(camera(kept));
    out.push(camera(start.between(&Camera { x: tx, y: ty, zoom: tz }, progress)));
    for tile in kept.tiles(size) {
        let frame = bits(&[tile.origin.x, tile.origin.y, tile.length, tile.length]);
        out.push(format!("{},{},{},{frame}", tile.zoom, tile.x, tile.y));
    }
    out.join(" ")
}
