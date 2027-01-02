use super::*;

#[test]
fn short_topic_plate_starts_at_zero_in_both_directions() {
    let source = "ZStack(alignment: .topLeading) { ChatListTopicChip(lines: [[0, 60, 21], [16, 180, 21]], width: 180, height: 37).flipsForRightToLeft() }";
    for rtl in [false, true] {
        let v = component_view("chatList", source, &[], [200., 100.], rtl);
        let short: Vec<_> = (0..v.session().instances().len())
            .map(|i| v.frame(v.element(i)))
            .filter(|f| f[2..] == [60., 21.])
            .map(|f| f[0])
            .collect();
        assert_eq!(short, [0.]);
    }
}
