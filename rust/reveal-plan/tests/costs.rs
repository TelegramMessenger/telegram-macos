use telegram_reveal_plan::costs::{Cell, ContentKind, Draft, Entry, Group, Key, Measured, prepare};
use telegram_reveal_plan::{Decision, Kind, Piece, Rect, Refusal, Sample, Streams, plan};
use telegram_text_reveal::{Character, Content, Line};

fn rect(y: f64, width: f64, height: f64) -> Rect {
    Rect { x: 0., y, width, height }
}

fn line(text: &str, width: f64) -> Line<'static> {
    Line {
        left: 0.,
        bottom: 12.,
        visual_right: width,
        content: Content::Unmeasured { length: text.encode_utf16().count() as u32, width },
    }
}

fn other(width: f64) -> Measured<'static> {
    Measured { frame: rect(0., width, 10.), content: ContentKind::Other }
}

#[test]
fn unanimated_footer_waits_for_the_body_then_appears_whole() {
    let body = [line("Animated body", 88.)];
    let status = [line("Status and links", 103.)];
    let pieces = [
        Measured { frame: rect(6., 88., 12.), content: ContentKind::Text(&body) },
        Measured { frame: rect(26., 103., 12.), content: ContentKind::Text(&status) },
        Measured { frame: rect(54., 100., 1.), content: ContentKind::Other },
    ];
    let blocks = [&pieces[..1], &pieces[1..2], &pieces[2..]];
    let footer = Group { id: Some("footer"), blocks: 1..3, no_animate: true };
    let mut costs = prepare(&blocks, &[footer]).unwrap();
    assert_eq!(
        costs.drafts,
        [
            Draft { key: Key::Ungrouped(0), items: 0..1, counts: 0..88, no_animate: false },
            Draft { key: Key::Named("footer", 0), items: 1..3, counts: 88..291, no_animate: true },
        ]
    );
    let items: Vec<_> = costs.entries.iter_mut().map(Entry::item).collect();
    assert_eq!(items.len(), 3);
    let mut plain = prepare(&blocks, &[]).unwrap();
    assert!(plain.drafts.is_empty());
    for (a, b) in items.iter().zip(plain.entries.iter_mut().map(Entry::item)) {
        assert_eq!(
            (a.frame.x, a.frame.y, a.frame.width, a.frame.height),
            (b.frame.x, b.frame.y, b.frame.width, b.frame.height)
        );
    }
    let show = |count| {
        let samples = [Sample { time: 0., count }];
        let segments = [costs.drafts[0].segment(&samples), costs.drafts[1].segment(&[])];
        let drawing = [Piece::Group(1), Piece::Element(2)];
        let Decision::Show(answer) = plan(&items, (320., 55.), Streams::Draft(&segments), &drawing).unwrap() else {
            panic!()
        };
        answer
    };
    let boundary = costs.drafts[0].counts.len();
    let before = show(boundary - 1);
    assert!(before.kept.is_empty());
    assert!(before.bounds.items_max_y < items[1].frame.y);
    let complete = show(boundary);
    assert_eq!(complete.kept, [0, 1]);
    assert_eq!(complete.bounds.items_max_y, 55.);
}

#[test]
fn rich_table_reveals_one_two_three_in_row_order() {
    let lines = [line("one", 20.), line("two", 20.), line("three", 32.)];
    let words = lines.each_ref().map(|line| Measured {
        frame: rect(0., line.visual_right, 12.),
        content: ContentKind::Text(std::slice::from_ref(line)),
    });
    let cells = [2, 0, 1].map(|i| Cell { frame: rect(i as f64 * 24., 286., 24.), content: &words[i..=i] });
    let mut costs = prepare(
        &[&[Measured {
            frame: Rect { x: 17., ..rect(0., 286., 72.) },
            content: ContentKind::Table { title: &[], title_height: 0., cells: &cells },
        }]],
        &[],
    )
    .unwrap();
    assert_eq!(costs.total, 858);
    let items = [costs.entries[0].item()];
    let show =
        |count| plan(&items, (320., 72.), Streams::Main(&[Sample { time: 0., count }]), &[Piece::Group(0)]).unwrap();
    let Decision::Show(hidden) = show(0) else { panic!() };
    assert!(hidden.kept.is_empty());
    for (cursor, height) in [(1, 24.), (285, 24.), (286, 48.), (572, 72.)] {
        let Decision::Refresh { bounds, .. } = show(cursor) else { panic!() };
        assert_eq!(bounds.height, height);
    }
    let Decision::Show(full) = show(costs.total) else { panic!() };
    assert_eq!(full.kept, [0]);
    assert_eq!(full.bounds.height, 72.);
}

#[test]
fn round_once_per_text_and_skip_thinking_even_inside_details() {
    let chars = [Character { width: 0.25, offset: 0. }, Character { width: 0., offset: 1. }];
    let lines =
        [Line { left: 0., bottom: 10., visual_right: 200., content: Content::Characters(&chars) }, line("x", 2.25)];
    let body = [
        Measured { frame: rect(0., 130., 18.), content: ContentKind::Thinking },
        Measured { frame: rect(20., 130., 18.), content: ContentKind::Code(&lines) },
    ];
    let details = |expanded_body| Measured {
        frame: rect(0., 160., 50.),
        content: ContentKind::Details { title: &lines, title_bottom: 12., expanded_body },
    };
    let mut costs = prepare(&[&[other(1.5), details(&[]), details(&body)]], &[]).unwrap();
    assert_eq!(costs.total, 11);
    let items: Vec<_> = costs.entries.iter_mut().map(Entry::item).collect();
    assert_eq!(items.iter().map(|i| i.start..i.end).collect::<Vec<_>>(), [0..2, 2..5, 5..11]);
    let Kind::Details { body, .. } = &items[2].kind else { panic!() };
    assert_eq!(body.iter().map(|i| i.start..i.end).collect::<Vec<_>>(), [8..8, 8..11]);
    assert!(matches!(body[0].kind, Kind::Thinking));
    assert!(matches!(body[1].kind, Kind::Code));
    let Decision::Show(plan) = plan(&items, (160., 50.), Streams::Main(&[Sample { time: 0., count: 8 }]), &[]).unwrap()
    else {
        panic!()
    };
    assert_eq!(plan.bounds.items_max_y, 50.);
}

#[test]
fn table_title_advances_the_global_cursor_and_cells_share_their_top_edge() {
    let cells = [
        Cell { frame: rect(20., 10.5, 10.), content: &[] },
        Cell { frame: rect(0., 2., 40.), content: &[other(9.)] },
        Cell { frame: rect(-0., 3., 20.), content: &[] },
    ];
    let title = [other(4.)];
    let table = Measured {
        frame: rect(0., 100., 52.),
        content: ContentKind::Table { title: &title, title_height: 12., cells: &cells },
    };
    let mut costs = prepare(&[&[other(5.), table]], &[]).unwrap();
    assert_eq!(costs.total, 32);
    let Kind::Table { rows, .. } = costs.entries[1].item().kind else { panic!() };
    assert_eq!(rows.iter().map(|r| (r.start, r.bottom)).collect::<Vec<_>>(), [(9, 40.), (21, 30.)]);
}

#[test]
fn ranges_follow_emitted_items_and_count_only_groups_that_survive() {
    let pieces = [other(2.), other(3.), other(4.), other(5.), other(6.), other(7.), other(8.)];
    let blocks = [&pieces[..1], &[], &pieces[1..3], &pieces[3..4], &pieces[4..5], &pieces[5..6], &pieces[6..]];
    let group = |id, blocks| Group { id, blocks, no_animate: false };
    let groups = [
        group(Some("id"), -1..1),
        group(Some("id"), 1..2),
        group(Some("id"), 2..3),
        group(None, 4..5),
        group(Some("id"), 5..6),
        group(None, 6..8),
    ];
    let costs = prepare(&blocks, &groups).unwrap();
    let parts: Vec<_> = costs.drafts.iter().map(|d| (d.key, d.items.clone(), d.counts.clone())).collect();
    assert_eq!(
        parts,
        [
            (Key::Ungrouped(0), 0..1, 0..2),
            (Key::Named("id", 0), 1..3, 2..9),
            (Key::Ungrouped(1), 3..4, 9..14),
            (Key::Anonymous(0), 4..5, 14..20),
            (Key::Named("id", 1), 5..6, 20..27),
            (Key::Ungrouped(2), 6..7, 27..35)
        ]
    );
    assert!(prepare(&blocks, &groups[..2]).unwrap().drafts.is_empty());
    assert!(matches!(prepare(&blocks, &[group(None, 0..3), group(None, 2..4)]), Err(Refusal::InvalidSegments)));
}

#[test]
fn mixed_ink_and_unmeasured_lines_match_swift() {
    let mut seed = 9004_u64;
    let mut width = || {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
        (seed >> 48) as f64 / 128.
    };
    for expected in [
        21563, 21282, 21230, 19876, 19774, 21527, 19881, 20525, 19169, 19844, 21414, 19732, 23201, 19638, 20685, 20232,
        18414, 20733, 19093, 20563, 21607, 22342, 21263, 19967, 20384, 21761, 20487, 17924, 18766, 22996, 20798, 20379,
    ] {
        let measures: Vec<_> = (0..16)
            .map(|_| {
                let chars: [Character; 4] = std::array::from_fn(|_| Character { width: width(), offset: 0. });
                (chars, width())
            })
            .collect();
        let lines: Vec<_> = measures
            .iter()
            .map(|(chars, advance)| {
                [
                    Line { left: 0., bottom: 10., visual_right: 500., content: Content::Characters(chars) },
                    line("x", *advance),
                ]
            })
            .collect();
        let items: Vec<_> = lines
            .iter()
            .map(|lines| Measured { frame: rect(0., 500., 20.), content: ContentKind::Text(lines) })
            .collect();
        assert_eq!(prepare(&[&items], &[]).unwrap().total, expected);
    }
}

#[test]
fn keep_zero_cost_groups_but_refuse_a_seventeenth_nested_body() {
    let zero = [Measured { frame: rect(0., 100., 12.), content: ContentKind::Thinking }];
    let groups =
        [Group { id: None, blocks: 0..1, no_animate: true }, Group { id: None, blocks: 1..2, no_animate: false }];
    let costs = prepare(&[&zero, &zero], &groups).unwrap();
    assert_eq!(costs.total, 0);
    assert_eq!(costs.drafts[0].key, Key::Anonymous(0));
    assert_eq!(costs.drafts[1].key, Key::Anonymous(1));
    assert_eq!(costs.drafts[1].counts, 0..0);
    fn nest(child: &[Measured<'_>], levels: usize) -> Result<usize, Refusal> {
        if levels == 0 {
            return prepare(&[child], &[]).map(|map| map.total);
        }
        nest(
            &[Measured {
                frame: rect(0., 100., 40.),
                content: ContentKind::Details { title: &[], title_bottom: 10., expanded_body: child },
            }],
            levels - 1,
        )
    }
    assert_eq!(nest(&[other(7.)], 16), Ok(7));
    assert_eq!(nest(&[other(7.)], 17), Err(Refusal::InvalidLayout));
}

#[test]
fn damaged_measurements_and_cost_overflow_are_not_zero() {
    for width in [f64::NAN, f64::INFINITY, -1., i64::MAX as f64] {
        assert!(matches!(prepare(&[&[other(width)]], &[]), Err(Refusal::InvalidLayout)));
    }
    let half = (1_u64 << 62) as f64;
    assert!(matches!(prepare(&[&[other(half), other(half)]], &[]), Err(Refusal::Capacity)));
    let bad = [line("bad", f64::NAN)];
    let text = Measured { frame: rect(0., 10., 10.), content: ContentKind::Text(&bad) };
    assert!(matches!(prepare(&[&[text]], &[]), Err(Refusal::InvalidLayout)));
}
