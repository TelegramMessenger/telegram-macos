use telegram_page_tables::Frame;

#[test]
fn alignment_uses_actual_ink_inside_the_spanning_cell() {
    let cell = Frame { cell: 0, x: 1.0, y: 45.0, width: 120.0, height: 70.0 };
    for (mode, x, y) in [(0., 13., 14.), (1., 40.5, 25.25), (2., 68., 36.5)] {
        assert_eq!(cell.rich_content(1., 3, [19.5, 40., 12., 14., mode, mode]), Some([x, y, 1., 0., 1.]));
    }
    assert_eq!(cell.rich_content(0., 2, [60., 80., 6., 7., 2., 2.]), Some([34., 7., 0., 0., 0.]));
    assert!(cell.rich_content(0., 2, [60., 80., 6., 7., 3., 1.]).is_none());
}
