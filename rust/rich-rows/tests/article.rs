use telegram_rich_rows::{Alignment, Block, hugging_buttons, item_spacing, justified_buttons, spacing};

#[test]
fn raw_media_and_credits_have_different_spacing() {
    let raw = Some(Block::Media { credit: false });
    let credited = Some(Block::Media { credit: true });
    let paragraph = Some(Block::Paragraph);
    assert_eq!(spacing(raw, raw), 1.);
    assert_eq!(spacing(raw, paragraph), 9.);
    assert_eq!(spacing(credited, paragraph), 18.);
    assert_eq!(spacing(credited, None), 6.);
    assert_eq!(spacing(Some(Block::Map { credit: true }), None), 4.);
    assert_eq!(spacing(None, Some(Block::Thinking)), 6.);
    assert_eq!(spacing(credited, Some(Block::Unsupported)), 4.);
}

#[test]
fn blocks_inside_a_list_item_keep_their_own_spacing() {
    use Block::{List, Paragraph};
    let blocks = [Paragraph, Paragraph, List, Paragraph];
    let gaps: Vec<_> = blocks.windows(2).map(|p| item_spacing(Some(p[0]), Some(p[1]))).collect();
    assert_eq!(gaps, [8., 8., 8.]);
}

#[test]
fn button_rows_wrap_and_mirror_without_reordering_the_source() {
    let widths = [30., 44., 51., 29., 30., 30., 30., 30., 30.];
    for alignment in [Alignment::Justify, Alignment::Left, Alignment::Center, Alignment::Right] {
        let layout = |rtl| match alignment {
            Alignment::Justify => justified_buttons(widths.len(), 164., 8., rtl),
            _ => hugging_buttons(&widths, alignment, 164., 8., rtl),
        };
        let left = layout(false);
        let right = layout(true);
        assert_eq!((left.frames.len(), right.frames.len()), (9, 9));
        assert!(left.frames[8].y > 0.);
        for (normal, mirrored) in left.frames.iter().zip(right.frames) {
            assert!((normal.x + mirrored.x + mirrored.width - 180.).abs() < 0.001);
            assert_eq!(normal.y, mirrored.y);
            assert_eq!(normal.width, mirrored.width);
        }
    }
}

#[test]
fn audio_document_collage_and_slideshow_placeholders_fit_the_inset_column() {
    let frames = [56., 56., 240., 240.]
        .map(|height| telegram_rich_rows::media_frame([320., height], 304., 8., 0., false, true, 8.).0);
    assert_eq!(frames.map(|f| f.height), [53., 53., 228., 228.]);
    assert_eq!(frames.map(|f| f.x), [8.; 4]);
}
