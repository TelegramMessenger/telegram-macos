#[path = "support/recorded.rs"]
mod recorded;

use telegram_svg::color::ColorPicture;

const CASES: &[(&str, &[u8])] = &[
    ("mask-alpha", include_bytes!("masks/mask-alpha.svg")),
    ("mask-clip-and-opacity", include_bytes!("masks/mask-clip-and-opacity.svg")),
    ("mask-collage", include_bytes!("masks/mask-collage.svg")),
    ("mask-css-and-use", include_bytes!("masks/mask-css-and-use.svg")),
    ("mask-luminance", include_bytes!("masks/mask-luminance.svg")),
    ("mask-nested", include_bytes!("masks/mask-nested.svg")),
    ("mask-object-content", include_bytes!("masks/mask-object-content.svg")),
];
const SIDES: [f64; 3] = [48.0, 256.0, 768.0];

#[test]
fn masked_illustrations_match_swift() {
    let groups = CASES.iter().map(|&(name, svg)| (name, SIDES.map(|side| (svg, side)).to_vec())).collect();
    let count = recorded::compare(
        include_str!("masks/answers.txt"),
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
    assert_eq!(count, CASES.len() * SIDES.len());
}
