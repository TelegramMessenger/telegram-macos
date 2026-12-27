#[path = "support/painted.rs"]
mod painted;

const CASES: &[(&str, &[u8])] = &[
    ("marker-anchor-and-orient", include_bytes!("markers/marker-anchor-and-orient.svg")),
    ("marker-closed-shapes", include_bytes!("markers/marker-closed-shapes.svg")),
    ("marker-context-colors", include_bytes!("markers/marker-context-colors.svg")),
    ("marker-curves", include_bytes!("markers/marker-curves.svg")),
    ("marker-masked-layer", include_bytes!("markers/marker-masked-layer.svg")),
    ("marker-overflow", include_bytes!("markers/marker-overflow.svg")),
    ("marker-trails", include_bytes!("markers/marker-trails.svg")),
];

#[test]
fn marked_illustrations_match_swift() {
    painted::compare(CASES, include_str!("markers/answers.txt"), [48.0, 256.0, 768.0]);
}
