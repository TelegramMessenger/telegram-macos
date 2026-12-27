#[path = "support/painted.rs"]
mod painted;

const CASES: &[(&str, &[u8])] = &[
    ("pattern-inheritance-and-stroke", include_bytes!("patterns/pattern-inheritance-and-stroke.svg")),
    ("pattern-masked-tile", include_bytes!("patterns/pattern-masked-tile.svg")),
    ("pattern-nested", include_bytes!("patterns/pattern-nested.svg")),
    ("pattern-object-tile", include_bytes!("patterns/pattern-object-tile.svg")),
    ("pattern-rug", include_bytes!("patterns/pattern-rug.svg")),
    ("pattern-viewbox", include_bytes!("patterns/pattern-viewbox.svg")),
    ("pattern-woven", include_bytes!("patterns/pattern-woven.svg")),
];

#[test]
fn patterned_illustrations_match_swift() {
    painted::compare(CASES, include_str!("patterns/answers.txt"), [48.0, 256.0, 768.0]);
}
