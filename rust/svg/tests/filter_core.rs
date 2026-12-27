#[path = "support/painted.rs"]
mod painted;

const CASES: &[(&str, &[u8])] = &[
    ("photographic-ink", include_bytes!("filter-core/04-photographic-ink.svg")),
    ("tile-pennant", include_bytes!("filter-core/05-tile-pennant.svg")),
];

#[test]
fn colour_and_composition_filters_match_swift() {
    painted::compare(CASES, include_str!("filter-core/answers.txt"), [256.0, 512.0, 1024.0]);
}
