use super::*;
use loom_runtime::layout::tree::{Kind, bit};

#[test]
fn points_lie_on_curve_in_both_directions() {
    let source = r#"ZStack(alignment: .topLeading) { StoryCurveEditor(grid: "M0 0L200 100", line: "M7 80L50 60L100 40L150 20L193 10", channel: 0, points: [[7, 80], [50, 60], [100, 40], [150, 20], [193, 10]], width: 200, height: 100) }"#;
    for rtl in [false, true] {
        let v = component_view("stories", source, &[], [200., 100.], rtl);
        assert_eq!(v.tree().n(v.page.snapshot().unwrap().layout.root()).has(bit::RTL), rtl);
        let points: Vec<_> = v
            .all(Kind::Circle)
            .into_iter()
            .map(|e| {
                let [x, y, w, h] = v.frame(e);
                [x + w / 2., y + h / 2.]
            })
            .collect();
        assert_eq!(points, [[7., 80.], [50., 60.], [100., 40.], [150., 20.], [193., 10.]]);
    }
}
