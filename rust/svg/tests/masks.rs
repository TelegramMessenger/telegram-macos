#[path = "support/painted.rs"]
mod painted;

use telegram_svg::color::{ColorPicture, Limits};

const SHARED: &[u8] = include_bytes!("masks/mask-shared.svg");
const CASES: &[(&str, &[u8])] = &[
    ("mask-alpha", include_bytes!("masks/mask-alpha.svg")),
    ("mask-apart", include_bytes!("masks/mask-apart.svg")),
    ("mask-clip-and-opacity", include_bytes!("masks/mask-clip-and-opacity.svg")),
    ("mask-collage", include_bytes!("masks/mask-collage.svg")),
    ("mask-css-and-use", include_bytes!("masks/mask-css-and-use.svg")),
    ("mask-luminance", include_bytes!("masks/mask-luminance.svg")),
    ("mask-nested", include_bytes!("masks/mask-nested.svg")),
    ("mask-object-content", include_bytes!("masks/mask-object-content.svg")),
    ("mask-shared", SHARED),
    ("mask-shared-aside", include_bytes!("masks/mask-shared-aside.svg")),
];

#[test]
fn masked_illustrations_match_swift() {
    painted::compare(CASES, include_str!("masks/answers.txt"), [48.0, 256.0, 768.0]);
}

#[test]
fn a_shared_clip_counts_for_each_shape() {
    let picture = ColorPicture::read(SHARED.to_vec()).expect("read the illustration");
    let is_drawn = |work| picture.image_within(2.56, Limits { work, ..Limits::PICTURE }).is_ok();
    assert!(is_drawn(199_126));
    assert!(!is_drawn(199_125));
}
