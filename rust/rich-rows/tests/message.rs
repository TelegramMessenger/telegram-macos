use telegram_rich_rows::{Block, message::{Fit, MeasuredBlock, Message, Piece}, spacing};

fn piece(width: f64, height: f64) -> Piece {
    Piece { width, height, ink_right: width, ..Piece::default() }
}

fn block(kind: Block, pieces: Vec<Piece>) -> MeasuredBlock {
    MeasuredBlock { kind, pill: 0., pieces }
}

#[test]
fn a_whole_block_uses_one_origin_and_the_deepest_piece_sets_the_date() {
    let blocks = [
        block(Block::Paragraph, vec![piece(79.25, 16.)]),
        block(Block::Heading, vec![]),
        block(Block::Paragraph, vec![Piece { y: 1.5, ..piece(45., 23.) }, piece(33., 10.)]),
    ];
    let answer = Message::prepare(320., 0., true, &blocks).unwrap();
    assert_eq!((answer.width, answer.height), (80., 53.5));
    assert_eq!(answer.bottom, Some(1));
    assert_eq!(answer.placements.iter().map(|p| p.dy).collect::<Vec<_>>(), [6., 23., 23.]);
}

#[test]
fn fitting_uses_visual_ink_and_repositions_a_pill_as_one_group() {
    let blocks = [
        MeasuredBlock { kind: Block::Other, pill: 76., pieces: vec![piece(76., 24.), piece(45., 14.)] },
        block(Block::Other, vec![Piece { x: 7., fit: Fit::Code, ink_right: 120.5, ..piece(280., 16.) }]),
        block(Block::Other, vec![Piece { x: 5., fit: Fit::Divider, ..piece(20., 1.) }]),
        block(Block::Other, vec![Piece { x: 3., fit: Fit::Formula, ..piece(22., 14.) }]),
    ];
    let answer = Message::prepare(300., 6., true, &blocks).unwrap();
    assert_eq!(answer.width, 127.);
    let p = &answer.placements;
    assert_eq!((p[0].dx, p[1].dx), (19.5, 19.5));
    assert_eq!(p[2].width, 114.);
    assert_eq!(p[3].dx, 48.);
    assert_eq!(p[4].dx, 49.5);
    let fixed = Message::prepare(300., 6., false, &blocks).unwrap();
    assert_eq!(fixed.width, 300.);
    assert_eq!(fixed.placements[2].width, 280.);
    assert_eq!(fixed.placements[3].dx, 0.);
    assert_eq!(fixed.placements[4].dx, 136.);
}

#[test]
fn zero_height_anchor_and_empty_source_do_not_steal_the_tail() {
    let blocks = [block(Block::Paragraph, vec![piece(129., 18.)]), block(Block::Anchor, vec![piece(0., 0.)])];
    let answer = Message::prepare(200., 0., true, &blocks).unwrap();
    let gap = spacing(Some(Block::Paragraph), Some(Block::Anchor));
    assert_eq!(answer.placements[1].dy, 24. + gap);
    assert_eq!(answer.bottom, Some(usize::from(gap > 0.)));
    assert_eq!(Message::prepare(200., 0., true, &[]), Some(Message::default()));
}

#[test]
fn equal_bottoms_choose_the_first_piece_as_in_swift_max() {
    let blocks = [block(Block::List, vec![piece(18., 18.), piece(115., 18.)])];
    let answer = Message::prepare(240., 0., true, &blocks).unwrap();
    assert_eq!(answer.bottom, Some(0));
}

#[test]
fn a_negative_media_origin_is_not_a_negative_extent() {
    let blocks = [block(Block::Media { credit: false }, vec![Piece { x: -9., ink_right: 209., ..piece(218., 85.) }])];
    let answer = Message::prepare(200., 0., true, &blocks).unwrap();
    assert_eq!((answer.width, answer.height), (200., 85.));
    assert_eq!(answer.placements[0].dx, 0.);
}

#[test]
fn every_nonfinite_or_negative_size_refuses_the_whole_revision() {
    for invalid in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -1.] {
        let blocks = [block(Block::Paragraph, vec![piece(20., 18.), piece(50., invalid)])];
        assert_eq!(Message::prepare(200., 0., true, &blocks), None);
        assert_eq!(Message::prepare(invalid, 0., true, &[]), None);
    }
}
