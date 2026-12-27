#[path = "recorded.rs"]
mod recorded;

use telegram_svg::color::ColorPicture;

const SIDES: [f64; 3] = [48.0, 256.0, 768.0];

pub fn compare(cases: &[(&str, &[u8])], answers: &str) {
    let groups = cases.iter().map(|&(name, svg)| (name, SIDES.map(|side| (svg, side)).to_vec())).collect();
    let count = recorded::compare(
        answers,
        groups,
        |_| false,
        |&(svg, side)| {
            let picture = ColorPicture::read(svg.to_vec()).expect("read the illustration");
            let [width, height] = picture.size.expect("a viewport size").map(f64::from);
            let image = picture.image(side / width.max(height)).expect("draw the masked illustration");
            let mut bytes = Vec::with_capacity(8 + image.pixels.len());
            bytes.extend((image.width as u32).to_le_bytes());
            bytes.extend((image.height as u32).to_le_bytes());
            bytes.extend_from_slice(&image.pixels);
            bytes
        },
    );
    assert_eq!(count, cases.len() * SIDES.len());
}
