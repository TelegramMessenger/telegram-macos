#[path = "support/painted.rs"]
mod painted;

const CASES: &[(&str, &[u8])] = &[
    ("glass-lanterns", include_bytes!("filter-blur/01-glass-lanterns.svg")),
    ("harbor-shadow", include_bytes!("filter-blur/02-harbor-shadow.svg")),
    ("evening-sign", include_bytes!("filter-blur/06-evening-sign.svg")),
];

#[test]
fn blur_and_shadow_illustrations_match_swift() {
    painted::compare(CASES, include_str!("filter-blur/answers.txt"), [256.0, 512.0, 1024.0]);
}
