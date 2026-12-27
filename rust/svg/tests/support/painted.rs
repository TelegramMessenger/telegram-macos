#[path = "recorded.rs"]
mod recorded;

use telegram_svg::color::ColorPicture;

const SIDES: [f64; 3] = [48.0, 256.0, 768.0];
const WITH_ARCS: [&str; 1] = ["marker-curves"];

pub fn compare(cases: &[(&str, &[u8])], answers: &str) {
    let groups = cases.iter().map(|&(name, svg)| (name, SIDES.map(|side| (name, svg, side)).to_vec())).collect();
    let count = recorded::compare(
        answers,
        groups,
        |&(name, ..)| WITH_ARCS.contains(&name),
        |&(_, svg, side)| {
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
    let left_out = cases.iter().filter(|(name, _)| WITH_ARCS.contains(name)).count();
    assert!([cases.len(), cases.len() - left_out].map(|pictures| pictures * SIDES.len()).contains(&count));
}
