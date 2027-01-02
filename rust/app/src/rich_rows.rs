use loom_bridge::border;
use telegram_rich_rows::{
    Alignment, Block, TableCell, column_widths, hugging_buttons, item_spacing, justified_buttons,
    media_frame, spacing,
};

border! {
    fill telegram_rich_rows_column_widths = fill_column_widths;
    fill telegram_rich_rows_justified_buttons = fill_justified_buttons;
    fill telegram_rich_rows_hugging_buttons = fill_hugging_buttons;
    fill telegram_rich_rows_spacing = fill_spacing;
}

fn read_i64(bytes: &[u8], index: usize) -> Option<i64> {
    let start = index.checked_mul(8)?;
    let chunk: [u8; 8] = bytes.get(start..start.checked_add(8)?)?.try_into().ok()?;
    Some(i64::from_le_bytes(chunk))
}

fn write_i64(bytes: &mut [u8], index: usize, value: i64) -> Option<()> {
    let start = index.checked_mul(8)?;
    let chunk = bytes.get_mut(start..start.checked_add(8)?)?;
    chunk.copy_from_slice(&value.to_le_bytes());
    Some(())
}

fn read_f64(bytes: &[u8], index: usize) -> Option<f64> {
    let start = index.checked_mul(8)?;
    let chunk: [u8; 8] = bytes.get(start..start.checked_add(8)?)?.try_into().ok()?;
    Some(f64::from_le_bytes(chunk))
}

fn write_f64(bytes: &mut [u8], index: usize, value: f64) -> Option<()> {
    let start = index.checked_mul(8)?;
    let chunk = bytes.get_mut(start..start.checked_add(8)?)?;
    chunk.copy_from_slice(&value.to_le_bytes());
    Some(())
}

pub fn fill_column_widths(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() < 32 || (input.len() - 32) % 40 != 0 {
        return false;
    }
    let (Some(cols), Some(empty_min), Some(available), Some(border)) = (
        read_i64(input, 0),
        read_i64(input, 1),
        read_i64(input, 2),
        read_i64(input, 3),
    ) else {
        return false;
    };
    let Ok(columns) = usize::try_from(cols) else {
        return false;
    };
    if output.len() != columns.saturating_mul(8) {
        return false;
    }
    let count = (input.len() - 32) / 40;
    let mut cells = Vec::with_capacity(count);
    for i in 0..count {
        let base = 4 + i * 5;
        let (Some(row), Some(start), Some(end), Some(minimum), Some(preferred)) = (
            read_i64(input, base),
            read_i64(input, base + 1),
            read_i64(input, base + 2),
            read_i64(input, base + 3),
            read_i64(input, base + 4),
        ) else {
            return false;
        };
        let (Ok(row), Ok(start), Ok(end)) = (
            usize::try_from(row),
            usize::try_from(start),
            usize::try_from(end),
        ) else {
            return false;
        };
        cells.push(TableCell {
            row,
            columns: start..end,
            minimum,
            preferred,
        });
    }
    let Some(widths) = column_widths(&cells, columns, empty_min, available, border) else {
        return false;
    };
    if widths.len() != columns {
        return false;
    }
    for (i, w) in widths.into_iter().enumerate() {
        if write_i64(output, i, w).is_none() {
            return false;
        }
    }
    true
}

fn write_buttons(output: &mut [u8], count: usize, buttons: telegram_rich_rows::Buttons) -> bool {
    let Some(expected) = count.checked_mul(32).and_then(|n| n.checked_add(8)) else {
        return false;
    };
    if output.len() != expected || buttons.frames.len() != count {
        return false;
    }
    if write_f64(output, 0, buttons.height).is_none() {
        return false;
    }
    for (i, f) in buttons.frames.iter().enumerate() {
        let base = 1 + i * 4;
        if write_f64(output, base, f.x).is_none()
            || write_f64(output, base + 1, f.y).is_none()
            || write_f64(output, base + 2, f.width).is_none()
            || write_f64(output, base + 3, f.height).is_none()
        {
            return false;
        }
    }
    true
}

pub fn fill_justified_buttons(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() != 32 {
        return false;
    }
    let (Some(count_f), Some(available), Some(inset), Some(rtl)) = (
        read_f64(input, 0),
        read_f64(input, 1),
        read_f64(input, 2),
        read_f64(input, 3),
    ) else {
        return false;
    };
    if count_f < 0.0 || !count_f.is_finite() {
        return false;
    }
    let count = count_f as usize;
    let Some(expected) = count.checked_mul(32).and_then(|n| n.checked_add(8)) else {
        return false;
    };
    if output.len() != expected {
        return false;
    }
    write_buttons(output, count, justified_buttons(count, available, inset, rtl != 0.0))
}

pub fn fill_hugging_buttons(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() < 32 || (input.len() - 32) % 8 != 0 {
        return false;
    }
    let (Some(align_code), Some(available), Some(inset), Some(rtl)) = (
        read_f64(input, 0),
        read_f64(input, 1),
        read_f64(input, 2),
        read_f64(input, 3),
    ) else {
        return false;
    };
    let alignment = match align_code as i32 {
        0 => Alignment::Justify,
        1 => Alignment::Left,
        2 => Alignment::Center,
        3 => Alignment::Right,
        _ => return false,
    };
    let count = (input.len() - 32) / 8;
    let mut widths = Vec::with_capacity(count);
    for i in 0..count {
        let Some(w) = read_f64(input, 4 + i) else {
            return false;
        };
        widths.push(w);
    }
    write_buttons(output, count, hugging_buttons(&widths, alignment, available, inset, rtl != 0.0))
}

fn decode_block(code: u8) -> Option<Option<Block>> {
    Some(match code {
        0 => None,
        1 => Some(Block::Unsupported),
        2 => Some(Block::Heading),
        3 => Some(Block::Paragraph),
        4 => Some(Block::Thinking),
        5 => Some(Block::List),
        6 => Some(Block::Details),
        7 => Some(Block::ButtonRow),
        8 => Some(Block::Anchor),
        9 => Some(Block::Cover),
        10 => Some(Block::ChannelBanner),
        11 => Some(Block::RelatedArticles),
        12 => Some(Block::Media { credit: false }),
        13 => Some(Block::Media { credit: true }),
        14 => Some(Block::Map { credit: false }),
        15 => Some(Block::Map { credit: true }),
        16 => Some(Block::File { credit: false }),
        17 => Some(Block::File { credit: true }),
        18 => Some(Block::Other),
        _ => return None,
    })
}

fn message(input: &[u8], output: &mut [u8]) -> Option<()> {
    use telegram_rich_rows::message::{Fit, MeasuredBlock, Message, Piece};
    let (words, tail) = input.as_chunks::<8>();
    if !tail.is_empty() {
        return None;
    }
    let mut values = words.iter().map(|word| f64::from_le_bytes(*word));
    let column = values.next()?;
    let inset = values.next()?;
    let fit = match values.next()? {
        0. => false,
        1. => true,
        _ => return None,
    };
    let mut blocks = Vec::new();
    while let Some(code) = values.next() {
        let kind = decode_block(code as u8)??;
        let count = values.next()?;
        let pill = values.next()?;
        if f64::from(code as u8) != code || count < 0. || count.fract() != 0. || count as usize > values.len() / 6 {
            return None;
        }
        let mut pieces = Vec::with_capacity(count as usize);
        for _ in 0..count as usize {
            pieces.push(Piece {
                x: values.next()?, y: values.next()?, width: values.next()?, height: values.next()?,
                ink_right: values.next()?,
                fit: match values.next()? {
                    0. => Fit::Fixed,
                    1. => Fit::Divider,
                    2. => Fit::Code,
                    3. => Fit::Formula,
                    _ => return None,
                },
            });
        }
        blocks.push(MeasuredBlock { kind, pill, pieces });
    }
    let answer = Message::prepare(column, inset, fit, &blocks)?;
    if output.len() != 24 * (1 + answer.placements.len()) {
        return None;
    }
    let header = [answer.width, answer.height, answer.bottom.map_or(-1., |i| i as f64)];
    let rows = answer.placements.iter().map(|p| [p.dx, p.dy, p.width]);
    for (i, value) in std::iter::once(header).chain(rows).flatten().enumerate() {
        write_f64(output, i, value)?;
    }
    Some(())
}

/// Operation 0 is the gap between blocks of a page, 1 between blocks inside a list item.
pub fn fill_spacing(operation: u64, input: &[u8], output: &mut [u8]) -> bool {
    if operation == 3 {
        return message(input, output).is_some();
    }
    if operation == 4 || operation == 5 {
        let values = if operation == 4 {
            super::instant_page_source::measurement(input)
        } else {
            let (words, tail) = input.as_chunks::<8>();
            if !tail.is_empty() || words.len() > 16 {
                return false;
            }
            let mut metrics = [0.0; 16];
            for (slot, word) in metrics.iter_mut().zip(words) {
                *slot = f64::from_le_bytes(*word);
            }
            telegram_instant_page_source::measure::place(&metrics[..words.len()])
        };
        let Some(values) = values else { return false };
        return output.len() == values.len() * 8
            && values.into_iter().enumerate().all(|(i, v)| v.is_finite() && write_f64(output, i, v).is_some());
    }
    if operation == 2 {
        let (words, rest) = input.as_chunks::<8>();
        let (result, tail) = output.as_chunks_mut::<8>();
        let ([w, h, column, inset, bleed, cap, compact, radius], [x, width, height, corner]) = (words, result) else {
            return false;
        };
        if !rest.is_empty() || !tail.is_empty() {
            return false;
        }
        let (frame, radius) = media_frame(
            [f64::from_le_bytes(*w), f64::from_le_bytes(*h)],
            f64::from_le_bytes(*column),
            f64::from_le_bytes(*inset),
            f64::from_le_bytes(*bleed),
            f64::from_le_bytes(*cap) != 0.0,
            f64::from_le_bytes(*compact) != 0.0,
            f64::from_le_bytes(*radius),
        );
        *x = frame.x.to_le_bytes();
        *width = frame.width.to_le_bytes();
        *height = frame.height.to_le_bytes();
        *corner = radius.to_le_bytes();
        return true;
    }
    if input.len() != 2 || output.len() != 8 {
        return false;
    }
    let (Some(upper), Some(lower)) = (decode_block(input[0]), decode_block(input[1])) else {
        return false;
    };
    let gap = match operation {
        0 => spacing(upper, lower),
        1 => item_spacing(upper, lower),
        _ => return false,
    };
    write_f64(output, 0, gap).is_some()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn source_requests_use_the_article_reader_and_exact_result_sizes() {
        let mut bytes: Vec<_> = [321.0_f64, 10.0, 2.0, 0.5].into_iter().flat_map(f64::to_le_bytes).collect();
        bytes.extend([0, 1, 0, 15, 1, 0, 0, 0, 11, 1, 2, 0, 0, 0]);
        bytes.extend("ב".as_bytes());
        bytes.extend([0, 0, 0, 0, 0, 0, 1]);
        let mut answer = [0; 64];
        assert!(fill_spacing(4, &bytes, &mut answer));
        assert_eq!(read_f64(&answer, 1), Some(36.0));
        assert_eq!(read_f64(&answer, 3), Some(3.0));
        assert!(!fill_spacing(4, &bytes, &mut answer[..56]));
        assert!(!fill_spacing(4, &bytes[..bytes.len() - 1], &mut answer));
        bytes.push(0);
        assert!(!fill_spacing(4, &bytes, &mut answer));
        let metrics: Vec<_> = [10.0_f64, 5.0, 3.0, 1.0].into_iter().flat_map(f64::to_le_bytes).collect();
        assert!(fill_spacing(5, &metrics, &mut answer[..32]));
        assert_eq!(read_f64(&answer, 0), Some(24.0));
        assert!(!fill_spacing(5, &metrics[1..], &mut answer[..32]));
    }

    #[test]
    fn one_message_answer_carries_size_bottom_and_both_origins() {
        let words = [320f64, 0., 1., 3., 1., 0., 0., 0., 320., 18., 78.25, 0.,
            3., 1., 0., 0., 0., 320., 18., 41., 0.].map(f64::to_le_bytes);
        let input = words.as_flattened();
        let mut out = [0; 72];
        assert!(fill_spacing(3, input, &mut out));
        assert_eq!(read_f64(&out, 0), Some(79.));
        assert_eq!(read_f64(&out, 2), Some(1.));
        assert_eq!(read_f64(&out, 7).unwrap() - read_f64(&out, 4).unwrap(), 19.);
        for n in 0..input.len() {
            assert!(!fill_spacing(3, &input[..n], &mut out));
        }
        assert!(!fill_spacing(3, input, &mut out[..71]));
        for (i, bad) in [(2, 2.), (3, 0.), (3, 3.5), (4, f64::INFINITY), (4, -1.), (5, -1.), (11, 4.)] {
            let mut altered = input.to_vec();
            write_f64(&mut altered, i, bad).unwrap();
            assert!(!fill_spacing(3, &altered, &mut out));
        }
    }

    #[test]
    fn media_spacing_returns_the_frame_and_corner_radius() {
        let input = [1080.0_f64, 2400.0, 320.0, 5.0, 10.0, 1.0, 0.0, 8.0].map(f64::to_le_bytes);
        let mut output = [[0; 8]; 4];
        assert!(fill_spacing(2, input.as_flattened(), output.as_flattened_mut()));
        assert_eq!(output.map(f64::from_le_bytes), [93.0, 144.0, 320.0, 8.0]);
        assert!(!fill_spacing(2, &input.as_flattened()[1..], output.as_flattened_mut()));
        assert!(!fill_spacing(2, input.as_flattened(), &mut output.as_flattened_mut()[1..]));
    }

    #[test]
    fn rich_rows_border_computes_tables_buttons_and_spacing() {
        let mut table_in = Vec::new();
        for v in [2i64, 30, 200, 1, 0, 0, 1, 40, 80, 0, 1, 2, 50, 100] {
            table_in.extend_from_slice(&v.to_le_bytes());
        }
        let mut table_out = vec![0u8; 16];
        assert!(fill_column_widths(0, &table_in, &mut table_out));
        assert_eq!(read_i64(&table_out, 0).unwrap() + read_i64(&table_out, 1).unwrap() + 3, 200);

        let mut btn_in = Vec::new();
        for v in [2.0f64, 200.0, 10.0, 0.0] {
            btn_in.extend_from_slice(&v.to_le_bytes());
        }
        let mut btn_out = vec![0u8; 8 + 2 * 32];
        assert!(fill_justified_buttons(0, &btn_in, &mut btn_out));
        assert_eq!(read_f64(&btn_out, 0), Some(32.0));

        let mut sp_out = [0u8; 8];
        assert!(fill_spacing(0, &[3, 3], &mut sp_out));
        assert_eq!(read_f64(&sp_out, 0), Some(1.0));
        assert!(fill_spacing(1, &[3, 3], &mut sp_out));
        assert_eq!(read_f64(&sp_out, 0), Some(8.0));
        assert!(!fill_spacing(2, &[3, 3], &mut sp_out));
    }

    #[test]
    fn justified_buttons_refuses_count_exceeding_output_without_allocating() {
        let mut output = [0u8; 8];
        for count in [f64::MAX, 1_000_000.0] {
            let mut input = Vec::new();
            for v in [count, 200.0, 10.0, 0.0] {
                input.extend_from_slice(&v.to_le_bytes());
            }
            assert!(!fill_justified_buttons(0, &input, &mut output));
        }
    }
}
