#[path = "support/recorded.rs"]
mod recorded;

use telegram_svg::Error;
use telegram_svg::color::{ColorPicture, Frame};

const CASES: &[(&str, &[u8])] = &[
    ("circle", include_bytes!("intrinsic/circle.svg")),
    ("groups", include_bytes!("intrinsic/groups.svg")),
    ("height", include_bytes!("intrinsic/height.svg")),
    ("repeat", include_bytes!("intrinsic/repeat.svg")),
    ("width", include_bytes!("intrinsic/width.svg")),
];

#[test]
fn measured_shapes_match_swift() {
    let sides = [48.0, 256.0, 768.0];
    let groups = CASES.iter().map(|&(name, svg)| (name, sides.map(|side| (svg, side)).to_vec())).collect();
    let count = recorded::compare(
        include_str!("intrinsic/answers.txt"),
        groups,
        |_| false,
        |&(svg, side)| {
            let mut picture = ColorPicture::read(svg.to_vec()).unwrap();
            let [width, height] = picture.measure().unwrap();
            let image = picture.image(side / f64::from(width.max(height))).unwrap();
            let mut bytes = Vec::with_capacity(8 + image.pixels.len());
            bytes.extend((image.width as u32).to_le_bytes());
            bytes.extend((image.height as u32).to_le_bytes());
            bytes.extend(image.pixels);
            bytes
        },
    );
    assert_eq!(count, CASES.len() * sides.len());
}

#[test]
fn only_missing_sides_use_the_painted_bounds() {
    let frames = [
        ([0.0, 0.0], [24.0, 24.0]),
        ([-5.0, 10.0], [33.0, 26.0]),
        ([7.0, 0.0], [22.0, 28.0]),
        ([3.0, 6.0], [20.0, 14.0]),
        ([0.0, -4.0], [32.0, 20.0]),
    ];
    for (&(name, svg), (origin, size)) in CASES.iter().zip(frames) {
        let mut picture = ColorPicture::read(svg.to_vec()).unwrap();
        assert_eq!(picture.size, None, "{name}");
        assert_eq!(picture.measure(), Ok(size), "{name}");
        assert_eq!(picture.size, Some(size));
        assert_eq!(picture.frame, Some(Frame { origin, size }));
        assert_eq!(picture.measure(), Ok(size));
    }
}

#[test]
fn declared_viewports_and_empty_drawings_keep_their_sizes() {
    for attributes in ["width='42' height='30'", "viewBox='3 2 21 15' width='42'"] {
        let mut picture = ColorPicture::read(format!("<svg {attributes}><circle r='4'/></svg>").into_bytes()).unwrap();
        let frame = picture.frame;
        assert_eq!(picture.measure(), Ok([42.0, 30.0]));
        assert_eq!(picture.frame, frame);
    }
    let mut empty = ColorPicture::read(b"<svg/>".to_vec()).unwrap();
    assert_eq!(empty.measure(), Err(Error::LeftOut));
    assert!(empty.frame.is_none() && empty.size.is_none());
}

#[test]
fn embedded_images_still_need_their_reader() {
    let svg = include_bytes!("embedded-pictures/05-intrinsic-root.svg");
    let mut picture = ColorPicture::read(svg.to_vec()).unwrap();
    assert_eq!(picture.measure(), Err(Error::LeftOut));
    assert!(picture.frame.is_none() && picture.size.is_none());
}

#[test]
fn a_measured_shape_uses_the_frame_ratio_for_the_missing_side() {
    let svg = br#"<svg height="41"><rect width="64" height="41"/></svg>"#;
    let mut picture = ColorPicture::read(svg.to_vec()).unwrap();
    let size = picture.measure().unwrap();
    let image = picture.image(64.0 / f64::from(size[0])).unwrap();
    assert_eq!([image.width, image.height], [64, 42]);
    assert_eq!(picture.frame.unwrap().size, [64.0, 41.0]);
    assert_eq!(picture.measure(), Ok([63.999996, 41.0]));

    let svg = br#"<svg width="44"><rect width="44" height="21"/></svg>"#;
    let mut picture = ColorPicture::read(svg.to_vec()).unwrap();
    assert_eq!(picture.measure(), Ok([44.0, 20.999998]));
    assert_eq!(picture.frame.unwrap().size, [44.0, 21.0]);
}
