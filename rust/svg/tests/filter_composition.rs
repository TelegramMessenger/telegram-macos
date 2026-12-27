#[path = "support/painted.rs"]
mod painted;

const CASES: &[(&str, &[u8])] = &[
    ("paper-flowers", include_bytes!("filter-composition/03-paper-flowers.svg")),
    ("enamel-relief", include_bytes!("filter-composition/07-enamel-relief.svg")),
    ("stained-glass", include_bytes!("filter-composition/08-stained-glass.svg")),
    ("glossy-cards", include_bytes!("filter-composition/09-glossy-cards.svg")),
    ("window-paper", include_bytes!("filter-composition/10-window-paper.svg")),
];

#[test]
fn morphology_and_composed_filters_match_swift() {
    painted::compare(CASES, include_str!("filter-composition/answers.txt"), [256.0, 512.0, 1024.0]);
}
